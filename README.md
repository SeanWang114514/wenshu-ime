# 文枢输入法（Wenshu IME）

> 文枢 —— 以「文」为枢，取字如取物。
> 基于 [Weasel 小狼毫](https://github.com/rime/weasel) / [librime](https://github.com/rime/librime) 与 [雾凇拼音 rime-ice](https://github.com/iDvel/rime-ice) 的输入法改版：
> 一套调好的 Rime 方案 + 可视化设置窗 + 语音悬浮球 + 一键安装包。

## 下载安装

到 [Releases](https://github.com/SeanWang114514/wenshu-ime/releases) 下载最新 `WenshuIME-Setup-<版本>.exe`（或 `WenshuIME-<版本>.zip`），双击安装即可（装完自动注册输入法并部署方案）。

安装包是自包含的：自带 `WenshuServer.exe`、`WenshuDeployer.exe`、`WenshuSetup.exe`、`wenshu.dll` / `wenshux64.dll`、`rime.dll` 以及模型与配置，**不依赖系统里预装的小狼毫（Weasel）**，也不会读写小狼毫的注册表或用户目录。

- 首次使用：`Win + Space` 切到「文枢输入法」
- 配置目录：`%APPDATA%\Wenshu`
- 卸载：Windows「设置 → 应用 → 已安装的应用」中选择「文枢输入法」

## 它和原版小狼毫有什么不同

### 界面

- **白底蓝线配色**（方案 `clean_blue_bar`）：候选窗白底、蓝色选中条、蓝色序号，去掉了默认深色/橙色。
- **序号贴合汉字**：`label_format: " "` + 自带几何细条绘制，序号不再浮在字符右侧。
- **9×4 网格候选**：候选多时自动排成方格（由 `weasel.dll` 的改版布局器提供）。
- **候选窗尺寸**：`max_width 1100`、`corner_radius 12`、鼠标悬停高亮更跟手。

### 打字的实际行为

- **符号 / 颜文字 / emoji 一律降权**（`lua/symbol_gate.lua`）：打 `tes` 不会再冒出「无敌幻影脚」，超长颜文字压到末页，但 `v` 符号面板照旧。
- **英文只降权不霸屏**（`lua/en_gate.lua`）：纯英文候选排在中文之后；把 `candidate-settings.txt` 里的 `en_candidates=false` 可完全隐藏。
- **词组优先 + 上下文联想 + 置顶**（`phrase_first` / `predict_filter` / `pin_cand_filter`）：最近词块参与字级 bigram 重排，多字候选按词内连贯度加权；`predict-phrases.txt` 可添加精确的「词块→候选词」提示。小样本评估与限制见 [预测验证报告](docs/PREDICTION-VALIDATION.md)。
- **数字常用语**（`numfav_processor` / `numfav_translator`）：输入框为空时裸打 `131` 直接出「13122500717 常用语」，普通数字（`2026`）完全不受影响。
- **u 部件拆字**：`u` + 部首拼音（`uriyue` → 日月，`unvzi` → 女子），支持撇号连写。
- **v 面板**：`v` 出符号九宫格，`v1` 设置窗，常用语 / 剪贴板 / 词典管理都在里面。

### 设置窗（`VMenuSettings.exe`，Rust）

按 `v1`（或 `打开设置.bat`）弹出，七个标签页：剪贴板 / 常用语 / 词典 / 设置 / 语音 / 防漏词 / **Nova 调试**。

> 「Nova 调试」页：勾上「在 GPT-2 改写过的候选后显示 nova 标记」后，面板里被 GPT-2 改写的那条候选会在注释位带上 `nova`（上屏文本不变）；勾上「记录运行状况日志」后每个按键写一行到 `%APPDATA%\Wenshu\nova_lm\status.log`，页面下方实时显示最近 40 条与平均耗时、换块率。开关写 `%APPDATA%\Wenshu\nova-debug.txt`，改完立刻生效，不用重新部署。

- 贴屏幕顶部水平居中、置顶层，点窗口**外面**空白才收起，点里面不会误关。
- 常用语、剪贴板、词典直接读写 `%APPDATA%\Wenshu`，改完按「重建部署」即生效。
- 「重启悬浮球」按钮会重启语音悬浮球进程并等它的日志回执。

### 语音悬浮球（`VoiceOverlay.exe`，Rust）

- 单文件约 0.6 MB（原 Python + PyInstaller 版约 90 MB）。
- `Ctrl+Alt+F9` 开始/结束录音 → 本地 `llama-server`（Qwen3-ASR）或云端 ASR → 结果直接打进当前焦点输入框；失败则复制到剪贴板。
- 胶囊 UI 用分层窗口绘制：录音态蓝色声波、提示态蓝色复制徽章。
- 配置热更新：改 `voice-settings.txt` 即时生效，不用重启。

## 仓库结构

| 路径 | 内容 |
| --- | --- |
| `rime-sandbox/` | 完整可部署的 Rime 配置：方案、词库（cn_dicts/en_dicts）、`lua/` 全部自定义滤镜、设置 txt，以及可直接跑的 `VMenu.exe` / `VMenuSettings.exe` / `VoiceOverlay.exe` |
| `VMenuSettingsRs/` | 设置窗源码（Rust，`windows` crate，零第三方 UI 框架） |
| `VoiceOverlayRs/` | 语音悬浮球源码（Rust，WASAPI 采集 + WinHTTP + 分层窗口） |
| `VMenuSettingsSrc/`、`VMenu.cs` | 早期 C# 版设置窗（保留作参考） |
| `voice-overlay.py`、`voice-input.py` | 早期 Python 版语音（保留作参考） |
| `packaging/`、`*.bat` | 部署 / 安装 / 自启脚本 |
| `docs/` | 设计与排查记录 |
| `CHANGELOG.md` | 逐条变更记录 |

## 自己编译

设置窗 / 悬浮球（Windows，需要 Rust + mingw 工具链）：

```powershell
cd VMenuSettingsRs
cargo build --release --target x86_64-pc-windows-gnu
cd ..\VoiceOverlayRs
cargo build --release --target x86_64-pc-windows-gnu
```

Windows Release 资产核验：

```powershell
pwsh -NoProfile -File packaging\verify-release-asset.ps1 -AssetPath .\wenshu-ime-0.17.4.53-installer.exe
```

当前仓库未包含旧 README 所写的 `install.nsi`，因此不能从此 checkout 重建目前发布的 NSIS 安装器。上面的脚本只核对锁定 Release 资产的字节数 / SHA-256，并可选检查 ZIP/NSIS 清单；不会运行安装器。首次下载资产需要网络。

发布资产清单、离线语音模型缺口、打包依赖和安全的本地 DryRun 步骤见 [`packaging/RELEASE-BUILD.md`](packaging/RELEASE-BUILD.md)。

## 已知限制

- 运行时自带 Rime 引擎及其内部符号（部分内部配置文件名/日志仍含 Weasel 字样），但**不依赖外部安装的小狼毫**；设置界面、状态图标、注册表键与自启项均为文枢自己的。
- 语音功能需要自备 GGUF 模型（`下载Qwen模型.bat`）或填云端 ASR 参数；仓库不附带模型。
- 已停用 Nova GPT-2 重排（`nova_lm_filter`）：它在 `u` 拆字 / `uuid` 这类非拼音候选上会让 `rime.dll` 空指针崩溃，详见 `docs/`。

## 致谢

- [Rime / Weasel](https://github.com/rime/weasel)（GPL-3.0）与 [librime](https://github.com/rime/librime)
- [雾凇拼音 rime-ice](https://github.com/iDvel/rime-ice)（方案与词库基础）
- [Nova 星语](https://github.com/nova-ime)（GPT-2 重排实验，本仓库默认关闭）
- 所有 `lua/` 滤镜的作者与上游脚本来源见各文件头部注释

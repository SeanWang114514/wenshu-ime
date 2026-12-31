# 文枢输入法（Wenshu IME）

> 文枢 —— 以「文」为枢，取字如取物。
> 面向 Windows 10/11 x64 的独立 TSF 中文输入法：内置 [librime](https://github.com/rime/librime) 引擎与 [雾凇拼音 rime-ice](https://github.com/iDvel/rime-ice) 方案，并集成 Nova GPT-2 整句重排与水杉神经预测。

## 下载安装

到 [Releases](https://github.com/SeanWang114514/wenshu-ime/releases) 下载最新 **v1.1.8**：

- `WenshuIME-Setup-1.1.8.exe`：推荐的有引导安装包，双击运行并按向导完成。
- `WenshuIME-1.1.8.zip`：手动安装包，解压后以管理员身份运行 `安装文枢输入法.bat`。

完整运行时（WenshuServer、WenshuDeployer、WenshuSetup、`rime.dll`、TSF 组件、方案词库、GPT-2 与神经预测模型、设置与托盘工具）全部在包内，**不依赖小狼毫 Weasel 或其他 Rime 前端**，也不会读写小狼毫的注册表、配置或用户目录。仅支持 Windows 10/11 x64。

- 首次使用：在 Windows「设置 → 时间和语言 → 语言 → 中文(简体) → 键盘」添加「文枢」，或 `Win + Space` 切换。
- 安装目录：`%ProgramFiles%\Wenshu`；模型位于 `%ProgramFiles%\Wenshu\data`（只读共享数据区，兼容中文用户名目录）。
- 用户数据：`%APPDATA%\Wenshu`。升级保留用户词库、自定义 YAML 与用户设置；卸载默认保留该目录。
- 当前安装包未做代码签名，Windows SmartScreen 可能提示「未知发布者」；下载后请对照 Release 页或 `SHA256SUMS.txt` 核对哈希。

## 它和原版小狼毫有什么不同

### 界面

- **文枢墨白 / 墨夜**：候选窗只保留文枢自绘两套配色并默认墨白；品牌图标覆盖候选、托盘、设置程序与安装器。
- **候选网格**：候选多时按 9×4 网格展开（`grid_guard.lua`），常规布局保留圆角与间距设置。
- **中英状态**：中文显示品牌图标，英文显示「英」，Caps Lock 开启显示「A」。

### 打字的实际行为

- **Nova GPT-2 整句重排**：`nova_context.lua` 给模型至少上一整句上下文（句末标点/空白分句，逗号与引号不截断）；`prediction_filter.lua` 融合水杉神经预测与 Nova 改写，并在无候选/失败时安全回退。
- **组合内上下文修复（1.1.8）**：组合内已选前缀保留在上下文里（`composition_context.lua`），修复长串输入或重选时丢失已选前缀导致的异常候选。
- **符号 / 英文降权与 u 拆字**：符号面板、emoji 与长颜文字降权；纯英文候选排在中文之后；`u` + 拼音拆字（`uriyue` → 日月）可用。
- **数字直上屏**：数字输入直接上屏，常用号码/短语实时浮出为候选（`num_live_*`）；`v` 面板保留符号、常用语与剪贴板入口。

预测效果以自建留出集和回归数据实测为准，**不宣称「任意测试集 90%」**；复现方式见 `tests/` 与 `docs/`。

### 设置窗（`VMenuSettings.exe`，Rust）

从托盘或「文枢设置」打开，包含剪贴板 / 常用语 / 词典 / 外观与输入设置 / 语音 / 防漏词 / **Nova 调试**。

「Nova 调试」页可切换 GPT-2 改写的 `nova` 标记、运行日志、模型就绪状态与最近耗时记录；开关写入 `%APPDATA%\Wenshu\nova-debug.txt`，改完立即生效。

- 常用语、剪贴板、词典直接读写 `%APPDATA%\Wenshu`，改完按「重建部署」生效。
- 程序目录附带自定位的 `repair-wenshu.ps1`、`WenshuSettings.ps1` 与 `update-rime-userfreq.ps1`，不再绑定固定盘符或机器路径。

### 可选语音（SayIt）

- 安装向导可选安装内嵌的 SayIt v2.2.7 官方安装包（不联网下载安装器）。
- 本地语音模型或云端 API、麦克风与识别参数在 SayIt 中自行配置；安装包不内置语音模型。
- 旧版 `VoiceOverlay`、Python/Qwen/llama.cpp 语音实现已停止随包分发，仓库中相关源码仅供历史参考。

## 仓库结构

| 路径 | 内容 |
| --- | --- |
| `rime-sandbox/` | 可部署 Rime 配置：方案、词库、`lua/` 滤镜（含 `composition_context.lua`、`nova_*`、`prediction_filter.lua`）与自定义 YAML |
| `VMenuSettingsRs/` | 设置中心源码（Rust）；托盘源码在 `dev/tray-brand/` |
| `packaging/` | 打包脚本、Inno 安装脚本、安装/卸载/自检脚本与资源 |
| `tests/` | Lua/Python/引擎回放与发布载荷隔离测试 |
| `docs/` | 设计与排查记录 |
| `CHANGELOG.md` | 逐条变更记录 |

## 验证与构建

常规 Lua 单测与发布载荷隔离测试（不触碰真实安装、注册表或用户词库）：

```powershell
python tests\test_prediction_filter.py 'C:\Program Files\Wenshu\rime.dll'
powershell -NoProfile -ExecutionPolicy Bypass -File tests\test_release_payload.ps1
```

发布构建需要外部打包输入（打包器、发布数据种子、已编译设置窗与托盘）：

```powershell
pwsh -NoProfile -File packaging\build-release.ps1 -Version 1.1.8 -KeepStage
```

构建链、外部依赖与哈希校验见 [`packaging/RELEASE-BUILD.md`](packaging/RELEASE-BUILD.md)。公开仓库不包含预编译安装包与大模型文件；请从 Releases 获取并核对哈希。

## 已知限制

- 安装包目前未做 Authenticode 代码签名；干净实体电脑/VM 的真实安装、自启、TSF 上屏与卸载验收仍待完成。
- 预测质量结论来自自建留出集与引擎 API 级回放（127 例等），不是任意测试集保证；低内存/高内存延迟也未做真人长时体感验收。
- 首次部署需要编译 Rime 方案并加载约 111 MB 的 GPT-2 模型，可能耗时 1–2 分钟。
- 运行时自带 Rime 引擎的部分内部日志名仍可能含 Weasel 字样，但设置界面、状态图标、注册表键、自启项与用户目录均为文枢自有。

## 致谢

- [Rime / Weasel](https://github.com/rime/weasel)（GPL-3.0）与 [librime](https://github.com/rime/librime)
- [雾凇拼音 rime-ice](https://github.com/iDvel/rime-ice)（方案与词库基础）
- [Nova 星语](https://github.com/nova-ime)（GPT-2 重排实验，本仓库默认关闭）
- 所有 `lua/` 滤镜的作者与上游脚本来源见各文件头部注释

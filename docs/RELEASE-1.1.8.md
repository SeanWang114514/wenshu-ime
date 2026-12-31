# 文枢输入法 1.1.8：跨机独立安装版

日期：2027-01-01

## 摘要

1.1.8 是面向 Windows 10/11 x64 的独立安装包，合并 1.1.7 原创外观、组合内上下文修复和中文用户目录兼容修复。安装包自带全部运行时、TSF 组件、方案词库、GPT-2 与神经预测模型、设置/托盘工具，不依赖小狼毫 Weasel。

## 本版修复

- **中文用户目录**：模型改由程序目录 `data` 只读共享区提供；`prediction_filter.lua` 对默认或相对模型路径增加 `rime_api.get_shared_data_dir()` 回退，绝对路径不隐式回退。
- **组合内上下文**：新增 `composition_context.lua`，组合内已选前缀写入 Nova 上下文，修复长串输入/重选时上下文退化；回归样例覆盖 `有` + `dian` 等。
- **跨机工具脚本**：`update-rime-userfreq.ps1`、`WenshuSettings.ps1`、`repair-wenshu.ps1` 不再硬编码 `C:\Program Files\Wenshu` 或 `D:\VibeCoding\...`；按安装位置和共享模型目录自定位。
- **完整性钉住**：`build-release.ps1` 与 `install.ps1` 校验 `rime.dll`、GPT-2/charmap/rare/lexicon、两档神经预测模型、四个预测 Lua 与工具清单 SHA-256。

## 验证记录

- `tests\test_prediction_filter.py 'C:\Program Files\Wenshu\rime.dll'`：PASS（含真实 DLL + 模型端到端与共享回退 mock）。
- `tests\test_release_payload.ps1`：隔离安装/升级、模型共享布局、默认 `rime_ice`、工具无机器路径、篡改 GPT-2/Lua 拒绝，全部通过。
- 从最终 stage 与解压 ZIP 构造全新 ASCII / 中文用户目录 profile，部署 `default.yaml`、`rime_ice`、`melt_eng`，输入 `you` 后 `nova_lm_ready=1`、`prediction/status=ok`。
- `verify-install.ps1 -SourceRehearsal -SkipRegistry -SkipProcess`：通过（跳过注册表、运行进程与编译后 schema 检查）。

## 产物

见下方发布时补记的 SHA-256 与 GitHub Release 资产。

## 已知边界

- 未在全新实体电脑或干净 Windows VM 上实际运行 Setup、TSF 上屏和卸载；现有证据为干净构建、载荷哈希、隔离安装逻辑与引擎 API 级回放。
- 安装包未做 Authenticode 代码签名。
- 96% 级别数字来自自建 127 例留出集，不是任意测试集保证。

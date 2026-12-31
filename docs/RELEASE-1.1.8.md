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

- 干净构建：源码提交 `c61d660`，`build-info.json` 为 `version=1.1.8`、`gitCommit=c61d660`、`gitDirtyFiles=0`、`missing=[]`、`unwiredFilters=[]`；Inno Setup 6.7.4 编译成功。
- `tests\test_prediction_filter.py 'C:\Program Files\Wenshu\rime.dll'`：PASS（含真实 DLL + 模型端到端与共享回退 mock）。
- `tests\test_release_payload.ps1`：13/13 通过（隔离安装/升级、模型共享布局、默认 `rime_ice`、工具无机器路径、篡改 GPT-2/Lua 拒绝）。
- 从解压 ZIP 构造全新 ASCII 与中文用户目录 profile：`default.yaml`、`rime_ice`、`melt_eng` 部署成功，默认 schema 为 `rime_ice`，输入 `you` 后 `nova_lm_ready=1`（等待 1 秒）、`prediction/status=ok`，首候选「有」。
- `verify-install.ps1 -SourceRehearsal -SkipRegistry -SkipProcess`：`ACCEPT_RESULT: PASS 36/36`（跳过注册表、运行进程与编译后 schema 检查，不代表真实安装验收）。
- ZIP：225 条目，`SHA256SUMS.txt` 221 条全部匹配，无乱码文件名，无 `user/nova_lm`、`user/neural` 重复模型，无小狼毫运行时、用户词频库或日志。
- 证据目录：`D:\VibeCoding\微信输入法逆向\output\release-1.1.8\`（`build-final.log`、`install-logic.json/.log`、`stage-verify.log`、`zip-check.json`、`probe-zip-ascii.json`、`probe-zip-unicode.json`、`SHA256SUMS.txt`）。

## 产物

| 文件 | 大小 | SHA-256 |
|---|---:|---|
| `WenshuIME-Setup-1.1.8.exe` | 202,234,536 B | `81391b55ec13bbb181dd4f7c01b5b030ef44686ec03277219e426295c5394fe5` |
| `WenshuIME-1.1.8.zip` | 210,854,748 B | `ae761b8161213ec0efdf96e5110f76148921be6416eafa3fd468c1c9f0508b24` |

下载：https://github.com/SeanWang114514/wenshu-ime/releases/tag/v1.1.8

## 已知边界

- 未在全新实体电脑或干净 Windows VM 上实际运行 Setup、TSF 上屏和卸载；现有证据为干净构建、载荷哈希、隔离安装逻辑与引擎 API 级回放。
- 安装包未做 Authenticode 代码签名。
- 96% 级别数字来自自建 127 例留出集，不是任意测试集保证。

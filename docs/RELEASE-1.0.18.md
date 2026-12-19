# 文枢输入法 1.0.18 发布与实机升级记录

日期：2026-12-19　状态：已在本机从 1.0.17 升级安装（未发布）

## 产物

| 文件 | 大小 | SHA-256 |
| --- | ---: | --- |
| WenshuIME-1.0.18.zip | 148,322,138 B | B41770A20B51E5471E41A87F7EC5AE968EDDCAAE0FA108D34AD09DFFD16B454B |
| WenshuIME-1.0.18-Setup.exe | 137,516,725 B | 8FB7FA3139309EF6026997C80936D9EC4472CF9507ACDF719802B17C0AE160F8 |

路径：`D:\VibeCoding\wenshu-package\out-20261219-r2\`。Setup 是 7-Zip SFX，`setup.bat` 以 `install.ps1 -Upgrade` 运行，非管理员时会请求提权。

## 本轮修复

- `rime-sandbox/lua/num_live_proc.lua`：在 release guard 之后新增 `if key:ctrl() or key:alt() or key:super() or key:shift() then return 2 end`。此前数字处理器把 Ctrl+Shift+1 的 `1` 当数字上屏，导致模式快捷键永远到不了 key_binder。
- `tests/test_num_live_digit.py`：给键 mock 增加 ctrl/alt/super/shift 方法和修饰键放行回归用例。
- 1.0.17 以来的整合修复同包：语音采集层支持会议系统回环/双源混音与设备断连；模型安装按钮命中映射；DPAPI 保护语音密钥并兼容迁移；本地识别模型校验和回环重定向禁用；安装升级兼容旧开发目录自启项。

## 验证记录（2026-12-19）

- 干净构建 + readback：`Assert-WenshuPackage` PASS；zip entries 246；密钥扫描 172 个文本文件无命中；tools `SHA256SUMS.txt` 4 条。
- 09:36:47–09:36:58 提权运行 readback 的 `install.ps1 -Upgrade` 完成。
- 安装后 `C:\Program Files\Wenshu\verify-install.ps1` → `ACCEPT_RESULT: PASS 28/28`，`SELFCHECK_EXIT=0`。
- 已安装 10 个关键文件（wenshu.dll、wenshux64.dll、rime.dll、WenshuSetup/Server/Deployer、VMenuSettings、VoiceOverlay、wenshu-tray、brand.ico）与包内 SHA-256 全部 SAME。
- 用户目录 `lua\num_live_proc.lua` 与源文件 SHA-256 相同且含修饰键 guard；`rime_ice.custom.yaml` 的 LastWriteTime 仍为 12/13 19:44:50，未被覆盖。
- 安装后用已安装的 `C:\Program Files\Wenshu\rime.dll` 重跑：test_mode_shortcuts、test_num_live_digit、test_ascii_toggle、test_predict_filter、test_nova_weight、test_phrase_first、test_symbol_gate、test_iang_typo 全部 PASS；test_engine_context 在 `%APPDATA%\Wenshu` 的 `--prepare` 副本上 PASS。
- 此前：VoiceOverlayRs 27 passed、VMenuSettingsRs 6 passed、品牌测试 4/4 passed。
- 完整安装日志：`D:\VibeCoding\wenshu-package\out-20261219-r2\elevated-install.log`。

## 未验证与已知残留

- 真人真实输入框的长时打字体验、真实语音识别（本机无匹配的 llama-server.exe + Qwen3-ASR 模型）、干净 Windows VM 未验证。
- `C:\Program Files\Wenshu\wenshux64.dll.replaced-20261219093652` 因 TSF 宿主占用未能删除（非致命；下次提权安装的 Upgrade 段会清）。
- 本轮质量门为开发者替代审查（换视角读改动 + 静态检查 + 回归）；没有可用的独立子代理审查。

# 文枢输入法任务栏图标补丁（2026-12-13）

## 目标

- 任务栏左侧输入指示：中/英模式图标（随 Ctrl+Shift+2 切换）。
- 任务栏右侧输入指示：文枢品牌图标（蓝色圆角方块 + 白色「文」）。
- `%APPDATA%\Wenshu\zh.ico` / `en.ico` / `brand.ico` 同步更新，供候选窗/模式提示使用。

## 结论

- 左侧模式图标来自 `C:\Program Files\Wenshu\wenshux64.dll` 的 RT_ICON 组 101（中）/ 102（英）。
- 右侧输入法图标来自 `C:\Program Files\Wenshu\WenshuServer.exe` 的 RT_ICON 组（100/101/102/103/106/107 均已替换）。
- 两处都是 PE 资源替换，资源长度保持不变；替换后需要重启 `explorer.exe` 让任务栏重新加载图标。
- 中文输入已复验：WinForms TextBox 输入 `nihao` + 空格得到 `你好`。
- 切换复验：Ctrl+Shift+2 后左侧由白色「中」变为白色「A」，右侧保持蓝色「文」。

## 当前文件哈希

| 文件 | 大小 | SHA-256 |
| --- | ---: | --- |
| `C:\Program Files\Wenshu\wenshux64.dll` | 1,193,984 | `E6B1512DF64E87605F1451637EC1922EE74173198B63BAB59F7E2186DFA5376F` |
| `C:\Program Files\Wenshu\WenshuServer.exe` | 2,771,968 | `DFE753ACCC1FC46FE6BEF29FF22578DBBE2CAE87C7E6932722707319EDFD1B29` |
| `%APPDATA%\Wenshu\zh.ico` | 45,726 | `FD81D17F2C772883FA30FC80B869DD602FE1625991D8514F6B5A7F5F70A5FA45` |
| `%APPDATA%\Wenshu\en.ico` | 48,058 | `4858BED7450FAEFD5140EC692AF31FADE5161812434B72D1BCEBCB0E96DB6D64` |
| `%APPDATA%\Wenshu\brand.ico` | 55,377 | `418F8BA3D6872ADF40A1F99D03749C10924EFAA8EA66569DAB2B2A0044CAC0CA` |

## 图标设计

- `zh.ico`：白色虚线圆角框 + 「中」；16/20/24 px 只保留白色字形，避免任务栏糊成一团。
- `en.ico`：白色虚线圆角框 + 「A」；小尺寸同样只保留字形。
- `brand.ico`：`#2F6BFF` 蓝色圆角方块 + 白色「文」；小尺寸保持蓝底白字。
- 256 px PNG 使用 8 色索引 + `tEXt` 填充到原资源长度；DIB 尺寸使用精确长度的 32bpp 位图。

## 生成与补丁文件

- 图标源：`D:\VibeCoding\wenshu-ime\dev\temp\icons-v2\new3-zh.ico`、`new3-en.ico`、`new3-brand.ico`；256 px 压缩版 `*-256-q8.png`。
- DLL 补丁：`D:\VibeCoding\wenshu-ime\dev\temp\wenshux64.patched.dll`。
- 服务端补丁：`D:\VibeCoding\wenshu-ime\dev\temp\WenshuServer.patched.exe`；脚本 `patch-server-icons.py`。
- 提权替换脚本：`replace-dll.ps1`、`replace-server.ps1`；日志 `C:\ProgramData\wenshu-icon-patch.log`。

## 备份与回滚

- DLL 备份：`C:\Program Files\Wenshu\wenshux64.dll.bak-20261213-212405`（原文件），`.old-20261213-212405`（改名后的加载中副本）。
- 服务端备份：`C:\Program Files\Wenshu\WenshuServer.exe.bak-20261213-221227`。
- 用户图标备份：`%APPDATA%\Wenshu\*.ico.bak-20261213-212245`。
- 回滚：管理员 PowerShell 停止 `WenshuServer`，把 `.bak-20261213-221227` 复制回 `WenshuServer.exe`；把 `wenshux64.dll.bak-20261213-212405` 复制回 `wenshux64.dll`；恢复对应 `.ico.bak-*`；重启 `WenshuServer` 和 `explorer.exe`。

## 已验证 / 未验证

- 已验证：任务栏左「中」/「A」切换、右蓝色「文」、中文输入 `你好`、候选窗正常出词。
- 已验证：模式切换提示窗口（WenshuServer 创建的 ATL 类 32x32 顶层窗口，位于光标/输入框旁）在 Ctrl+Shift+2 后显示白色「A」，切回中文显示「中」；截图 `D:\VibeCoding\wenshu-ime\dev\temp\tip-en-dark.png` / `tip-zh-dark.png`，合成图 `final-icon-proof.png`。
- 已验证：`WenshuServer.exe` 补丁后结构（sections/imports/exports/entrypoint/imagebase）与原文件一致，资源长度未变。
- 已验证：当前皮肤 `inline_preedit: true` 时候选列表本身没有单独的模式小图标；输入框旁的模式提示就是上述 32x32 窗口，它使用 `%APPDATA%\Wenshu\zh.ico` / `en.ico`。
- 已知限制：提示图标是白色透明底，在纯白输入框上对比度低。曾尝试加 1px 深色描边（`dev\temp\icons-tip3`），Wenshu 将其渲染为不透明黑块，已回滚；当前 `%APPDATA%\Wenshu\zh.ico` = `FD81D17F…`、`en.ico` = `4858BED7…`，备份 `*.bak-tip-20261213-230212`。
- 未验证：干净 VM、重装/升级后的图标保持。原 `WenshuServer.exe` 与 `wenshux64.dll` 本身即未签名（`Get-AuthenticodeSignature` 为 `NotSigned`），补丁未改变签名状态；应用更新可能覆盖补丁。

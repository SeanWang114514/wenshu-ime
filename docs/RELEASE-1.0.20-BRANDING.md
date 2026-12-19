# 文枢 1.0.20：独立品牌图标与托盘

日期：2026-12-19

## 做了什么

- 设置程序资源改为文枢蓝底白字品牌图标。
- 新托盘从程序目录加载 `brand.ico`、`zh.ico`、`en.ico`，状态文件使用 `<schema>:<text|ascii>`；启动读取最后有效状态。
- 托盘改为隐藏顶层窗口并处理 `TaskbarCreated`，Explorer 重启后重注册；注册失败时定时重试。
- 安装脚本恢复 UTF-8 BOM，并在构建阶段用 Windows PowerShell 5.1 Parser 做门禁。
- 完整安装现在会把 `brand.ico`、`zh.ico`、`en.ico` 同步到用户目录；升级时只在内容不一致时覆盖这三项产品资产。

## 刻意未改动

- 没有替换 `bin` 下的 TSF/Rime DLL。
- 没有改 Lua、词库、GPT-2 模型、语音配置或用户设置。
- 当前本机用的是仅品牌资产补丁，用户词库与 65 个受保护配置文件 SHA-256 均未变化。

## 构建产物

| 文件 | 大小 | SHA-256 |
|---|---:|---|
| `WenshuIME-1.0.20.zip` | 148,496,577 B | `312DC1BB129785DE394EA0B59EC02C1EF35CF48ABFB26AF3D789D05539E5B2DB` |
| `WenshuIME-1.0.20-Setup.exe` | 137,625,550 B | `1A5AB709208C030F911805BD7AB2B56167B411026FC29B1DC797C484F63AD57D` |

## 验证记录

- ZIP 解包后 `Assert-WenshuPackage`：PASS。
- `install.ps1`、`uninstall.ps1`、`verify-install.ps1`：均 UTF-8 BOM，Windows PowerShell 5.1 Parser 0 errors。
- 工具哈希清单 6/6：设置、语音、托盘、品牌、中英文状态图标全部匹配。
- SFX 7-Zip integrity test：251 files，Everything is Ok。
- 本机 `verify-install.ps1`：`ACCEPT_RESULT: PASS 30/30`。
- 本机品牌补丁后的受保护 profile 文件：65 个，`CHANGED=0`。
- 任务栏截图确认文枢托盘图标与系统中英文状态图标并存；当前截图属于已运行桌面，不是干净 VM 验收。

## 已知限制

- 没有在干净 Windows VM 做完整安装/卸载验收。
- Windows 任务栏会缓存宿主 TSF 的资源图标；本次没有替换宿主 DLL 资源，因此宿主侧旧图标可能在 Explorer/TSF 缓存刷新前继续显示。
- 物理鼠标点击托盘设置入口仍建议用户最后确认一次。

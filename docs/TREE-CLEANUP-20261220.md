# 目录清理与结构整理（2026-12-20）

## 结果

- D:/VibeCoding 总占用从约 13.9 GB 降到约 760 MB。
- `gpt2.gguf` 全盘只剩一份：`D:/VibeCoding/wenshu-package/profile-data/nova_lm/gpt2.gguf`（110.8 MB）。
- 仓库 `D:/VibeCoding/wenshu-ime` 约 485 MB（其中 out/ 交付物 348 MB、rime-sandbox 63.7 MB、packaging 37.2 MB、.git 29.7 MB）。
- 支持目录 `D:/VibeCoding/wenshu-package` 约 278 MB。

## 删除的可再生 / 历史内容

- wenshu-ime/stage、wenshu-ime/out-full、wenshu-ime/shots：构建中间产物。
- VoiceOverlayRs/target（已停用的语音悬浮球）、VMenuSettingsRs/target 与 dev/tray-brand/target 的 deps/build/incremental/.fingerprint/debug/release（保留 release 里的 exe）。
- wenshu-package 的 out-verify-20261213*、out-20261219-r1..r4、out-test、backup、github，以及 out/ 里 1.0.10–1.0.16 的解压树与旧 zip。
- 根目录全部 *.bak-* 手改备份、旧语音（VoiceOverlay.exe、voice-*.py、语音输入*.bat、下载Qwen模型.bat）、重复的 VMenuSettings-Wenshu.exe / wenshu-tray.exe / VMenu.exe。

## 新的目录约定

| 位置 | 用途 |
|---|---|
| out/ | 交付物（WenshuIME-1.1.0.zip、WenshuIME-Setup-1.1.0.exe），只留当前版本 |
| packaging/ | 打包脚本、Inno 脚本、assets/（SayIt 官方安装包与配置 helper） |
| rime-sandbox/ | 仓库 profile（lua、词库、yaml），打包时作为 --ProfileRoot |
| tools/ | 用户侧工具脚本（dict-manager.ps1、add-word.ps1、build-extra-dicts.ps1），bat 用 %dp0tools\ 调用 |
| dev/probes/ | 一次性探针与手工实验脚本（不再污染根目录） |
| dev/scripts/、dev/icons/、dev/tray-brand/ | 生成脚本、图标源、托盘程序源码 |
| dev/temp/ | 临时目录，约定期清空 |
| tests/ | 可重复回归测试 |
| 根目录 | 只留安装/使用入口与打包要读取的脚本 |

打包器从根目录读取的名字是固定的，不要移动：vmenu-watcher-wenshu.ps1、WenshuSettings.ps1、repair-wenshu.ps1、update-rime-userfreq.ps1、打开文枢设置.bat、修复文枢.bat、安装*.bat、patch-build-schema.ps1。

## 构建输入目录（不是备份，禁止清理）

D:/VibeCoding/wenshu-package/download/ 存放锁定资产，缺失时构建直接失败：

- wenshu-ime-0.17.4.53-installer.exe（29,194,428 B）：上游运行时安装包，release-assets.lock.json 校验尺寸与 SHA-256。
- wenshu-ime-binaries.zip（2,429,876 B，sha256 6e06e19ae426385dcf199a4a17a2943f87a34e01e210a14d303e3c8812dae17e）：品牌化二进制。
- rime-userfreq.dll（5,386,240 B，sha256 3dd45ebc78ef941dd2cd408c43d6291c514d1792b1e3fbe62102b18800163185）：带 token 频次补丁的 librime。

tools/branded-bin/、profile-data/、scripts/、assets/ 同理，都是构建输入。

## 构建时的模型唯一性

packaging/build-release.ps1 新增 -KeepStage 开关：默认在 zip 与 Setup.exe 生成后删除 stage/ 与 out-full/，模型只留在 profile-data 一份。需要检查中间产物时加 -KeepStage。

## 本机验证

- powershell -File packaging/build-release.ps1 -Version 1.1.0 成功：zip 177.3 MB、Setup 171.3 MB，日志末尾输出 stage/out-full cleaned。
- 清理后全盘扫描 gpt2.gguf 仅 1 个文件。
- 已安装的 C:/Program Files/Wenshu 未被本次清理触碰。

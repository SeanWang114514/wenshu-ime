# 文枢输入法 1.0.16（r13 本地验收包）发布说明草案

> 状态：本地可复现安装包，**尚未发布、尚未在另一台电脑实测**。本文件仅用于发布确认后填写 GitHub Release / 网盘说明，不含虚构下载链接。

## 交付文件

- `WenshuIME-1.0.16-Setup.exe`：7-Zip 自解压安装包，138,554,593 字节，SHA-256 `6E9B09C6A83A8F7D994498405A1C9A30CC57C2B343A1F7F8B88080C03A7625B3`。
- `WenshuIME-1.0.16.zip`：同内容 ZIP，149,686,748 字节，SHA-256 `7C77969662ACD7D47439DBB5E34E1D8D928B097CC1773C6DADE5233394A3D049`。
- `SHA256SUMS.txt`：9 项交付文件校验清单（Setup、ZIP、验收清单、安装/卸载/自检脚本、UI 与语音球 exe）。
- `ACCEPTANCE-CHECKLIST.md`：另一台电脑逐步验收清单。

## 本次包含

- 界面去小狼毫品牌：设置标题为「文枢输入法 · 可视化设置」，移除「打开小狼毫原生设置」入口；底层仍为 Rime/Weasel 引擎。
- 候选词旁状态图标保留：中文态「中」方格、英文态红框 A，与参考图一致。
- 最近上屏词块预测：最多参考最近 4 个词块，句界阻断，候选内 bigram 连贯度加成；`STRONG_P=0.001`。
- 语音悬浮球：候选窗上方居中，跟随候选窗移动，DPI 与显示器工作区钳制，不抢焦点。
- 安装链路：自启 watcher / 语音球 / 服务；自检与卸载脚本安装到程序目录；部署失败写 `%APPDATA%\Wenshu\deploy-failed.txt`。
- 安装链路复核（r13）：repair-wenshu.ps1 现在会真正重跑 WenshuDeployer /deploy，只有退出码为 0 才清除 deploy-failed.txt；进程存在不再被当作部署成功。自检对自启项做完整路径相等校验，`VoiceOverlay.exe.bak` 这类后缀目标会判 FAIL。
- README 的配置目录统一改为 `%APPDATA%\Wenshu`；r12 发布说明中的 ZIP 哈希笔误已修正。
- 数据保留：卸载删除程序与自启项，保留 `%APPDATA%\Wenshu` 用户词库和配置。

## 安装与验收

1. 双击 `WenshuIME-1.0.16-Setup.exe`，同意 UAC 提权，等待 `Setup finished`。
2. 双击 `%ProgramFiles%\Wenshu\verify-install.bat`，把 `ACCEPT_RESULT: PASS 24/24` 那段输出保存。
3. 按 `ACCEPTANCE-CHECKLIST.md` 检查图标、候选预测、语音球位置、自启和卸载。

## 已知限制

- 未在另一台电脑或洁净 Windows 虚拟机完成真实安装；管理员权限、TSF 注册、部署器、进程拉起在隔离演练中为 stub。
- 本地构建为 x64 GNU；ARM64/x86 未验证。
- GitHub 上旧 release `v0.17.4.53-wenshu` 不含新 UI/语音球，也没有 llama-server.exe 或 Qwen GGUF；离线 ASR 运行未验证。
- 预测准确率来自小样本候选重排代理指标（top1 0.4836→0.7233）与 20 种子留出验证；语料运行时抓取、用完即弃，不是真实输入法端到端准确率。
- 仓库无 NSIS 源码；本包为自解压 + PowerShell 安装，非 NSIS installer。
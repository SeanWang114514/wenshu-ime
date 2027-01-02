# 文枢 1.1.10：候选整句一致性与启动恢复

本版修复属于通用候选生成/融合与 native 重选链路，不是为“和”“终止”等词添加规则。

- 旧固定集：177/181→178/181，0 执行错误，无原通过项回退；分段上下文 19/19。
- 16 项边界例 15/16，人工故障 2/5→4/5。无上文“中止/终止”仍有歧义，有“请”时目标第一；不是任意测试集准确率保证。
- 保留本地 GPT-2、原上下文预算、映射模型和按需 KV；没有再次下载模型。
- TSF 首次断线恢复使用同目录服务器，繁忙连接有界；缺 schema 图标时使用随包图标。
- 标准 141 键短测均值 39.35→43.57ms，P95 72.60→79.72ms，负载约 72–73% 内存；本版不能声称解决所有卡顿。

独立安装包包含 Wenshu TSF/Server/Rime、词库和本地模型，不需要预装外部小狼毫；仍基于开源 Weasel/Rime/Nova 代码，并非重写或去除其许可证义务。ZIP 为安装载荷，不是无需 TSF 注册的便携版。

本机自动部署遭遇 Program Files 写权限拒绝，旧安装仍在运行。安装新版需管理员权限；新 TSF 需新开应用/下一次登录加载，勿强杀正在使用的应用。用户中止桌面自动化后未恢复 GUI，按 Win 键及真实冷启动仍待实机验证。

完整根因、方法、证据与限制见 [通用修复报告](CONTEXT-STARTUP-GENERAL-FIX-20270102.md)。安装包摘要与发布验证将随产物归档。

## 发布产物与验证

干净构建 `ea87471`，`gitDirtyFiles=0`、`missing=[]`、`unwiredFilters=[]`；宿主 commit/run 和六项摘要记录在 `build-info.json.nativeRuntime`。Inno Setup 生成版本 1.1.10.0，存在继承的“管理员安装涉及 per-user 区域”编译警告，未将其隐去；不同管理员账号安装的行为尚未验收。

- `WenshuIME-Setup-1.1.10.exe`：202,247,236 字节，SHA-256 `4D77DA90DAF29FA6459262A4B285FD1E9BBC3FCB2E162B790169A34C6E6C1144`。
- `WenshuIME-1.1.10.zip`：210,869,511 字节，SHA-256 `91ED7DA8E1D68BFB9C76A34D736F9BD3B3462765E152EA2808CC5E5F00DF3D50`。
- `Wenshu-native-runtime-1.1.10.zip`：六个已钉住 native 二进制，SHA-256 `992931EE744F09FB65A7003CD59710BEDCB5C9E7FB19FFC376397495456F1CAA`。
- `Wenshu-native-source-1.1.10.zip`：本次对应插件源码/头文件/CMake/来源说明，SHA-256 `01EE786BF80B81926A3CA2AF2BB752504990C2D8CEB2042A5932F45337F2B218`。

13/13 隔离文件安装/升级/篡改拒绝；SourceRehearsal 自检 36/36（明确跳过注册表和进程）。ZIP 225 条目、221 个清单文件全部摘要一致，无外部小狼毫二进制和用户词库文件。全新 ASCII/中文用户目录以包内源配置重新部署，`nova_lm_ready=1`、`prediction/status=ok`，可完整选中上屏“有”“终止和发送”，无用户目录模型副本，使用包内共享模型。不是第二台电脑系统安装或实际 TSF 窗口验收。

本机证据：调研目录 `output/general-fix-20270102/package-validation.json`、`package-verify.log`、`zip-validation.json`、`package-fresh/ascii.json`、`package-fresh/unicode.json`、`package-build-final.log`。

## GitHub 发布核验

2027-01-02 11:06（UTC+8）公开发布 [v1.1.10](https://github.com/SeanWang114514/wenshu-ime/releases/tag/v1.1.10)，tag 指向 `063b32030d63b0a0e354615930e55283f2ae97fd`，包含实现提交 `ea87471`。五个资产远端大小及 SHA-256 digest 均与本地一致。重新从公开 Release 下载 ZIP，整体摘要仍为 `91ED7DA8E1D68BFB9C76A34D736F9BD3B3462765E152EA2808CC5E5F00DF3D50`，内部221项清单复验通过。证据 `github-release.json`、`github-uploaded.json`、`redownload-validation.json`；首轮上传网络EOF后按草稿上传/校验/公开发布恢复，最终不是草稿。

181例成绩使用现用配置的隔离副本、关闭学习/用户频次/用户词典，不是带用户个性词库的桌面成绩。全新包测试验证共享模型查找和完整输入提交，未在第二台电脑运行完整181例。最终再次检查生产PID2592、rimeD3F39F2B、filterA5AF7600/capture36402325未变。

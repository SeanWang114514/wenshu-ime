# 文枢 1.1.11：内置文枢语音

## 本版变化

文枢语音从 SayIt 2.2.12 源码构建为 `voice/WenshuVoice.exe`，随文枢统一安装，从文枢设置中心打开或退出；不再捆绑/运行官方 SayIt 安装器，不需要另装 SayIt，也不需要预装外部小狼毫。独立进程隔离语音设备、模型和 WebView，不把 ASR 或网络请求塞入 TSF 打字线程。

保留听写、本地/在线 ASR、润色/翻译、热词与分应用规则、快捷键、悬浮球、全屏手势门控和白名单，以及文件转写、字幕、会议、助手、插件和模型管理入口。这里的“保留”指相应源码与入口没有删掉，不是逐项完成真实设备验收的声明。

禁用 SayIt 另一套键盘输入法和注册入口、重复托盘、自启设置及官方整应用替换更新。语音更新随文枢版本分发；语音数据使用独立标识 `com.wenshu.voice`，不自动复制独立 SayIt 的密钥、历史或配置，也不卸载用户独立安装的 SayIt。去掉旧安装器、桥接脚本和无效安装选项。

首次不绑定 CapsLock 或其他听写快捷键，需主动配置；旧 identifier `com.vibecode.sayit` 不参与文枢的配置回退与重置。升级或卸载时若内置语音及其 sidecar 仍在运行，会提示先保存任务并退出，而不是强杀录音进程。

键盘沿用 1.1.10 的 Rime/Nova/GPT-2 与宿主固定运行时；本版不宣称提升候选准确率或修复所有卡顿。既有本地 GPT-2 已复用，没有重复下载；它不是语音识别模型。语音模型/在线服务需要首次主动配置；不默认录音、启用悬浮球或调用收费 API。

## 已实测

- 内置语音 release 构建、前端类型检查通过；状态查询无 GUI 退出 0，独立 IME 注册入口拒绝并退出 2。
- 隔离新装/升级文件复制、用户配置保留、GPT-2/Lua/语音载荷篡改拒绝、运行语音阻止升级等检查的最终结果记录在本轮证据；安装自检 SourceRehearsal 明确跳过系统注册表/运行进程。
- 最终安装包内容、完整摘要清单与 GitHub 资产以调研目录本轮证据中的最终文件为准，不将早期包摘要冒充最终包。

最终包由干净产品提交 `9895c03980ce2fc7f65f81c01f04e9725596fc4f` 构建，`gitDirtyFiles=0`；语音对应源码快照为 `03f32522269a09ae41a44cf71e8b489e08b85f35`，运行时代码提交 `d3eafb7`，后续提交仅增补前端测试。审查后三处风险修正均包含在此二进制中。前端原模式定向25项、内置导航2项及独立编译原状态摘要模块1项测试通过；不将其当成完整Rust应用测试，新增持久化/默认键的Rust全应用测试未执行。

最终载荷隔离检查 **23/23**、SourceRehearsal 自检 **37/37**；ZIP **262** 条目，根清单 **258** 项、语音子清单 **40** 项全部摘要一致，无旧 SayIt 安装器或用户学习库。和已发布1.1.10完整ZIP比较的10项键盘引擎/宿主/Lua/模型均未改变；旧stage缺模型，改用完整归档对照，未将缺文件误判为模型变化。

| 产物 | 字节 | SHA-256 |
| --- | ---: | --- |
| `WenshuIME-Setup-1.1.11.exe` | 203054350 | `8046689b6d97892ec32e6066ac054ec186b3f6beba93ab60c15b4a68c225d7ec` |
| `WenshuIME-1.1.11.zip` | 239131639 | `2e1edc266be7d6f96af0cb869f1b7d853a344550a5b2df9392ed10d73221b183` |
| `Wenshu-voice-source-1.1.11.zip` | 48597228 | `e851c791c5d5c8fbe20791a2b99858f1c88e1af68580af2a92a0b16f9c7c6938` |

`WenshuVoice.exe` 为62261248字节，SHA-256 `6b888d546adce5030075d1be4538d13d1f867eddf85097ac06f2cdb146d4eba8`；隔离状态查询0、IME注册拒绝2、无实例退出0，未生成用户配置。Inno仍报告继承的管理员安装涉及per-user区域警告，未隐藏；不同管理员账号安装尚未验收。

本机证据：调研目录 `output/sayit-integration-20270102/` 下 `review-resolution.md`、`voice-binary-final.json`、`package-final.log`、`payload-final.json`、`verify-final.log`、`zip-final-validation.json`、`keyboard-unchanged.json`。GitHub公开状态和回下载以发布后核验记录为准。

## 来源与许可

原语音作者与上游项目：[henjicc/say-it](https://github.com/henjicc/say-it)，基线 v2.2.12 / `489b7a4e23079ce5e0c157d0b542d430b186fb6a`，GPL-3.0-only。文枢定制源码：[SeanWang114514/say-it 的 feat/wenshu-voice 分支](https://github.com/SeanWang114514/say-it/tree/feat/wenshu-voice)，精确提交记录在安装包 `voice/source.json` 和 `build-info.json.voiceSource`。Release 同时提供完整语音源码快照、构建说明、锁文件与摘要。依赖和 OCR 资源的适用许可证保留在 `voice/resources/licenses/`。

宿主/引擎与 v1.1.10 相同，其构建来源在 `packaging/native-runtime.lock.json`；对应 native 源码与运行时归档继续随发布提供。产品基于 Weasel/Rime/Nova 等开源组件，独立安装不等于去掉上游代码或许可证义务。

## 安装与待验收

下载 `WenshuIME-Setup-1.1.11.exe` 并以管理员权限运行向导。ZIP 是完整安装载荷，不是免 TSF 注册的便携版。需要 Windows 10/11 x64，语音界面需要 Edge WebView2 Runtime（Windows 11 通常自带）。安装语音组件不等于已经配置好 ASR 模型或在线服务。

本轮没有自动替换本机现用输入法，没有运行管理员安装、操作真实桌面或麦克风。真实首次引导、语音识别与文本上屏、全屏/白名单、进程退出、Win 键视觉、冷启动以及第二台 Windows 的系统安装/卸载仍需验收。建议先完成管理员安装，新开使用输入法的应用或重新登录后，从“文枢设置 → 语音 → 打开文枢语音”主动配置和测试。

## GitHub 发布核验

2027-01-02 13:37（UTC+8）公开发布 [v1.1.11](https://github.com/SeanWang114514/wenshu-ime/releases/tag/v1.1.11)，非草稿、非预发布，tag对应干净构建提交 `9895c03`。六个附件为安装EXE、完整ZIP、native运行时、native源码、完整语音源码与SHA256SUMS；全部远端大小和digest匹配本地产物。13:39从公开URL重新下载EXE及ZIP，整体SHA-256仍与上表一致，ZIP根258项和voice40项清单再次全过。不是仅验证上传API返回成功。

证据：调研目录本轮 `github-release.json`、`github-uploaded.json`、`redownload-exe.json`、`redownload-zip.json`。实际下载 [安装向导](https://github.com/SeanWang114514/wenshu-ime/releases/download/v1.1.11/WenshuIME-Setup-1.1.11.exe) 或 [完整ZIP](https://github.com/SeanWang114514/wenshu-ime/releases/download/v1.1.11/WenshuIME-1.1.11.zip)。

本机只读快照显示独立SayIt仍在运行，内置WenshuVoice未驻留；此任务没有停止或卸载旧SayIt。体验内置版前先手动退出独立SayIt，避免两套快捷键/手势监听。安装后主动选择识别模型或服务与快捷键，再启用需要的悬浮球/手势。先用本地模型测试录音取消、文本上屏、普通CapsLock，以及全屏无手势/白名单放行/退出全屏恢复；这些目前仍是人工待验收项。

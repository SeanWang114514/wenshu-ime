# 文枢输入法 · 上游调研

## 2027-01-02 V 菜单修复后续：已部署，真实记事本验收通过

- 已按用户再次“继续”授权，将宿主Server与x86/x64 TSF三件套备份后经管理员辅助部署；安装摘要与验证载荷一致，Server从PID2592切至2100，普通用户进程启动。备份 `backup/vmenu-host-20270102-133227/`，未强制关闭已有用户应用。
- 新开记事本PID25556确认加载新DLL。真实鼠标/键盘实测：剪贴板/主菜单/常用语说明点击空白后0字符、不误上屏；选择剪贴板真实条目rr可上屏且空白点击不删除，Enter追加正常；切换查找框后说明消失且正文保留；ni+空格可提交“你”且不被取消逻辑删掉。候选外框目视未见高亮越界。10项观察记录含边框目视，基于截图/标题/字符数，不是UIA自动断言。
- 最终rime.dll、外观源/构建配置、方案custom和prediction_filter摘要均未变；不重置用户词库。已有应用可能仍加载旧TSF，保存后重新打开才会加载新版。**本次为本机补丁，未提交发布，已发布1.1.11包不含本补丁；安装现有发行包可能覆盖。**
- 证据 `output/vmenu-cancel-20270102/{deployment-result,notepad-loaded-modules,live-checks,final-verification}.json`、`live-*.png`；完整记录 `docs/V菜单空白取消与候选窗边框-修复记录-20270102.md`。此前“未部署”小节保留为修复阶段历史，本节为本任务最新状态。

## 2027-01-02 13:39 收尾：内置文枢语音1.1.11已公开发布，本机未部署

- 已实测：GitHub [v1.1.11](https://github.com/SeanWang114514/wenshu-ime/releases/tag/v1.1.11) 非草稿/非预发布，构建/tag `9895c03980ce2fc7f65f81c01f04e9725596fc4f`，干净构建 `gitDirtyFiles=0`；产品main/集成分支均已推送发布核验文档提交 `d994bbdbc10cd6caa97beb5697d5f0874be7f263`，没有移动已发布tag。语音源码 `SeanWang114514/say-it:feat/wenshu-voice` 已推 `03f32522269a09ae41a44cf71e8b489e08b85f35`（运行时代码d3eafb7，后续仅测试），完整对应源码已作为附件。两工作树干净且与各自远端一致；latest核验仍为v1.1.11/六附件。不向henjicc上游推送、不动原脏仓。
- 已实测：最终内置语音62261248字节/SHA `6b888d54…4eba8`；状态0、IME注册拒绝2、无实例退出0，隔离LOCALAPPDATA无新增配置；release构建完成。前端原模式定向25项/内置导航2项、独立编译原状态模块1项通过；新增持久化和默认键的Rust全应用测试未执行，编译不等于这些单测或设备交互通过。
- 已实测：最终载荷23/23、自检37/37（SourceRehearsal跳过系统注册表/进程）；ZIP262条目、根清单258文件/voice40文件全部摘要匹配；无旧SayIt安装器/桥接目录、无用户学习库。键盘10项引擎/宿主/Lua/模型与完整1.1.10 ZIP一致。旧stage缺GPT2已记录并改用完整归档对照，不将缺文件误当模型变化，不重跑旧候选测试、不重复下载模型。
- 已实测：六附件远端大小/digest全匹配。13:39公开回下载EXE和ZIP，EXE203054350字节/SHA `8046689b6d97892ec32e6066ac054ec186b3f6beba93ab60c15b4a68c225d7ec`；ZIP239131639字节/SHA `2e1edc266be7d6f96af0cb869f1b7d853a344550a5b2df9392ed10d73221b183`，内部清单再验全过。源码许可/构建说明和WebView2前提已写入报告，不以安装包存在冒充跨机系统安装成功。
- **本机未部署/设备未验收**：13:37只读快照为WenshuServer PID2100、已安装rime仍D3F39F2B；独立SayIt PID3504仍在运行，内置WenshuVoice未驻留。本轮没有主动停止生产、没有管理员安装、没有改方案/词库/注册表、没有录音/真实全屏GUI/收费服务请求；不能用此前PID2592的旧记录假装当前PID不变。体验新版需管理员安装并手动退出独立SayIt防双监听，再主动配置ASR/快捷键。首次引导、识别/上屏、全屏白名单、真实退出、Win键/冷启动、不同管理员账号及第二台Windows安装卸载仍待验收。
- 证据：`output/sayit-integration-20270102/{voice-binary-final,payload-final,zip-final-validation,keyboard-unchanged,github-release,github-uploaded,redownload-exe,redownload-zip,production-readonly-final}.json`、`verify-final.log`、`tauri-reviewed-build.log`、`review-resolution.md`；产品报告 `D:/VibeCoding/wenshu-voice-integration-20270102/docs/RELEASE-1.1.11.md`。Inno继承的UsedUserAreasWarning保留披露；发布前审查三项数据/键盘/录音风险已处理，初版包没有发布。

## 2027-01-02 V 菜单说明误上屏及候选边框：源码已修复，未部署

- 独立宿主 worktree `D:/weasel-build/vmenu-cancel-20270102`，基于 `906f27a`，未提交/推送。通过服务端功能状态标记与 TSF 终止回调现有写锁同步清空功能说明，明确提交真实内容后复位；不按“剪贴板”字面过滤。候选填充/描边裁剪到圆角外框内侧，保留用户主题和点击区。
- 已实测：32/64 位宿主编译通过；新增协议状态用例两架构通过；源码检查8/8；独立进程加载新DLL，在真实TSF范围上模拟终止、故意拒绝后续异步编辑，功能说明仍立即消失，同名普通输入不进入同步删除。96/144/192 DPI实际绘制像素测试均为0越界，已查看144 DPI离屏渲染。
- 不是完整GUI验收：未在用户应用实际点击空白、切换焦点或选剪贴板条目；旧解析套件默认test_4因过期协议崩溃，新增定向入口通过不等于旧套件全过。未部署、未重启、未注册新输入法，生产Server最后仍PID2592；其他会话修改保留。
- 记录 `docs/V菜单空白取消与候选窗边框-修复记录-20270102.md`；二进制、补丁、摘要及测试证据 `output/vmenu-cancel-20270102/`。Server与两架构TSF须成套更新后再做真实应用验收。

## 2027-01-02 SayIt 内置文枢：实施完成，最终审查后构建/发布进行中

- 已实测：用户确认后在隔离工作树实施；文枢源码分支 `feat/wenshu-voice-integration`，语音定制源码 `SeanWang114514/say-it:feat/wenshu-voice` 已推送 `d3eafb74880df1518ad59d5e0c60925536d3fa1f`，未推上游、未覆盖原文枢脏树。前端类型检查通过，早期内置 release 构建成功；无 GUI 状态查询退出0，独立IME注册入口退出2，隔离APPDATA未写数据。审查后源码重新构建中，旧包摘要不作为最终发布摘要。
- 源码实现：`voice/WenshuVoice.exe` 随文枢安装；设置页直接状态/打开/退出，禁用独立TSF/水杉、重复托盘、自启和官方整应用替换通道；语音数据标识 `com.wenshu.voice`。保留大部分语音/字幕/会议/助手/插件入口，但未逐项实机验收，不声称功能百分比。
- 审查矛盾先记录并修正：初版更换identifier仍有 `com.vibecode.sayit` 配置回退/重置路径、默认CapsLock抢键、升级强杀录音进程；已在源码改为空旧标识表、首次不绑定听写键、语音运行时拒绝升级/卸载。初版悬浮球默认启用与安装文案不一致，已改为关闭。针对最终代码正在重建，不发布初版。
- 已实测：当前脚本隔离安装/保留用户数据/篡改拒绝/运行中升级保护23项通过；早期stage SourceRehearsal37项和ZIP语音38文件摘要通过，最终stage须重验。证据 `output/sayit-integration-20270102/pre-final-test.json`、`stage-verify.log`、`status.out`、`ime-reject.err`、`tauri-reviewed-build.log`。
- 未部署：没有管理员系统安装、没有真实麦克风或全屏/鼠标交互、没有替换当前输入法/方案/词库/注册表、没有复制独立SayIt密钥或重复下载GPT-2。需要WebView2的真实首次启动与第二台Windows安装/卸载仍待验收。

## 2027-01-02 新任务：SayIt 源码内置集成评估（待确认实施）

- 只读核对：文枢voice.rs目前仅调用配置SayIt.ps1的Status/Open，包内仍是2.2.7外部安装器；本地say-it-fullscreen源码为2.2.12/489b7a4，Tauri2+Rust+React、GPL-3.0-only，含未提交全屏/白名单补丁。没有将该脏目录当成可直接发布的干净上游。
- 推荐：一个文枢产品/安装器/入口/更新责任，语音作为内置可隔离进程而非塞进TSF按键线程。保留听写、本地/在线ASR、热词/润色/翻译/改写、悬浮球/快捷键/全屏白名单；字幕/会议/助手等高级功能保留但懒启动。精简重复安装/托盘/自启/整应用更新外壳及Windows无关发行载荷。
- 已发现冲突：新版SayIt自带另一套TSF/水杉输入法及独立官方更新通道，不能默认替换文枢现有Rime/Nova/GPT2。GPL对应源码、依赖/模型许可必须保留核对；现有GPT2不是ASR模型，不可混用或重复下载。
- 计划与功能矩阵：`docs/SayIt内置文枢-集成计划-20270102.md`。本轮仅评估/写计划，未修改产品源码、配置、安装状态、用户词库，未启动/停止SayIt、未录音、未操作GUI、未调用收费服务。等待用户确认范围后实施。

## 2027-01-02 11:06 收尾：1.1.10 已公开发布，本机仍未部署

- 已实测：GitHub [v1.1.10](https://github.com/SeanWang114514/wenshu-ime/releases/tag/v1.1.10) 非草稿发布，tag `063b32030d63b0a0e354615930e55283f2ae97fd`，实现 `ea87471`；main/修复分支均已推送。源码与完整报告在隔离产品worktree，不动原仓库其他会话修改。
- 五个资产（向导EXE、完整ZIP、native二进制、native源码、摘要）远端大小/digest全部与本地一致；公开重新下载ZIP `91ED7DA8E1D68BFB9C76A34D736F9BD3B3462765E152EA2808CC5E5F00DF3D50`，221项清单复验通过。EXE `4D77DA90DAF29FA6459262A4B285FD1E9BBC3FCB2E162B790169A34C6E6C1144`，202247236字节。
- 干净构建ea87471、gitDirtyFiles=0、missing/unwired=[]；隔离文件安装/升级/篡改13/13、自检SourceRehearsal36/36；全新ASCII及中文用户目录用包内源配置重新部署，Nova ready=1、预测ok，可完整选择提交“有”“终止和发送”，无用户目录模型副本。未做第二台Windows系统安装/卸载。
- **本机部署仍受权限阻断**：最终核对WenshuServer PID2592未变，rime D3F39F2B、filter A5AF7600、capture36402325未变。安装包已就绪不等于现用输入法已更新。需用户管理员安装，之后新开应用/下一次登录加载新TSF；真实Win键视觉与冷启动仍待验收。
- 结果仍为旧集178/181、边界15/16、人工故障4/5、分段19/19；不保证任意输入意图，不隐瞒141键短测39.35→43.57ms。没有继续GUI操作，没有重复下载GPT-2，没有修改方案/词库/注册表。
- 证据：`output/general-fix-20270102/github-release.json`、`github-uploaded.json`、`redownload-validation.json`、`package-validation.json`、`package-verify.log`、`package-fresh/`；报告 `D:/VibeCoding/wenshu-fix-20270102/docs/RELEASE-1.1.10.md` 和 `docs/CONTEXT-STARTUP-GENERAL-FIX-20270102.md`。首轮发布因网络EOF失败，已分步重传恢复；未把失败草稿当发布成功。

## 2027-01-02 10:55 本轮：候选与启动通用修复已验证，部署被写权限阻断

- 已实测：隔离产品分支 `D:/VibeCoding/wenshu-fix-20270102`、提交 `ea87471`。补齐有界后缀完整句，并在 native 前送入评分池；新整句备选不再按到达序扣分。native 从同一已评分合法整句协调改写，避免边缘概率独立投票拼出低分混搭；未添加词语特判、未下载模型、未修改原文枢脏工作树。
- 已实测：同条件六份旧集实际 **181 例**（before147 为历史文件名）首选 177→178/181，0 执行错误、无原通过项回退，仅 sr-08 第2→1；MRR 0.986188→0.988950。16 边界开发例 15/16；人工故障注入 2/5→4/5（不是截图真实复现）。无上文最终“中止和发送”第一、“终止和发送”第二，有“请”时目标第一；不保证任意数据集准确率。
- 已实测：分段 19/19，前一整句＋当前片段/逗号/C++ 消费测试通过，预测 mock 39 组及其余8个 Lua脚本通过；模型冷启动/缺失/禁用均能完整上屏。新 DLL `66CF04DDB38DD854E13E631F1F1B19B295E7E160E43C469D251E9890F2977C21`，tree_lm.h 与 D3 活跃内存版相同，保留映射/按需KV。
- 实测限制：141键/版标准短测、自然内存 72.21%/73.41%，均值39.35→43.57ms、P95 72.60→79.72ms；不能称卡顿已修好。本轮未重做小时长测。
- 宿主源码推断＋构建实测：`weasel-vmenu:fix/context-startup-20270102` 的 `906f27a` / CI `53235764915` 成功，release `wenshu-43`。修复不存在的 start_service.bat、跨线程 COM 恢复、管道繁忙无界等待、schema 前旧图标回退。源码3项、Windows pipe missing/busy/recovered（繁忙62ms）、图标helper4状态通过。真实开机、按Win键视觉仍待验证，用户停止GUI后未恢复自动操作。
- **本机未部署**：部署先因模型保护路径误写而在写入前退出，改为实际用户路径后在创建 `C:/Program Files/Wenshu/rime.dll.new-*` 时 Access denied；未停止生产服务、未替换任何运行文件。再次核验：PID仍2592，rime.dll仍D3F39F2B，filter仍A5AF7600，capture仍36402325。未改注册表、方案或真实用户词库；不将隔离成功冒充当前输入法已修好。
- 证据：`output/general-fix-20270102/` 的 `comparison.json`、`final181.json`、`final-boundaries.json`、`joint-fusion-faults.json`、`final-selected.json`、`final-sentence.log`、`final-unit39.log`、`final-lua-tests.log`、`fallback/`、`latency-before/after.json`、`deployment.log`；完整报告 `D:/VibeCoding/wenshu-fix-20270102/docs/CONTEXT-STARTUP-GENERAL-FIX-20270102.md`。
- 进行中：1.1.10 独立引导包及GitHub发布。首个默认打包数据源缺少模型而预检拒绝，已改用冻结的 `D:/VibeCoding/pack119` 既有模型数据源重建；未重复下载模型、不以 AllowMissing 绕过检查。

2027-01-02：GitHub SeanWang114514/wenshu-ime 最新版 v1.1.9（e3da477，main 7265655）公开回下载校验完成。D:/VibeCoding/pack119/direct/ 下 EXE、redownload/ 下 ZIP 和摘要与本地逐一相符，ZIP 内 221 项通过，remote.log 中文路径 Nova ready=1、prediction/status=ok、you 首选有。未做第二台电脑系统安装卸载。

2027-01-02：1.1.9 引擎与预测 Lua 已部署，PID 24428。更正旧记录：长测配置与发布 Lua 不同，不能合并结论。诊断 11/12，见 docs/Nova活跃内存与稳定性-实验记录-20270101.md:3。

2027-01-02：D3F39F2B 隔离 3602.54 秒、11040 次完整提交，后半程私有提交 117.3 MiB、工作集 237.6 MiB。轮末 KV 恒定 9 MiB；回放器保留检查点造成测量偏差，不能将 +0.023 MiB/分钟归为引擎泄漏。独立补丁未部署。见 docs/Nova活跃内存与稳定性-实验记录-20270101.md:3、output/nova-active-memory-20270101/active-after-3600s.jsonl。

## 2027-01-01 22:59 活跃内存第二轮（隔离测试完成，未部署）

- 新版 D3F39F2B…B165：保留模型、2048 节点上限、96 字上下文和候选预算，KV 从固定提交 72 MiB 改为按需 128/256/512/1024/2048 分级提交、截断后回收尾页。常见/连续负载提交 4.5–9 MiB；三轮 2048 节点 native 评分摘要与基线逐位一致（含提交失败/部分失败后重试）。
- 两版各 600 秒连续输入：基线 1750 次/14700 键，新版 1810 次/15204 键；共同 1750 次候选/上下文/实际上屏零差异，均正常完成。后半程私有提交中位 174.9→114.4 MiB（-60.5 MiB），工作集 234.8→234.1 MiB（无显著物理内存下降）；新版后半程私有提交拟合增长约 0.01 MiB/分钟，句柄 150–152，不证明数小时无泄漏。
- 冻结生产 Lua 的 147 例两版均 137/147 完整正确，0 错误/部分选择/预编辑不匹配，全部候选顺序/来源/目标排名/实际提交零差异；本轮不是上轮仓库 Lua 修复下的 143/147，不混用。分段回归 19/19；保留上文「一」的原会话六次缩时卸载唤醒全部通过。
- 默认 300 秒配置下真实等待 306 秒后的唤醒已通过：原会话上文和候选保持，工作集 193.2→64.4 MiB，私有提交 81.9→51.4 MiB，按键后 332.86 ms 恢复。只测等待前后，不宣称精确在第 300 秒卸载。尚未部署/重启/上传，生产 DLL 仍 7A8F596B…6C82；最终 verification-manifest.json 核验通过，冻结 profile 摘要不变，无遗留测试负载。
- 证据：`docs/Nova活跃内存与稳定性-计划-20270101.md`、`docs/Nova活跃内存与稳定性-实验记录-20270101.md`、`output/nova-active-memory-20270101/{active-comparison,legacy147-comparison,selected19-after}.json`、`idle-valid-new.jsonl`。早期非 rime.dll 文件名的试验漏载辅助神经模块，已单列无效，不用于性能或质量成绩。

2027-01-01 22:00 更正：最终部署 7A8F596B…6C82，PID 22800。首版新会话测试未覆盖原会话，已修复同会话唤醒及定时器退出；缩短超时隔离测试工作集 212.9→71.4 MiB，同会话恢复，19/19。证据 docs/NOVA-MEMORY-20270101.md:3、output/wenshu-memory-20270101/final-live.json。未达活跃总工作集 100 MiB 目标。

## 2027-01-01 文枢内存优化（已部署，21:55）

- 已实测：GPT-2 权重改只读内存映射，隔离进程私有提交 289.6→157.4 MiB（-132.2 MiB）；10 条固定查询候选顺序/来源/状态与旧 DLL 完全一致；19 项分段上下文回归全部通过。
- 已实测：默认空闲 300 秒自动卸载模型（可配置 `nova_lm/idle_unload_seconds`，0 关闭）；2 秒阈值探针中工作集 213.0→72.5 MiB、私有 160.9→59.9 MiB，首次重新加载 491.77 ms，`nova_lm_ready=1`，候选恢复。
- 已部署：`C:\Program Files\Wenshu\rime.dll` SHA-256 `3C5E8441…C29A`，旧 DLL 备份 `output/wenshu-memory-20270101/backup-rime.dll`；本机缺失的 GPT-2 已用本地同哈希模型恢复至 `%APPDATA%\Wenshu\nova_lm\gpt2.gguf`（`B72E0C87…1708E3`）。未改 Lua、方案、注册表、用户词库。
- 部署后 PID 26852，`/nascii` 退出码 0；21:55:37 实测工作集 239.2 MiB、私有提交 199.4 MiB、私有工作集 88.4 MiB（部署前长运行约 200.2 MiB）。未做真实 TSF GUI 长时输入、5 分钟空闲首键体感；未提交/推送。
- 证据：`docs/NOVA-MEMORY-20270101.md`、`output/wenshu-memory-20270101/`（含备份、源码副本、隔离回放、部署后快照）。

## 2027-01-01 新反馈：本机/本季输入法与 Nova 高分候选接入（计划待确认）

- 用户新截图：前文「部署」、预编辑 `ben ji shu ru fa`、候选「本季输入法」，目标「本机输入法」；要求把 Nova 前列高分候选并入文枢。尚未做本样例的新回放，不以截图推断模型收到上下文或已经就绪。
- 只读源码证据：native `D:\VibeCoding\nova-rime-build\nova-lm\nova_lm.cc:1400`–1407 有完整句子评分池，但 `:605`–610 仅覆盖首候选，没有 Top-N 完整导出通路。建议复用已有推理结果导出有界候选，而非继续堆叠首位融合规则；候选必须核对当前输入/上下文/活动区间/读音，保留基础候选及用户固定选择。
- 当前 HEAD 9bae27d 已推送但尚未部署；数字 Enter 仍为未提交/未部署改动，保持不动。生产服务器 PID 23116，安装 DLL SHA-256 980605D9…9828B。
- 补充核查：默认用户模型路径及 `C:\Program Files\Wenshu\data\nova_lm\gpt2.gguf` 均不存在，本地仓库副本摘要仍为 B72E0C87…8E3。**缺文件不等同于运行中进程内存没有模型**，更正前轮对此过强的推断；新进程加载和当前会话状态待验证，不重启生产、不重复下载。
- 方案与实验判据见 `docs/Nova高分候选并入文枢-计划-20270101.md`；本轮仅只读核对和记录，待用户确认后实施，不操作桌面、不修改生产或外部参考仓库。

## 2027-01-01 更新：数字收藏候选 Enter 上屏（源码已修，未部署）

- 用户要求截图数字收藏候选改为 Enter 确认，其他按键不补全；普通数字仍逐键输入，只在 Enter 提交候选余量、不重复已输入前缀，鼠标直接选词路径不改。
- 修改仓库 `D:\VibeCoding\wenshu-ime\rime-sandbox/lua/num_live_proc.lua`，仅数字零宽组合活动、无修饰键 Enter（0x0d/0xff0d/0xff8d）、当前高亮候选为 `num_live` 才补全；无候选时不提交内部零宽输入。更新 `tests/test_num_live_digit.py` 与 `tests/test_num_live_commit.py`。
- 已实测：四项脚本 test_num_live_digit、test_num_live_commit、test_digit_edit、test_digit_events 均退出 0。覆盖 Enter 补全、空格/Tab/Esc/左方向键/字母不补全、退格恢复、连续及交叠数字键、候选 API 不重复前缀、显示元数据兼容。真实 DLL 在 ASCII 临时 profile、独立 APPDATA/LOCALAPPDATA、关闭学习/用户词频/用户词典下执行；仅验证数字路径，不作 GPT-2 或预测准确率结论。
- 未部署、未重启生产服务器、未操作桌面 GUI、未提交或推送本次数字符改动。待确认生产部署/重载后验证实际输入框。
- 证据：`docs/数字候选-Enter上屏-20270101.md`、`output/numeric-enter-20270101/test-summary.txt`；任务文件已同步，旧图标/候选修复改动保留。

## 2027-01-01 更新：候选异常普遍性修复（已测试，未部署）

- 关联源码仓库：`D:\VibeCoding\wenshu-ime`，修复文件 `rime-sandbox/lua/prediction_filter.lua`；报告 `docs/PREDICTION-FUSION-UNIVERSAL-FIX-20270101.md`。本轮按用户确认执行「先完成通用修复、通过回归测试，再提交并推送 GitHub」；未部署、未打包、未操作 GUI、未改生产 Lua/方案/词库/注册表。
- 通用机制 1（整句组合补全）：`prediction_filter.lua` 新增 `expand_sentences`。仅当基准整句为完整活动区间 `sentence`、全汉字、音节数=字数≥3 且 preedit 拼回原输入段时，从精确同音、同起点、同音节边界的前缀 `phrase` 候选补出整句组合；后缀取自基准整句；最多 4 条、受总模型池 12 上限约束；保留半串候选、去重、跳过 `guard_blocked_text`；模型失败/pins/特殊输入时原序返回。
- 通用机制 2（上下文增益纠偏）：模型融合后，仅当有上下文、模型首选不是融合赢家、模型归一化分差 ≥1.0 nat/汉字且同汉字长度时，额外用空上下文给「模型首选 + 融合赢家」打分；要求模型首选空上下文增益 ≥0.25 nat/汉字且比赢家增益高 ≥0.05 才移到首位。用于区分「上下文真的支持该候选」与模型对某词的全局词义偏置，避免把「这是一种文体」误改成「问题」。
- 已实测（隔离真实 DLL + 本地 GPT-2；本地模型从 `D:\VibeCoding\wenshu-ime\dev\temp\deploy-20261220\pkg-1.1.3\user\nova_lm\gpt2.gguf` 复制到 ASCII 临时 profile，未下载）：
  - 12 条诊断集：修前 deployed Lua 10/12 → 修后 repo Lua 11/12。`zhongzhihefasong` 无上文目标「终止和发送」修前不在候选池、默认上屏「种植和发送」；修后候选池出现目标并排第 2（第 1「种植和发送」），加「请」上下文后第 1 并上屏「终止和发送」；`讨论`+`wenti` 由首选「文体」修为首选「问题」；`这是一种`+`wenti` 负对照保持「文体」；`农民正在`/`立即` 分别保持「种植」/「终止」。
  - 截图二 `有类似`+`wenti`：当前部署基线已首选「问题」，本轮未复现为失败（`report-committed`、`report-selected` 修前后均第 1）；截图一修前复现为「种植和发送」+ native「中止合发送」，未复现截图精确首词「种植合法送」，已如实记录。
  - 独立小留出 8 条：修前后均 8/8；既有 127 例 `full`：修前 122/127（96.1%，MRR 0.9803）→ 修后 124/127（97.6%，MRR 0.9882），新增修正 `v2-018 邮件`、`v2-079 意思`，无回退；分段选词 19/19 不变；`tests/test_prediction_filter.py` 原有 32 组 + 新增 5 组全过。
  - 逐键延迟对照（3 串 × 3 次）：修前均值 34.94 ms / 中位 32.67 / P95 66.98；修后 34.46 / 30.59 / 65.28；系统内存占用约 78.7% vs 81.5% 不完全相同，只能说明未观察到明显退化，不能证明性能提升或解决高内存卡顿。
- 重要环境矛盾（记录，不擅自改生产）：本机 `%APPDATA%\Wenshu\nova_lm\gpt2.gguf` **当前不存在**（该目录仅有 `charmap.tsv`、词表、日志、`user_freq.txt`），`C:\Program Files\Wenshu\nova_lm` 也不存在；全盘相关目录只找到仓库内本地副本一份。当前生产配置 `nova_lm/model: nova_lm/gpt2.gguf` 因此无法在当前 profile 重新加载 GPT-2；历史已加载不代表现在可加载。本轮未下载、未复制到生产、未重启输入法。后续若要本机生效，需先恢复模型并部署修复后的 Lua（安装包 1.1.8 已含共享模型布局，但本机未升级到 1.1.8）。
- 证据：仓库 `tests/results/fusion-*`、`holdout127-*`、`selected19-*`、`latency-*`；调研归档 `output\fusion-fix-20270101\`（含 JSON/日志与摘要）。未做 TSF 真实候选窗/上屏验收；未量化通用准确率，小样本差异率不是错误率。
- 已提交并推送：`D:\VibeCoding\wenshu-ime` 提交 `9bae27d7f1ffe52306c00b3aa573248ea6c7c204`（`fix(prediction): restore sentence candidates and gate rerank by context gain`），已推送到 `origin/main`，`git ls-remote origin refs/heads/main` 与本地 HEAD 一致；未推送 tag/Release，未部署。

2027-01-01 新反馈（计划待确认，未修复）：用户截图标注 `zhongzhihefasong` 目标「终止和发送」（截图首选「种植合法送」），以及「有类似」后 `wenti` 目标「问题」（截图首选「文体」）。只读核对当前仓库 HEAD 为 `f709f023abe46fbb22d604ca1f0b8fabb2244e77`、运行 WenshuServer PID 23116、当前状态 `rime_ice:text`。三个上下文/桥接 Lua 与部署摘要一致，prediction_filter 差异仅为共享模型路径回退；不能据此判定排序根因。待分层比较词典、Nova、水杉与融合并验证真实上下文输入；未运行新回放、未改源码或生产输入法、未下载模型、未提交或推送。计划与实验判据见 `docs/候选异常普遍性修复-计划-20270101.md`。

2027-01-01 语音全屏保护与白名单（已构建并部署）：用户已确认规则与计划（任一显示器存在非白名单可见全屏应用时暂停晃动和连击，退出恢复，不覆盖手动开关；名单内应用全屏仍可用；普通最大化不算全屏）。已在独立克隆 D:\VibeCoding\say-it-fullscreen（tag v2.2.12，HEAD 489b7a4e）完成源码实现：新增 fullscreenAllowlist 持久化字段与前端管理入口、Windows 全屏检测（客户区覆盖显示器 + WinEventHook 合并刷新 + 健康检查兜底）、识别循环门控与手势重置、异步触发前实时复核。本轮补齐 VS BuildTools/MSVC/CMake/Windows SDK/Vulkan SDK 后，`cargo check`、`cargo build --release --bin say-it --jobs 2` 通过；`npm run test:rust -- --bin say-it --jobs 2 mouse_gesture` 29 passed / 0 failed / 1 ignored（含新增全屏匹配、几何、Shell 排除、手势重置、白名单持久化 5 项）；前端 tsc 与 2 文件 7 项测试通过。已备份并替换生产 `D:\软件\say-it\SayIt.exe`，新进程 PID 15392 稳定运行，版本 2.2.12，SHA-256 `8C3BC13B1F8F70D64B5D08CA5FE59A88ABBE8BD8D024AC8A251EDCF751D26BDC`，配置未变。仍未验证 Windows 真实 GUI 全屏/最大化/多屏/白名单混合与设置弹窗交互；未提交、未推送。计划、证据与边界见 docs/语音手势全屏保护-计划-20270101.md 与 output/sayit-fullscreen-20270101/证据摘要.md。

2027-01-01 图标反馈复查（未部署）：截图右侧异常图标的资源归属尚未确认，撤回“已定位为 en.ico”的判断；读到本机状态 rime_ice:text、CapsLock=false，不能代表截图时刻。本机安装版本仍为 1.1.7；仅发布 1.1.8 不会自动升级本机。保留用户原要求：英文显示“英”、大写锁定显示“A”。误做的 EN 草稿已从三处已跟踪图标资源恢复，新增生成脚本移除；未改生产图标、未提交或发布 1.1.9。未用预览 preview-en.png 删除被工具阻止，保留为未跟踪草稿；ignored target/release 托盘实验构建不能用于发布。待明确“还是有问题”指预测还是图标，并核实右侧资源后重绘；证据 output/status-icon-20270101/ 与本轮只读检查输出，不作为修复成功证据。

## 2027-01-01 更新：SayIt 语音鼠标手势全屏保护与白名单（已编译、测试、部署）

- 已实测（构建）：`cargo check --bin say-it` 通过；`cargo build --release --bin say-it --jobs 2` 通过（14m28s），产物 `src-tauri\target\release\say-it.exe` 62,453,248 字节，SHA-256 `8C3BC13B1F8F70D64B5D08CA5FE59A88ABBE8BD8D024AC8A251EDCF751D26BDC`。工具链为 VS BuildTools 2022（`D:\BuildTools`，含 CMake）、Windows SDK 10.0.26100、Vulkan SDK（`D:\VulkanSDK`）；sherpa 预编译归档手动下载到 `.local\sherpa-archive`。高并行度下 rustc 曾在 `windows 0.61.3`/`tauri-utils` 以 `0xc0000409` 崩溃，`--jobs 2` 后稳定通过。
- 已实测（Rust 单测）：`npm run test:rust -- --bin say-it --jobs 2 mouse_gesture` → 29 passed、0 failed、1 ignored（原有 `idle_monitor_profile`）。新增 5 项全部通过：`fullscreen::tests::{allowlist_matches_exact_path_or_exe_name_case_insensitively, fullscreen_requires_client_covering_whole_monitor, desktop_shell_windows_are_not_treated_as_fullscreen_apps}`、`scheduling_tests::fullscreen_suppression_resets_pending_shake_and_rapid_clicks`、`persistence::tests::mouse_gesture_fullscreen_allowlist_normalizes_and_persists`。
- 已实测（前端，上一轮）：`npx tsc --noEmit` 通过；`useMouseGestureStore.test.ts` 与 `DictationSections.test.tsx` 共 7 项通过。
- 已实测（部署）：备份 `backup\sayit-fullscreen-20270101-164606\`（旧 `SayIt.exe` SHA-256 `5F27FD01BA8258F71D4B553A8AE71E9FFDCBE92EA6162BDCD4AB8533BC38951F`、`installed-files.txt`、`say-it-state.json`、`deploy-info.txt`）；停止旧 PID 10500 后替换 `D:\软件\say-it\SayIt.exe` 并以 `--autostarted` 重启；新 PID 15392，路径/版本 2.2.12/摘要核对一致，启动 18 秒后存活且 Responding=True；`say-it-state.json` 中 `mouse_gesture` 保持原值（未预置白名单）。部署副本 `output\SayIt-fullscreen-20270101.exe`。
- 源码状态：`D:\VibeCoding\say-it-fullscreen` 仅保留 12 个已改文件与 2 个新增文件；临时排除 `llm-engine` 的 `Cargo.toml` 与 `Cargo.lock` 已还原。未提交、未推送 GitHub。
- 证据：`output\sayit-fullscreen-20270101\`（`证据摘要.md`、`cargo-check5.log`、`rust-test3.log`、`cargo-release.log`）；计划文档 `docs\语音手势全屏保护-计划-20270101.md`。
- 待验证：Windows 真实 GUI 行为（普通窗口/最大化不误判、无边框全屏暂停与退出恢复、多显示器、白名单内全屏可用、白名单与非白名单混合全屏仍暂停、全屏切换中途手势不补触发、设置页白名单弹窗真实交互）；未做桌面 GUI 操作。

项目：文枢 Windows 输入法（调研、预测/性能优化与独立安装包交付）。
版本：Nova 1.0.6.2，Weasel fc26b97，Voxt b07b24a 基线保留；文枢 1.1.8 已发布 GitHub Release v1.1.8（源码 c61d660 + 文档 ca8041f）；文枢本机运行安装仍为 1.1.7 + 2027-01-01 00:34 热部署的四个 Lua。
阶段：1.1.8 独立安装包已发布并完成远端对账（2027-01-01 01:3x）；干净实体机/VM 真实安装、TSF 上屏与卸载验收待做；本机未运行 Setup。
已完成：正式包摘要比对、三项源码分析、文枢排序单测、六组 51 条全拼回放、预测链路修复、整句上下文、KV 复用/批写/桥接快路径、独立安装包，以及本机 `rime_ice` 方案下的真实 TSF 候选与上屏验证。
进行中：无。
待验证：带标注的通用评测、Windows 干净 VM 安装/升级/卸载，以及真人长时体感。当前真实 TSF 验收只代表本机 Notepad 与本次已选 `rime_ice` 状态。
已知限制：历史 96.9% 为自建 127 例实测；本轮关闭学习等条件前后均 122/127 = 96.1%，不能混用或外推；本轮补丁的完整 TSF 验收被用户中止，高内存验收仍未进行，未确认所有二进制源码提交。
远端同步：wenshu-ime `main` 已推送到 ca8041f，tag `v1.1.8` 已推送；本调研工作区非 git，仅本地归档。
下一步：在另一台 Windows 10/11 x64 电脑或干净 VM 上运行 `WenshuIME-Setup-1.1.8.exe`，验证安装向导、TSF 候选上屏、重启自启与卸载保留用户数据；不要擅自在本机操作桌面。

## 2027-01-01 更新：1.1.8 独立安装包发布（跨机兼容修复）

- 关联仓库：`D:\VibeCoding\wenshu-ime`，实现提交 `c61d6609e5a108890a27cf94689b59abf9a57243`，文档提交 `ca8041f`；GitHub Release https://github.com/SeanWang114514/wenshu-ime/releases/tag/v1.1.8 。
- 已实测（复现）：用 1.1.7 stage 构造全新 profile，ASCII 用户目录 GPT-2/神经模型均 ok；中文用户目录（`文枢用户 目录`）下 GGUF 报 `gguf_init_from_file ... 失败`、神经模型报 `Cannot convert character sequence: Illegal byte sequence`，GPT-2 40 秒未就绪。证据脚本 `output\release-1.1.8\probe_fresh.py`。
- 修复（源码 + 实测）：`prediction_filter.lua` 对默认/相对模型路径先查用户目录再回退 `rime_api.get_shared_data_dir()`（绝对路径不回退）；打包把 GPT-2/神经模型放入 `%ProgramFiles%\Wenshu\data` 只读共享区，安装器与 `build-release.ps1` 钉住 `rime.dll`、模型、四个预测 Lua 与工具清单 SHA-256；`update-rime-userfreq.ps1`、`WenshuSettings.ps1`、`repair-wenshu.ps1` 去掉 `D:\VibeCoding` / 固定 `C:\Program Files` 硬编码，改为自定位。
- 已实测（发布验收）：干净构建 `gitCommit=c61d660`、`gitDirtyFiles=0`；`test_prediction_filter.py` PASS；`test_release_payload.ps1` 13/13（隔离安装/升级、共享模型布局、默认 `rime_ice`、工具无机器路径、篡改 GPT-2/Lua 拒绝）；`verify-install.ps1 -SourceRehearsal` PASS 36/36（跳过注册表/进程/编译 schema）；ZIP 225 条目、221 条清单全匹配、无乱码、无小狼毫运行时与用户数据。从**本地解压 ZIP** 与 **GitHub 重新下载的 ZIP** 分别构造 ASCII 与中文用户目录全新 profile：`default/rime_ice/melt_eng` 部署成功、默认 `rime_ice`、`nova_lm_ready=1`（等待 1 s）、`prediction/status=ok`、`you` 首选「有」。
- 产物：`WenshuIME-Setup-1.1.8.exe` 202,234,536 B SHA-256 `81391B55EC13BBB181DD4F7C01B5B030EF44686EC03277219E426295C5394FE5`；`WenshuIME-1.1.8.zip` 210,854,748 B SHA-256 `AE761B8161213EC0EFDF96E5110F76148921BE6416EAFA3FD468C1C9F0508B24`；远端 digest 与本地一致，重新下载 ZIP 哈希一致。
- 证据：`output\release-1.1.8\`（`build-final.log`、`install-logic.json/.log`、`stage-verify.log`、`zip-check.json`、`probe-zip-*.json`、`probe-download-*.json`、`github-release-v1.1.8.json`、`SHA256SUMS.txt`）；仓库 `docs/RELEASE-1.1.8.md`。
- 边界/待验证：未在全新实体电脑或干净 Windows VM 实际运行 Setup、TSF 上屏、重启自启与卸载；安装包未做代码签名（SmartScreen 可能提示）；1.1.8 包含 1.1.7 外观与组合内上下文修复，但本机运行安装未升级到 1.1.8。

## 2026-12-27 更新：短词重选保护 · 上下文回放

- 基线漂移记录：交接所述文枢 `e67911f` 已过时；`D:\VibeCoding\wenshu-ime` 当前 HEAD 为 `09819763c7f227da7f99ec7f69870851570aeb47`（`e67911f` 为祖先，12-19 至 12-26 含短词补回、水杉神经预测融合等提交）。已部署 `build/rime_ice.schema.yaml` SHA-256 `2ee0c897dd2677edae3a87d04c0017958088d7ec8b157381d3045de58fa252d0`，过滤链为 `nova_bridge → nova_context → prediction_capture → nova_lm_filter → nova_badge → wenshu_pin → nova_weight → prediction_filter → nova_probe → menu_filter → grid_guard → u_fallback`；`nova_weight/guard_only: true`、`prediction.enabled: true (hybrid, strength 0.65)`。旧交接过滤链描述与实际部署不符，以本次实测快照为准。
- 脚本与隔离：新增 `dev/context_replay.py`、`dev/run_ctx_cases.py`，仅操作 ASCII 临时副本与临时用户目录，每例独立进程并清理提交产生的学习文件；校验 `rime.dll`、GPT-2 权重/码表、`wenshu_neural.dll`、`sentence-model.safetensors` 摘要。未改动文枢工程、注册表、方案、部署目录或用户词库。
- 已实测（2026-12-27，最终批次 3 模式 × 23 例，证据：`dev/ctx_spec_final.json`、`dev/temp/ctx-final-asis.json`、`dev/temp/ctx-final-nopred.json`、`dev/temp/ctx-final-legacy.json`；三批 `env_hashes` 一致，全部 `top_text_matches_commit=true`）：
  1. 现部署（asis）未执行旧 `nova_weight` 短词补回分支（`guard_only: true` 在 `nova_weight.lua:391-394` 早返回）。当前候选恢复/重排由 `prediction_capture → prediction_filter` 的 `restore_baseline`（`:183-208`）与水杉 hybrid 重排（`:235-327`）完成。
  2. 旧保护在 legacy（关闭 prediction 且 `guard_only=false`）无上下文时可复现“生效”：`jieshi/shishi/yiyi/yiyang/ji/hui/ge` 均 `rewritten=1`，原首选补回首位并上屏；`none_yiyang` 首位“一样”，`none_ji` 首位“级”。`none_de` 未改写（`rewritten=0`）。
  3. 双字目标词上下文 7 例（`听我解释/解释清楚/事实如此/意义重大/毫无意义/一样的/一样的东西` 后输入对应词）三模式均未改写（legacy `rewritten=0`、asis 无 `nova_text`），无法区分保护是否生效。
  4. 可区分“保护失效”的样例：单音节带目标字上文（`班级/高级/升级 + ji`、`开会/不会 + hui`、`这个 + ge`）在 legacy 均 `rewritten=1` 且原词未回首位；最明确为 `ctx_yiyang_qianxi`（上下文“易烊千玺”后输入 `yiyang`），legacy 前 8 候选无“一样”，首位/上屏“易烊”；asis 由 `restore_baseline` 恢复“一样”到第 2 位，但神经重排后仍以“易烊”上屏。源码推断：旧保护条件要求 `clause_history(ctx)==""`（`nova_weight.lua:547-558`），有上文即不成立。
  5. 现部署无上下文 7 个改写样例中 6 个最终首选回到基准，`none_ji` 却由 `msime` 重排为“机”而非基准“级”；`none_de` 未改写但首选从基准“地”变“得”。故现链也没有统一“基准首位必保”保证。
  6. 保护失效不等于准确率下降：`易烊千玺 → yiyang → 易烊` 在上下文中合理，被旧保护视为基准的“一样”反而不贴合。差异率不是错误率。
- 报告：`docs/短词重选保护-上下文回放-20261227.md`（含三模式定义、判定标准、23 例完整候选顺序与逐例上屏、证据索引）。
- 早期同进程探索文件（`dev/temp/ctx-probe-*`、`ctx-explore-*`、`ctx-ctxscan-*` 等）存在学习状态串味，已废弃，不作为证据。
- 限制/待验证：引擎 API 级回放非 Windows TSF GUI 端到端；上下文为同会话真实提交，未模拟光标移动、失焦、粘贴；23 例为机制样例，不是带标注通用准确率评测；未另行隔离比较 `learn: false`。
- 下一步：进行带标注、同题同上下文的准确率评测，并在 Windows 宿主验证真实光标前文与上屏行为。

## 2026-12-27 更新：水杉神经预测 + Nova 融合留出集回放

- 关联仓库：`D:\VibeCoding\wenshu-ime`（已推送 GitHub `main`，worktree 干净前状态见提交记录）。
- 改动：`prediction_filter.lua` 按汉字数归一化并跳过非汉字候选、候选文本去重、无上文降低模型占比（0.35）、有上下文时对分数差距 ≤2.5 的 Nova 改写候选加 3.0 名次奖励；`bench_prediction_holdout.py` 用仓库当前 Lua 覆盖临时 profile；新增 `v2_dev`（36 例）与 `v2_test`（83 例）自建留出集。
- 实测结果（引擎 API 级回放）：`v2_test` `full` Top-1 77/83 = 92.8%，MRR 0.964，Hit@N 100%，0 错误；`baseline-off` 67.5%，仅水杉 `hybrid` 68.7%。`v2_dev` `full` 36/36 = 100%。修回 22 例、回归 1 例（`v2-005 婵娟`，Nova 长句改写插入非目标候选）。
- 证据：`D:\VibeCoding\wenshu-ime\docs\PREDICTION-FUSION-OPTIMIZATION-20261227.md`，本地结果 `tests/results/prediction_v2_test.json` / `.md`。
- 边界：83 例自建留出集实测，不是“任意测试集 90%”保证；未做 Windows TSF 端到端视觉验收；未改注册表/方案/用户词库，未重新部署用户目录。
- 安装器独立化与 GitHub 发布：`wenshu-ime` 提交 `2f967ca`、`9910636`，Release `v1.1.4` 资产 `WenshuIME-Setup-1.1.4.exe` / `WenshuIME-1.1.4.zip` 已上传并核对哈希。

## 2026-12-27 更新：Nova 整句上下文与卡顿优化

- 关联仓库：`D:\VibeCoding\wenshu-ime`；提交 `83b2cc4af054573d3eec31a7336cf91380db8dc5`（`perf(nova): whole-sentence GPT-2 context and lower-latency beam`）已推送 GitHub `main`，远端与本地 HEAD 一致；仓库 `PROJECT_STATUS.md` 已在同一提交更新。
- 根因修复：旧部署 `nova_lm/debug: false` 会让 C++ 忽略 Lua 写入的 `nova_lm_history`。已设 `nova_lm/debug: true`（核验 `%APPDATA%\Wenshu\nova_lm\debug.on` 不存在，不产生 `debug.log`），并把 `nova_context.lua` 改为按句末标点/空白分句，输出「当前片段 + 至少上一整句」；逗号、顿号、冒号、引号、小数不截断；`nova_lm/context: 96` 超长时保留尾部。
- 实测（部署后、真实 `rime.dll`）：`nova_context/text='今天天气很好，我们去公园.我们'`，`nova_lm_history` 已被 C++ 消费清空；119 例自建留出集（`v2_dev` 36 + `v2_test` 83）Top-1 113/119 = 95.0%，MRR 0.9748，Hit@N 100%；`v2_dev` 36/36，`v2_test` 77/83 = 92.8%。beam 40/20/12 逐例 Top-1 与名次一致。
- 卡顿实测：`dazi` 178.4→169.0 ms；`jintiantianqihenhao` 988.7→762.9 ms（-22.8%）；`womenyiqiqugongyuanwanba` 1134.8→777.6 ms（-31.5%）；最大单键分别 114.1→80.1 ms、111.4→67.0 ms。参数取 `nova_lm/beam: 12`（原 40）。
- 部署状态：已同步 `%APPDATA%\Wenshu\lua\nova_context.lua`（SHA-256 `5359DEB8…90D9D1`）、`lua/prediction_filter.lua`（`D3090C8C…514699C4`）、`rime_ice.custom.yaml`（`75D3D823…B882EC`）并更新 `build/rime_ice.schema.yaml`（`patch-build-schema.ps1` 二次 `VERIFY OK`）；重启 `WenshuServer` PID 11752（2026-12-27 12:11:36）。备份目录 `%APPDATA%\Wenshu\backup\nova-sentence-20261227-121128`；未改注册表、方案、用户词库或 `Program Files` 二进制。
- 证据：本工作区 `output\nova-sentence-20261227\`（`deployed_final.json/.md`、`newctx_beam40/20/12`、`perf-summary.txt`、全部回归日志、`deployed-rime_ice.schema.yaml`、`deployed-rime_ice.custom.yaml`）；仓库文档 `D:\VibeCoding\wenshu-ime\docs\NOVA-SENTENCE-CONTEXT-AND-LATENCY-20261227.md`。
- 边界/待验证：95.0% 是自建 119 例留出集实测，不是“任意测试集 90%”保证；本轮为引擎 API 级回放，未做 Windows TSF 真宿主视觉验收；未重打 1.1.4 安装包。

## 2026-12-27 更新：Nova 预测候选异常普遍性根因修复

- 关联仓库：`D:\VibeCoding\wenshu-ime`（基线 `83b2cc4`，本轮修复提交 `549e113ea6b369d46c035f97ca7752c9b5fc0406`；已同步 GitHub `main`，本地与 `origin/main` 一致）。
- 根因（源码推断 + 修复前现场实测）：`prediction_filter.lua` 把 `sentence` 放入 `SKIP_TYPES`，且在确认可重排候选和模型成功前调用直接改入参的 `restore_baseline()`；`xianggefangan` 调用返回 `no_candidates` 时，Nova 整句改写 `想个方案` 被压回基准 `像个方案`，并发布 `source=rime`。`nova_badge.lua` 又按“首候选 != nova_text”误标，把恢复出的基准首候选打成 `nova`。`nova_bridge.words_from()` 未校验候选注释真实读音，使 `xiang ge` 查询的模糊派生词 `献歌/弦歌［xian ge］` 进入 `by_len` 与 GPT-2 树。`fuzzy_filter.lua` 用完整输入而非候选 `start.._end` 对齐，且贪婪匹配不回溯，使局部候选可绕过逐对模糊开关。
- 改动：四处 Lua 底层修复（sentence 参与重排、基准候选延迟无副作用并入、失败/无候选保留原序并按实际首候选发布来源、badge 来源精确守卫、候选读音注释精确匹配与归一化、回溯对齐与自身范围截取）；新增/扩展 `test_prediction_filter.py`、`test_nova_badge_prob.py`、`test_fuzzy_filter.py`、`test_nova_bridge_words.py` 与 `tests/data/prediction_holdout_sentence_regression.json`。
- 已实测（2026-12-27，部署后真实 `rime.dll` 引擎 API 回放）：127 例自建留出集 Top-1 **122/127 = 96.1%**，MRR **0.9803**，Hit@N 100%，平均 221.6 ms；`v2_dev` 36/36 = 100%，`v2_test` 78/83 = 94.0%（较修复前 77/83 多修回 `v2-002 提鸟→啼鸟`），`sentence_regression` 8/8 = 100%。无上文 `xianggefangan` 首候选 `像个方案`（`status=ok, source=rime`），提交 `我` 后 `xianggefangan` 首候选 `想个方案`（`status=ok, source=nova`）；最终 145 条候选池无 `献歌/弦歌/献歌方案`（修复前 212 条中含 `献歌/弦歌`）。`test_prediction_filter.py`、`test_nova_badge_prob.py`、`test_fuzzy_filter.py`、`test_nova_bridge_words.py`、`test_nova_bridge_page.py`、`test_iang_typo.py`、`test_nova_weight.py`、`test_nova_context.py`、`test_nova_paging.py`、`test_predict_filter.py`、`test_engine_sentence_context.py`、`test_neural_e2e.py`、`bench_prediction_holdout.py --self-test` 全部 PASS。
- 部署：备份 `%APPDATA%\Wenshu\backup\nova-prediction-fix-20261227-142420`；仅同步 `fuzzy_filter.lua`（`790F684D…C04C26`）、`nova_bridge.lua`（`62F0650A…71D06C`）、`nova_badge.lua`（`85FFD126…E634A`）、`prediction_filter.lua`（`10C30214…80D34EE`）到 `%APPDATA%\Wenshu\lua`，逐文件 SHA-256 与仓库一致；`WenshuServer.exe` 重启为 PID 29184（2026-12-27 14:24:48），`nova_lm_ready=1`；`gpt2.gguf`/`charmap.tsv` 摘要与基线一致，未重复下载；未改注册表、方案、用户词库或 `Program Files` 二进制。
- 证据：`D:\VibeCoding\微信输入法逆向\output\nova-prediction-fix-20261227\`（`before/`、`after/`、`results/prediction_fix_full.json/.md`、`tests-all.log`、`neural-e2e.txt`、`deployed-hashes.txt`、`model-hashes.txt`、`final-block-inspection.txt`）；仓库报告 `D:\VibeCoding\wenshu-ime\docs\NOVA-PREDICTION-ROOTCAUSE-FIX-20261227.md`。
- 边界/待验证：96.1% 为自建 127 例留出集实测，不是“任意测试集 90%”保证；本轮为真实 `rime.dll` API 级回放与 `%APPDATA%` 热部署，未做 Windows TSF 真宿主视觉验收；未重打 1.1.4 安装包。

## 2026-12-27 更新：1.1.5 完全独立的有引导安装包

- 关联仓库：`D:\VibeCoding\wenshu-ime`；打包与独立化提交 `e59e26f232db4ecceb2fce1913c3b20493455f2d` 已推送 `origin/main`。
- 改动：`packaging/RimeVMenu.iss` 恢复完整欢迎/功能/就绪/完成向导页、设置品牌图标，首屏明确文枢独立安装向导与运行时/TSF/词库/GPT-2/神经模型全部自包含；`tools/add-word.ps1`、`tools/dict-manager.ps1` 移除小狼毫注册表、目录与进程回退；`.gitignore` 排除 `tests/results/`。
- 已实测（2026-12-27）：干净构建 `e59e26f` 上 `gitDirtyFiles=0`、`missing=[]`、`unwiredFilters=[]`；Inno Setup 6 编译成功，Setup 版本资源 `1.1.5.0`；stage `Assert-WenshuPackage` PASS；源码回放 `verify-install.ps1 -ProgramDir stage\WenshuIME-1.1.5 -SourceRehearsal -SkipRegistry -SkipProcess` 输出 `ACCEPT_RESULT: PASS 30/30`（exit 0）；ZIP 256 条目，21 项关键二进制/Lua/模型/脚本 SHA-256 一致；ZIP 无 `weaselx64.dll`/`WeaselServer.exe`/`WeaselSetup.exe`/`WeaselDeployer.exe`，stage 脚本无外部小狼毫运行时或注册表回退引用。
- 产物：`WenshuIME-1.1.5.zip` 210,216,794 B，SHA-256 `234EBC6124CB3AE8E0A8516B848F8B29C2D9E5AD1260E715F2692D2A264004A2`；`WenshuIME-Setup-1.1.5.exe` 202,345,144 B，SHA-256 `AFA1F88BD68C3C6F8B64FB95449B5045CCF6995B282707A642B53996CE3892B6`。
- 模型：`gpt2.gguf` 116,198,144 B，SHA-256 `B72E0C8728E05454677373C700ABA7860C8595C589D73B39683E3DE2671708E3`；`charmap.tsv` SHA-256 `DD2ACAC0BBF15361653BE94D6FE74736F38ED365702B1D7B799167B3366E77A6`，复用本机既有资产，未联网重复下载。
- 证据：`D:\VibeCoding\微信输入法逆向\output\nova-package-1.1.5-20261227\`；仓库 `docs\RELEASE-1.1.5.md`。
- GitHub 发布：Release `v1.1.5`（https://github.com/SeanWang114514/wenshu-ime/releases/tag/v1.1.5），tag 指向 `becba8d0705a8a41d2f703d8828aedf2bbc70a6b`；`WenshuIME-Setup-1.1.5.exe` 与 `WenshuIME-1.1.5.zip` 均已上传，远端 digest/大小与本地一致，下载端点 HTTP 200。发布查询已归档 `output\nova-package-1.1.5-20261227\github-release-v1.1.5.json`。
- 边界/待验证：本轮未运行 Setup 覆盖本机 `C:\Program Files\Wenshu` 或修改注册表，本机保持 `%APPDATA%\Wenshu` 热修复；未做真实干净 Windows VM 安装/卸载与 TSF GUI 验收。

## 2026-12-27 更新：Nova GPT-2 长上下文卡顿优化（KV 复用/批写/桥接快路径）

- 关联仓库：`D:\VibeCoding\wenshu-ime`（本轮改动：`rime-sandbox/lua/nova_bridge.lua`、`rime-sandbox/rime_ice.custom.yaml`、`tests/bench_key_latency.py`、`docs/NOVA-LATENCY-KV-REUSE-20261227.md`）；`D:\VibeCoding\nova-rime-build` 已推送 `origin/main` 最终提交 `8507d56`（`1d5387d`、`d3124e8`、`a560a70`、`8507d56`）。
- 根因：C++ `nova_lm.cc` 的 `prepare()` 每次 `truncate(0)` 重算整段上下文 KV；`learn_from_commit()` 每次上屏同步重写 `user_freq.txt`；`Apply()` 对 Lua 每键写入的 `nova_lm_history` 无条件清空内部 `history_` 重算，抵消增量复用，造成提交后首键 130–170ms 尖峰；Lua `nova_bridge.lua` 每键完整解码，多切分按音节+词层跨音节比较会让错误多切分盖过 `SYL_PEN`。
- 修复：C++ KV 按最长公共 token 前缀 `truncate(common)` 后仅追加尾部（最终复用窗口 `context+64`，配置仍 96）；用户词频每 4 次提交或 5 秒批写并在析构 flush；`Apply()` 遇同后缀强制历史不重建 KV；Lua 新增 `frozen_blocks()` 只解码未冻结尾部、多切分先筛最少音节、冻结日志 `nfix` 修正、整词 promote 增加 `first_partial` 守卫；`nova_lm/threads: 2 → 4`。
- 已实测（真实 `rime.dll`，ASCII 临时 profile，12 轮多序列）：约 72% 内存下旧 DLL down 均值 39.12ms / P95 72.29ms / 最大 97.58ms，commit 均值 119.42ms / 最大 179.64ms；最终 DLL（`threads=4`，`at_go=71.79%`）down 均值 32.76ms / P95 60.63ms / 最大 70.92ms，commit 均值 25.69ms / P95 90.79ms / 最大 98.2ms。正常内存最终 DLL：down 均值 32.86ms / P95 61.44ms，commit 均值 24.56ms / 最大 90.08ms。
- 已实测（127 例自建留出集 `v2_dev`36 + `v2_test`83 + `sentence_regression`8）：Top-1 123/127 = **96.9%**，MRR **0.984251968503937**，Hit@N 100%，平均 174.7ms，来源 `msime=12, nova=17, rime=98`；与旧 DLL 逐例 `rank`/`prediction_source`/完整候选顺序差异 0。9 项单测 PASS。
- 部署（已实测，2026-12-27 18:42:49）：`C:\Program Files\Wenshu\rime.dll` 已替换并校验 SHA-256 `980605D9E5676BA7E3DC199D0B50E6AABC8093E0F061026804224F0BDEA9828B`（旧 `3DD45EBC…63185` 备份于 `D:\VibeCoding\wenshu-package\deploy-1.1.6\backup-rime-20261227-184249\`）；`%APPDATA%\Wenshu\lua\nova_bridge.lua` 与仓库均 `B8C281C0…7BA2B4`；custom/schema 均 `threads: 4`；重启 `WenshuServer` PID 24988；`debug.on` 不存在；模型摘要与基线一致。部署后 `test_engine_sentence_context.py` PASS，`bench_key_latency.py --cycles 2` `nova_lm_ready=true`（down 均值 31.68ms / P95 61.64ms、commit 均值 8.91ms），9 项单测 PASS。
- 证据：`D:\VibeCoding\微信输入法逆向\output\nova-latency-20261227\`（`results/` 结果 JSON/MD、`deploy/` 部署日志与核验、`parity_127.json`、`ci_final64/` 构建日志与 DLL）；仓库报告 `docs/NOVA-LATENCY-KV-REUSE-20261227.md`。
- 限制：96.9% 是自建 127 例留出集实测，不是任意测试集 90% 保证；延迟为引擎 API 回放 + 合成内存压力，非 TSF GUI 人工体感/真人长时输入；`learn_from_commit` 批写在异常退出时最多丢窗口内 3 次提交累计；KV 窗口 `context+64` 为有意的性能权衡；未改用户词库、注册表、方案。

## 2026-12-27 更新：1.1.6 状态图标修复 + Nova 卡顿优化 + 独立引导安装包发布

- 关联仓库：`D:\VibeCoding\wenshu-ime`；提交 `144286f`（中英切换显示「英」、Caps Lock 显示「A」，新增 `caps.ico` 并更新托盘/TSF/安装器图标）、`51c4ca5`（Nova KV 复用/批写/桥接快路径、threads=4、bench 脚本与报告）、`f8e9797`（1.1.6 发布说明）；`main` 已推送，tag `v1.1.6` 指向 `f8e9797a3bf062d507140beac825bae149c2be71`。
- 干净构建：`packaging\build-release.ps1 -Version 1.1.6 -KeepStage` 在 `51c4ca5` 上完成；`build-info.json` version=1.1.6、`gitDirtyFiles=0`、`missing=[]`、`unwiredFilters=[]`；Inno Setup 6.7.4 编译成功，Setup 版本资源 1.1.6.0。
- 验收：stage `Assert-WenshuPackage` PASS；`verify-install.ps1 -ProgramDir stage\WenshuIME-1.1.6 -SourceRehearsal -SkipRegistry -SkipProcess` 输出 `ACCEPT_RESULT: PASS 32/32`；ZIP 258 条目，26 项关键文件 SHA-256 与 stage 一致；ZIP 无 `weaselx64.dll`/`WeaselServer.exe`/`WeaselSetup.exe`/`WeaselDeployer.exe`；stage 脚本无外部小狼毫运行时/注册表回退引用。
- 关键载荷：`bin\rime.dll` SHA-256 `980605D9E5676BA7E3DC199D0B50E6AABC8093E0F061026804224F0BDEA9828B`；`user\lua\nova_bridge.lua` `B8C281C0…7BA2B4`；`user\rime_ice.custom.yaml` `nova_lm/threads: 4`；`gpt2.gguf` `B72E0C87…1708E3`、`charmap.tsv` `DD2ACAC0…6E77A6` 与基线一致，未重复下载。
- 产物：`WenshuIME-1.1.6.zip` 210,971,727 B，SHA-256 `9746C9C36B424969F06D432E6C713BA5A1195A7DC566749F42C0B600CDE4E0B0`；`WenshuIME-Setup-1.1.6.exe` 202,401,496 B，SHA-256 `4070C9BA205C76F5951FECC796C3BDFBA74F5844167A830E43BDC07BFCEF5919`。
- GitHub 发布：Release `v1.1.6`（https://github.com/SeanWang114514/wenshu-ime/releases/tag/v1.1.6），tag 指向 `f8e9797a3bf062d507140beac825bae149c2be71`；远端两个资产 digest/大小与本地一致，下载端点 HTTP 200。
- 证据：仓库 `docs\RELEASE-1.1.6.md`、`docs\NOVA-LATENCY-KV-REUSE-20261227.md`；本工作区 `output\nova-package-1.1.6-20261227\`（构建日志、build-info、ZIP/独立性/回放/产物哈希、`github-release-v1.1.6.json`、`release-http-check.txt`）与 `output\nova-latency-20261227\`。
- 边界/待验证：未运行 Setup 覆盖安装/卸载或改注册表/用户词库；未做真实干净 Windows VM 与 TSF GUI 视觉验收；96.9% 为自建 127 例留出集，不是任意测试集 90% 保证。

## 2026-12-31 更新：真实 TSF 输入无中文候选的现场复测

- 现场状态根因：复测前 `%APPDATA%\Wenshu\user.yaml` 的 `previously_selected_schema` 为 `melt_eng`；Notepad 中打开 Rime 方案选单，当前高亮为 `Easy English Nano`，第三项为 `雾凇拼音`。因此当时处于英文方案，而非中文拼音方案；这能解释英文建议/拼音候选缺失，不是 Nova/GPT-2 模型未加载。
- 已实测修复：在该 Notepad 选中 `雾凇拼音` 后，Rime 将 `%APPDATA%\Wenshu\user.yaml` 自动保存为 `previously_selected_schema: rime_ice`，`schema_access_time.rime_ice` 更新；`wenshu-input-state.txt` 更新为 `rime_ice:text`。随后逐键输入 `nihao`，真实 TSF 候选首位为「你好」（带 nova 来源标记），按空格后 Notepad 文档实际出现「你好」。
- 结论：本机本次故障是启动/当前方案落在 `melt_eng` 英文方案导致；切回雾凇拼音后，TSF 按键、候选展示及提交链均实测正常。当前选中方案已持久化到 Rime 用户配置，未改 schema 文件、注册表、用户词库或二进制。
- 证据：`output\ime-tsf-recovery-20261231.md`；`%APPDATA%\Wenshu\user.yaml`（21:48:44，`previously_selected_schema: rime_ice`）；`%APPDATA%\Wenshu\wenshu-input-state.txt`（`rime_ice:text`）；Notepad 真实 TSF 画面显示 `nihao → 你好 → 空格上屏`。
- 限制：已验证本机当前 Rime 方案和 Notepad；尚未验证完整重启后所有宿主是否都自动启用中文 TSF，亦未做干净 VM、其他宿主或长时输入测试。

## 2027-01-01 更新：组合内已选前缀丢失与 Nova 分段缓存修复（未部署）

- 已实测：截图原样「有 + dian → 电」未在同一完整宿主上下文复现；已上屏「有」再输入 `dian`，旧版也以「点」居首。另一路径 `youdian → 光标移至 you 后 → 先选「有」` 可稳定复现「堤岸」首位、引擎提交「有堤岸」。不能将这条复现直接等同于截图当时的唯一根因。
- 根因（源码 + 实测）：`nova_context` 漏掉组合内已选前缀；`nova_bridge` 缓存只认原始键串，选完前缀仍复用旧整串树；C++ 句子 carry 可跨活动分段沿用；`prediction_filter` 又因范围不再是 `0..#raw` 跳过尾部候选。
- 源码修复：仓库新增 `composition_context.lua` 读取活动范围与连续已选前缀；`nova_context.lua` 合并「已上屏历史 + 已选前缀」；`nova_bridge.lua` 按活动拼音建树、转换全局偏移、范围入缓存签名并在分段切换时通过既有 `nova_redecode` 协议使原生旧句子 carry 失效；`prediction_filter.lua` 按当前分段收集/恢复/重排候选。不含特定「有/点」规则，未训练或重复下载模型，未修改 DLL。
- 已实测（真实 DLL、ASCII 临时 profile、关闭学习/用户频次/用户词典）：19 项分段机制检查由 9/19 变为 19/19；`[有]+dian → 有点`、`[停]+dian → 停电`、`电池+[还有]+dian → 还有电`；8 组已上屏/组合内对照及 2 组混合前文均通过，新会话不继承前缀。数字是机制检查通过数，不是通用准确率。
- 回归：既有 127 例同条件前后均为 122/127 = 96.1%，逐例目标名次、首选命中、来源与有序前 12 候选差异 0；9 个 Lua 单测脚本与 benchmark self-test 通过，真实整句上下文/翻页通过。与历史 123/127 不同，本轮关闭学习、用户频次与用户词典等条件，未拆分因素归因，不混用历史指标。本轮时延负载未受控，不作性能提升结论。
- 证据：仓库报告 `D:\VibeCoding\wenshu-ime\docs\NOVA-COMPOSITION-CONTEXT-FIX-20270101.md`；本工作区 `output\gpt2-context-20261231\selection-before-v2.json`、`selection-final-v2.json`、`full-regression-before.json`、`full-regression.json`、`full-regression-parity.json`、`unit-tests.log`、`production-hashes-final.json`。回放从 12-31 跨至 01-01，目录保留启动日期。
- 边界：本轮未部署、未重启生产输入法、未动注册表/方案/真实用户词库，未提交/推送；正在使用的生产 Lua 仍是旧版。未验证本次修复的 TSF 真宿主行为，未接入编辑器旧文/粘贴/失焦前文；SayIt 全屏鼠标手势任务仍暂停。

## 2027-01-01 后续更新：组合内上下文补丁已部署；用户中止桌面验收

- 用户确认「继续」后，使用 `dev/deploy_composition_context.ps1` 于 00:34 同步四个运行时 Lua：`composition_context.lua`、`nova_context.lua`、`nova_bridge.lua`、`prediction_filter.lua`。部署前源码摘要与最终通过的 `selection-final-v2.json` 一致，部署后四文件 SHA-256 全部一致；方案 custom、编译 schema、GPT-2、码表与 `rime.dll` 共 5 项摘要前后不变。
- 备份：`C:\Users\SeanWang\AppData\Roaming\Wenshu\backup\composition-context-20270101-003410\`；`manifest.json` 记录旧版三文件摘要及新增模块原本不存在。重启后的唯一 `WenshuServer.exe` PID 26704、启动时间 00:34:11，路径 `C:\Program Files\Wenshu\WenshuServer.exe`；旧 PID 6220 已退出。
- 已实测：以部署目录为源、**不叠加仓库 Lua** 的隔离副本再次运行分段测试，19/19 检查通过，包括「有点」「停电」「等级」及「电池还有电」。证据：`output\gpt2-context-deploy-20270101\deployment.json`、`deployed-engine.json`、`deployed-engine.log`。
- 实机观察与中止：独立 Notepad 中逐键 `y/o/u` 能显示中文候选，`you` 首选「有」；后续输入中出现人工干预，工具先提示 user input detected，随后明确报告用户按物理 Escape 停止 Computer Use。已立即停止所有桌面输入，**未完成「有点/停电」完整真实上屏验收，不将 API 通过视为 TSF 通过**。
- 本轮未改注册表、方案或直接编辑真实用户词库，未重新下载模型，未提交/推送。GUI 试输入可能产生正常的会话状态变化；没有清理用户文件、标签页或私有内容。

## 2027-01-01 后续：Nova 高分候选并入文枢（native Top-N 导出 + Lua 合并，隔离验证完成，未部署）

- 背景：用户新截图「部署」+ `ben ji shu ru fa` 首选「本季输入法」，目标「本机输入法」；反馈 Nova 常不响应、体验与原生 Nova 有区别，要求把 Nova 前面的高分候选加进文枢。用户确认计划后实施；本轮只在隔离环境编译与引擎 API 测试，未部署、未重启、未操作 GUI、未提交/推送。
- 实现（实测）：native 补丁生成器 `D:\VibeCoding\wenshu-ime\dev\scripts\patch-nova-topn.py` 对独立副本生成补丁（参考仓库 `D:\VibeCoding\nova-rime-build` 只读），新配置 `nova_lm/top_candidates` 默认 0、范围 0..5；rewrite 成功时从既有 `scored` 池导出 `score\ttext` Top-N 与 input/context/history/start/end、`nova_topn_status`，不重跑模型。文枢 `rime-sandbox/lua/nova_candidates.lua` 校验 input/context/range/全拼读音后，保留第 1 候选，按 native 顺序把最多 3 条不同候选插入第 2 位起（类型 `nova_topn`、comment `Nova`），`prediction_filter.lua` 仅在 hybrid/strength>0 调用并写 `prediction/nova_added`。
- 构建（实测）：独立目录 `D:\wenshu-native-topn` setup 通过（Boost Regex、ggml、librime a251145、lua、octagram、rime-deps）；本机修 Boost 1.84 的 MSVC 14.4 vcvars 分支并把 librime 改 `-j 2` 避开 C1060；新 `rime.dll` 5,402,624 B SHA-256 `F44126234685034CEEE34CD6B4C6E13B3F3C79D5290540AF5D6C6EB24694462E`，日志含 `rime_plugins_modules: lua;nova_lm;octagram`。
- 固定 8 例（实测，`tests/results/topn-after.json`）：新 DLL + 仓库 Lua + 本地 GPT-2 + topn 5 → 4/8、0 错误，首选与 topn 0 逐例相同，新增 Nova 候选 3/3/3/3/3/3/3/2。**有模型且「部署」进入上下文时，旧部署链与新链首选都已是「本机输入法」，截图精确错误未复现**；无上下文时首选仍「本季输入法」，native 池首位为「本期输入法」而非「本机输入法」，top-N 无法把无上下文的「本机输入法」变首位。修前基线 `topn-before.json` 同为 4/8。
- 状态（实测）：`tests/results/topn-state/` ready=`ok`、missing=`missing_model`（普通候选仍可输入）、disabled=`disabled`，全部 PASS。
- 127 例（实测，同条件、仓库 Lua、本地 GPT-2 绝对路径、top12）：topn 0 → ok 127/127、Top-1 125/127=98.4%、MRR 0.992126、均 182.0ms；topn 5 → ok 126/127、Top-1 125/126（按 127 为 125/127）、MRR 0.992063、均 188.9ms。126 个完成例的首选文本/名次/来源/错误与 topn 0 全同；唯一差异 `v2-012`：插入候选把首页第 8 位上下文词「遥知」挤到第 2 页，评测脚本首页提交失败。127 例中 101 例出现 Nova 候选；102 例有原先前 12 基础候选被挤出前 12。该 98.4% 与历史 96.1%/96.9% 条件不同，不可混用。
- 诊断 12 + 融合留出 8（实测）：topn 0/5 均 Top-1 19/20=95%；MRR 0.975→0.9667，仅 `report-whole`「终止和发送」第 2→3（新增 `中止合法送`、`中智合发送`），首选不变。
- 回归（实测）：`test_engine_selected_context.py` 19/19（未开 top-N，仅验证新 DLL 分段无回归）；`test_nova_candidates.py`、`test_prediction_filter.py`、`test_predict_filter.py`（21）、`test_nova_weight.py`、`test_nova_context.py`、`test_nova_bridge_words.py`、`test_nova_bridge_page.py`、`test_nova_paging.py`、`test_num_live_digit.py`、`test_num_live_commit.py` 全部 PASS。
- 延迟（实测，repeat 4，188 键，环境内存 63–65.6%）：topn 0 均 34.00/34.74ms、P95 63.46/66.04；topn 5 均 35.21/35.82、P95 68.62/69.98（字符读音缓存后）；接入开销约 +1.1~1.2ms 均值、P95 +4~5ms。未做 72% 内存压力复测，不构成卡顿修复结论。
- 重要发现（源码推断）：原生 `nova-macos-study\nova-schema\lua\nova_sentences.lua:1604-1617` 补的额外整句来自词频 beam 的词典词路径（`EXTRA=5`），不是 GPT-2 `scored` 池；本轮新增的「跪来/闺来/中止合法送/本机输入发」等单字替换候选来自 GPT-2 原始评分池，不是校准高概率，也未设概率阈值。插入最多 3 条会把部分基础候选挤出首页（收起页 9 项）。
- 证据：仓库报告 `D:\VibeCoding\wenshu-ime\docs\NOVA-TOPN-CANDIDATES-20270101.md`；本工作区 `output\nova-topn-20270101\`（22 个文件，1,799,618 B）；仓库 `tests/results/topn-*`、`tests/results/latency-topn*`。
- 边界：生产仍为旧 DLL `980605D9…` 与旧 Lua；新 DLL `top_candidates` 默认 0，上线需显式设 5 并补齐用户/共享目录缺失的 `gpt2.gguf`。Nova 不响应/缺模型/同步推理卡顿未在本轮解决；无 TSF 真宿主验收。

## 2027-01-01 18:20 新反馈：jianteiban → 剪忒半（仅只读核查，待确认实施）

- 截图观察：前文「我想把手机的验证码和」、输入 `jianteiban`、首候选「剪忒半」，带 Nova/nova 标记。若目标为「剪贴板」（暂定，未获用户明确确认），正确拼音应为 `jiantieban`，存在 `tie -> tei` 换位；需分别验证误拼纠错和生僻候选保护，不能归结为单纯 GPT-2 权重问题。
- 只读实测：生产 DLL 仍为 `980605D9E5676BA7E3DC199D0B50E6AABC8093E0F061026804224F0BDEA9828B`；生产 prediction_filter 为 `2C40BBA322125C4167F40730EB29544362066E1FB6CBD071BFD35F5BA71BD1AE`，与仓库不同。因此不能把本次截图归因于上轮未部署的 Top-N 通道。来源标记本身不能证明模型已就绪或前文已进入模型。
- 计划与证据：`docs/Nova生僻候选与误拼纠错-计划-20270101.md:1`；截图 `C:/Users/SeanWang/AppData/Local/Temp/codex-clipboard-66669006-a526-4082-8a09-e4c433a2b856.png`；源码 `D:/VibeCoding/wenshu-ime/rime-sandbox/lua/nova_bridge.lua:286`、`:327`、`:922`。先固定正确/误拼、上下文/无上下文/已选前缀对照，再按生成/改写/融合责任做最小通用修复，不加单词白名单、不默认上线 raw Top-N。
- 本次尚未新跑实验或修改运行时代码；已保存计划和任务文件，等待用户确认复杂实现。未部署、未重启、未改注册表/方案/用户词库、未提交/推送。

## 2027-01-01 后续：jianteiban 生僻组合已复现并通用修复（隔离验证，未部署）

- 用户回复「继续」后执行计划。已实测：`jianteiban` 切为 `jian tei ban`，不启用神经层首选「见忒半」；真实提交截图前文后GPT-2改为「剪忒半」，而「剪贴板」未进入候选池。正确拼音 `jiantieban` 原链已首选「剪贴板」。根因是误拼候选覆盖缺失 + 模型在错误音节约束下改字，不是上轮未部署的raw Top-N。
- 实现于文枢仓库：新增 `rime-sandbox/lua/pinyin_correction.lua`，prediction_filter排序后接入。只在当前末尾活动段、无完整词条支持的sentence上尝试一次相邻字母换位；5–18字母、至多17个拼写、每次检查前16项，要求完整2–6汉字phrase、预编辑拼接和逐字反查读音一致；多种拼写均合理则不改。固定段/ASCII/完整或用户词/特殊输入/中间光标保护；保留原候选，明确注释「纠错→jiantieban」、来源dictionary，不冒充Nova。无额外模型推理，可用prediction/transpose_correction=false关闭。
- 主样本实测（同生产DLL 980605D9…、仓库Lua、本地模型、top_candidates=0，仅切纠错开关）：修前固定18例 **11/18→18/18**、0错误；无上下文/截图前文/已选前缀都能完整上屏「剪贴板」，还修复软件/输入法/计算机/文件换位误拼，正常拼写与忒/忒好/楠木不变。
- 新增16例（实现后、首次运行前固定）：完整默认上屏 **12/16→14/16**，已通过项不退化；修正键盘和浏览器误拼，张三/饕餮/多态性/正常整句未变。两项未解决：shujkuu选中后留「数据库u」、shouij留「时候ij」，规则不接管部分词，不计通过。回放器记录final_preedit/partial_selection，目标文字出现不再等同完整上屏。
- 旧集最终同生产DLL实测：纠错关闭/开启均 **143/147**、147/147完成、0错误、MRR0.982993，逐例候选及注释/名次/Top-1/来源/错误 **0差异**；旧127为125/127、诊断12为11/12、融合留出8为7/8。当前DLL的holdout-confirm两组均未命中，与上轮独立DLL结果不同，不混用数字。
- 机制回归：关闭GPT-2且重排模型路径不存在仍18/18；分段19/19、翻页PASS；新增词典纠错单测与prediction_filter第38组（无模型/开关/零强度/异常回退/清旧属性/来源）通过，既有Nova/数字Lua回归和Python编译、git diff --check通过；非TSF真实GUI。
- 时延：同独立DLL、188键、物理内存约60%且无合成施压，仅切开关，关闭均34.28ms/P95 65.22ms，开启37.50ms/67.26ms；均值约+3.22ms，不作卡顿修复结论。首批模型分配失败时系统提交余量约0.8GB，后续回放成功，未修native OOM也未改页面文件/关闭用户应用。
- 证据归档：`output/nova-typo-20270101/`（18文件），`comparison.json`含同条件比较和源码SHA；`typo-support-final-off/on.json`、`typo-holdout-final-off/on.json`记录输入、上下文、候选、模型状态和上屏，`typo-147-control/final.json`记录旧集，另含无模型、19项分段、延迟和单测日志；报告 `docs/NOVA-TYPO-DICTIONARY-FIX-20270101.md`，源码报告在 `D:/VibeCoding/wenshu-ime/docs/`。
- **未部署、未重启、未改注册表/方案/真实用户词库、未提交推送、未操作GUI、未下载模型**。当前生产仍旧filter（2C40BBA3…）与DLL，pinyin_correction.lua不存在，服务器PID23116未变。仅此次换位纠错通过，不宣称任意生僻候选、错拼或高内存卡顿全部修复；后续部署需另行确认且成套同步依赖，raw Top-N不启用。

## 2027-01-01 20:07 公开语料独立评测计划（联网来源已核实，待确认实施）

- 用户要求继续优化并联网找测试集、汇报结果。已联网核实官方 `UniversalDependencies/UD_Chinese-GSDSimp` 的README与test文件预览；有dev/test划分、wiki文本与token级Translit拼音。README声明CC BY-SA 4.0，并区分标注与底层原文版权；实际完整许可证文件仍待随数据归档。
- 已核实 `r2.17` tag 指向 `7b61ed473f963e911788efdf1f478154bc1053e4`（GitHub API）；样本预览能看到拼音转写，但有汉字残留和读音质量疑点，须按预先规则排除并报告，不能视为完美人工拼音金标。百科域和潜在训练重叠限制需保留。
- 实施计划：`docs/Nova公开语料独立评测与迭代-计划-20270101.md:1`。拟冻结dev最多100项/test最多200项，正常拼音与人工相邻换位分开，无上下文/真实提交左文分开，记录上下文失败、完整上屏、候选命中与延迟；只用dev迭代、代码冻结后test一次性验收，再回归旧147/分段19/换位34项。复用本地模型，不默认部署/上传。
- 本轮尚未下载完整数据、运行新评测或更改运行时代码，**没有外部测试成绩**。按用户复杂任务先计划确认规则等待实施确认；并发VMenuSettingsRs/android-link改动不触碰。

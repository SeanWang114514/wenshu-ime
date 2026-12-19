# 另一台电脑验收清单 — WenshuIME 1.0.16

目标:确认「装完就是文枢这个软件」,而不是只剩小狼毫/没装全。
安装包:WenshuIME-1.0.16-Setup.exe(自解压,运行 setup.bat 自动 UAC 提权 → install.ps1;提权后等待安装完成,避免临时目录被提前清理)。
SHA-256(r13,请用这个):6E9B09C6A83A8F7D994498405A1C9A30CC57C2B343A1F7F8B88080C03A7625B3
完整校验清单:同目录 SHA256SUMS.txt(ZIP、Setup、自检脚本、安装/卸载脚本、UI 与语音球 exe)。
装后自检:双击 %ProgramFiles%\Wenshu\verify-install.bat(安装时已复制到程序目录;Windows PowerShell 5.1 实测),真机安装应输出 ACCEPT_RESULT: PASS 24/24;如有 FAILED 行,请把整段输出发回。 rehearsal-only 开关 -SkipRegistry -SkipProcess -SourceRehearsal 会把编译后 schema/注册表/进程/自启项改为跳过,因此源码演练是 PASS 21/21,不代表真机验收。

## 装前(1 分钟)
- [ ] 记下这台机器原有的输入法列表(设置 → 时间和语言 → 语言 → 键盘),便于装后对比。
- [ ] 把 Setup.exe 拷到目标机,右键属性 → 数字签名/大小确认为 138,554,593 字节。

## 安装
- [ ] 双击 Setup.exe → 出现 "Install Wenshu IME?" 提示 → 点继续。
- [ ] UAC 提权弹窗 → 允许。若没有弹窗而安装失败,说明目标机当前用户不是管理员。
- [ ] 结束后若显示 "Setup finished",说明 install.ps1 走完;若窗口一闪而过,检查 %APPDATA%\Wenshu\deploy-failed.txt(存在即部署失败,需跑 %ProgramFiles%\Wenshu\repair-wenshu.ps1;它会重新执行 WenshuDeployer /deploy,只有退出码为 0 才清除该文件)。

## 装后立刻验证(每项都有明确判据)
- [ ] C:\Program Files\Wenshu\ 根目录内直接有 WenshuServer.exe / wenshu.dll / wenshux64.dll / rime.dll（安装脚本把 bin 内容平铺到根目录，没有 bin\ 子目录）。
- [ ] %APPDATA%\Wenshu\ 内有 zh.ico、en.ico、rime_ice.custom.yaml、user 词库(cn_dicts\*、nova_lm\gpt2.gguf)。
- [ ] 注册表 HKCU\Software\Microsoft\Windows\CurrentVersion\Run 有 WenshuVMenuWatcher / WenshuVoiceOverlay / WenshuServer 三项，值分别指向 %ProgramFiles%\Wenshu 下的对应脚本/exe（r13 自检会校验绝对路径且拒绝 .bak 等后缀）。
- [ ] %ProgramFiles%\Wenshu\ 内还有 verify-install.bat / verify-install.ps1 / uninstall.ps1（安装时已复制，SFX 临时目录会被清理）。
- [ ] 任务管理器结束 WenshuServer.exe 后,注销并重新登录或重启,三项能自动回来(验证自启,不是一次性拉起)。

## UI 与图标(核心:装完是文枢)
- [ ] 托盘/设置入口打开的是「文枢输入法 · 可视化设置」标题窗口,菜单里没有「打开小狼毫原生设置」。
- [ ] 候选词旁边:英文态是红框 A 图标,中文态是「中」字方格图标(参考图 ico-preview-en.png / ico-preview-zh.png)。
- [ ] 打字验证最近词块预测:输入「文枢」上屏后,接着输入时「输入法」应被提前排到候选前列。

## 语音球
- [ ] 启动语音输入(语音输入-悬浮球.bat 或设置页的语音入口)后,悬浮球出现在候选窗正上方,水平居中,且不抢输入焦点。

## 卸载/数据(可选)
- [ ] 跑 %ProgramFiles%\Wenshu\uninstall.ps1 后,用户词库与 *.custom.yaml 仍保留(%APPDATA%\Wenshu);HKCU\Software\Microsoft\Windows\CurrentVersion\Run 的 WenshuVMenuWatcher / WenshuVoiceOverlay / WenshuServer 三项都被移除,且不误杀同名非本文枢进程。
- [ ] 自检失败判据:verify-install.bat 末尾应显示 SELFCHECK_EXIT=1,不再只打印 FAIL 而以 0 退出。

## 如果某项失败,请把这些信息发回
- 失败项的编号(如「装后立刻验证第 2 项」)。
- Setup.exe 是否出现 UAC 提权弹窗、是否看到 "Setup finished"。
- %APPDATA%\Wenshu\deploy-failed.txt 是否存在及其内容。
- 目标机 Windows 版本(Win10 / Win11 / 版本号)。

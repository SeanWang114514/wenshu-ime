文枢输入法（Wenshu IME）独立版
================================

文枢是一款自包含的 Windows 10/11 x64 TSF 中文输入法，内置 Rime 输入引擎、GPT-2 整句重排模型与神经预测模型。
安装包自带全部运行时（WenshuServer、WenshuDeployer、WenshuSetup、rime.dll 与配置），
无需预先安装小狼毫（Weasel）或其他 Rime 前端，也不会修改系统里已有小狼毫的配置、注册表与进程。
模型支持中文用户名目录：模型和词表安装在程序目录的只读共享数据区。

安装
----
1. 解压本压缩包到任意目录。
2. 右键「安装文枢输入法.bat」→ 以管理员身份运行（双击会自动请求提权）。
3. 安装完成后，到 Windows 设置 → 时间和语言 → 语言 → 中文(简体) → 键盘 → 添加键盘，选择「文枢」。
4. 若候选面板没有立即出现，注销并重新登录 Windows。

目录
----
- 程序: %ProgramFiles%\Wenshu
- 用户数据与词典: %APPDATA%\Wenshu
- GPT-2 模型: %ProgramFiles%\Wenshu\data\nova_lm\gpt2.gguf
- 内置文枢语音: %ProgramFiles%\Wenshu\voice\WenshuVoice.exe（数据目录 %LOCALAPPDATA%\com.wenshu.voice，与独立 SayIt 隔离）
- 神经预测模型: %ProgramFiles%\Wenshu\data\neural\*.safetensors
- 注册表: HKCU\Software\Wenshu\IME（独立于 HKCU\Software\Rime\Weasel）

卸载
----
以管理员身份运行 %ProgramFiles%\Wenshu\uninstall.ps1。
卸载会保留 %APPDATA%\Wenshu 中的用户词典与设置。

已知限制
----
- 仅提供 TSF 输入法，不安装旧版 IME 键盘。
- 语音输入为内置「文枢语音」（从 SayIt 2.2.12 源码集成，独立进程 voice\WenshuVoice.exe）：无需安装外部 SayIt，不注册另一套键盘输入法，不默认录音或加载模型；首次打开后在文枢语音内配置识别模型或在线服务，可在其中启用悬浮球、全屏手势门控与白名单。文枢设置中心提供状态摘要、打开与退出入口。
- 首次部署会编译 Rime 配置并加载约 111 MB 的 GPT-2 模型，可能需要 1-2 分钟。

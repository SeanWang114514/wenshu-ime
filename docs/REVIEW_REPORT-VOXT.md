# Code Review Report — Voxt Integration

## 1. Critical Issues

C1 已修复：右上角按钮原先传给独立进程的互斥体名包含 rime 路径反斜杠，CreateMutexW 失败后子进程写 flag 即退出，独立窗口不会出现。现改为 independent_mutex_name() 将路径折叠成安全内核对象名，并支持命令行显式 --mutex。
C2 已修复（本地 mock LLM 端到端复验发现）：llm.rs 的 json_escape 只返回转义后的内容、不带 JSON 字符串两侧引号，却被 llm::complete 和 store::history_line 当作完整 JSON 字面量使用，导致 /chat/completions 请求体与 voice-history.jsonl 记录都不是合法 JSON。新增 json_string() 并在两处替换；19 项单测、release 重建与 mock 重试复验通过。

## 2. Major Issues

M1 已修复：transcribe_ai 未归一到 LLM 动作，现映射为 transcribe_clean，并新增单测。
M2 已修复：后台 notes_enabled/meeting_enabled 默认 true 与 UI 默认关闭不一致，现均默认 false。
M3 已修复：LLM 失败未合并到 Res.error；现合并进结果错误并在笔记/会议正文写入显式处理提示。
M4 已修复：selection_first 无条件 Ctrl+C；现仅前台焦点判定为可编辑控件时才读取选区，否则回退 ASR。

## 3. Minor Issues

- meeting_source=system/both 仍未实现 loopback，当前明确写日志与记录后回退麦克风。
- 时间戳硬编码 UTC+8，非中国时区文件时间不准。
- 重启输入法服务在歧义时静默 no-op。
- 既有 hotkey/hotkey_recorder_pid 配置前缀碰撞非本次引入；hotkey_raw() 已有精确读取路径。
- 最终只读复核 Minor 1 已修复：重复打开独立窗口时第二个进程写入 tab:N 而非仅 open，已存在实例可切换到按钮所在页。
- 最终只读复核 Minor 2 已修复：flag watcher 先识别完整指令再删除标记，读到半截内容时不再丢请求；tab:N 也要求数字解析成功。
- 最终只读复核 Minor 3 已修复：CreateMutexW 前先 SetLastError(WIN32_ERROR(0))，避免陈旧 183 误判为非首实例。

## 4. Performance Suggestions

- 选区读取在 UIA 焦点探测后才执行，避免无关窗口误触；UIA 超时仍可能增加一次动作延迟。
- 历史为 JSONL 追加写，不做同步全文搜索，避免拖慢主录音链路。

## 5. Security Issues

- LLM key 仅进入 Authorization 头，HTTP 错误体做 key 替换；本地 mock 请求已确认头存在且请求体不含 key 字段，真实外部服务日志仍需检查。
- API key 当前保存在纯文本 voice-settings.txt，未接入 DPAPI/Credential Manager，仍属已知风险。
- 笔记/会议默认关闭，避免旧配置在无提示情况下静默落盘。

## 6. Architecture Suggestions

- 独立窗口采用第二进程而非同进程第二 HWND，避免重构全局 APP/HWND 假设。
- 重型 Voxt 能力（分段、说话人、模型下载、导出）应作为独立阶段，不应继续堆进当前语音页卡片。

## 7. Dependency Issues

- 未引入新第三方依赖；HTTP/JSON/剪贴板/UIA 均复用 windows crate 与现有 http.rs。

## 8. Final Verdict

本轮 Critical/Major、后续发现的 C2，以及最终只读复核的 3 个 Minor 均已修复并通过构建、19 项后端单测、CLI 自检、GUI Win32 自动化（点击/外部点击/Esc/重复启动）与本地 mock LLM 端到端测试。真实外部 LLM 服务与洁净环境安装尚未验证，因此不得宣称这两项已完成。

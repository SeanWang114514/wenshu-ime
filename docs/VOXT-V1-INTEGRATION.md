# 文枢 v1 × Voxt 集成说明

## 结论

本次不是把 Voxt 的 macOS/Go/Swift UI 搬过来，而是把 Voxt 2 的能力模型按文枢现有 Windows/Rust/GDI 架构重新落到 v1 设置和 VoiceOverlayRs 后台。v1 语音页新增 5 张文枢风格卡片；后台新增动作路由、LLM、选区、历史、笔记、会议、应用规则、词典、重试链路。右上角“独立窗口”入口启动第二个真实设置进程，并修复了互斥体名不能含反斜杠导致进程启动后立刻退出的问题。GUI 自动化已验证点击按钮、外部点击不关闭、Esc 不关闭与重复启动恢复；本地 mock LLM 已验证请求体、鉴权头、重试落盘与剪贴板链路。

## 功能映射

| Voxt 能力 | 文枢 v1 设置/后台 | 状态 |
| --- | --- | --- |
| 语音转写 | 原有录音/ASR/注入链路 | 已保留 |
| AI 润色 | 语音动作=转写+AI润色，OpenAI兼容 /chat/completions | 已接入；本地 mock 端点 PASS，真实外部端点待验 |
| 翻译 | 语音动作=翻译 + 目标语言 | 已接入；本地 mock 端点 PASS，真实外部端点待验 |
| 改写/助手 | 语音动作=改写 + 通用提示词 | 已接入，无独立结果卡片/follow-up UI |
| 应用增强 | 应用规则文件：exe子串=提示词|按键 | 已接入基础版，无网页域名规则 |
| 词典 | 词典文件：术语或错词=正词 | 已接入 prompt 约束，无学习功能 |
| 会议 | 语音动作=会议记录，Markdown 落盘 | 仅麦克风；system/both 明确回退并告警 |
| 笔记 | 语音动作=笔记，Markdown 落盘 | 已接入 |
| 历史/重试 | voice-history.jsonl，--retry-last | 已接入；JSON 字面量编码已修复；无搜索/导出 UI |
| 模型管理 | model_dir 配置项 | 仅目录设置；无下载/校验/卸载 |
| 云端 ASR | 原有 OpenAI 兼容云端 | 已保留 |
| 长录音分段 | 无 | 未实现，当前上限 60s |
| 密钥存储 | 设置文件明文 | 未接入 DPAPI/Credential Manager |

## 配置键

voice_action, llm_enabled, llm_base_url, llm_api_key, llm_model, llm_translate_target, llm_prompt, llm_timeout_secs, selection_mode, post_insert_key, history_enabled, history_dir, history_keep_audio, notes_enabled, notes_dir, dict_enabled, dict_file, app_rules_enabled, app_rules_file, meeting_enabled, meeting_dir, meeting_source, model_dir。

以上键已在 Voice/default/load/save 中同步，避免整文件重写时丢失。

## 验证

- VMenuSettingsRs: cargo +1.99.1-x86_64-pc-windows-gnu check --locked/build --locked --release 均 exit 0，5 个既有 warning。
- VoiceOverlayRs: cargo +1.99.1-x86_64-pc-windows-gnu test --locked 19 passed / 0 failed；build --locked --release exit 0。
- CLI: voice-overlay.exe --selftest OK (134 checks)；vmenu-settings.exe --hotkeytest OK；--pacetest OK。
- 独立进程探针：显式安全互斥体与默认派生互斥体都能创建标题为“文枢输入法 · 独立设置”的窗口并拿到有效 HWND。
- GUI Win32 自动化：真实点击右上角按钮后创建独立进程（最终复验 PID 11744，HWND 4065844，标题“文枢输入法 · 独立设置”）；屏幕外部鼠标点击后独立进程存活且窗口可见，主面板隐藏；Esc 后独立窗口仍可见；重复 --show 只保留首个进程与窗口。最终复核的 3 个 Minor（重复打开携带 tab:N、flag 完整识别后再删除、互斥体创建前清 last-error）修复后已重新构建并复验 PASS。
- 本地 mock OpenAI 兼容端点：/chat/completions 请求体解析为合法 JSON，Authorization 头存在，prompt 与原文正确传入，重试结果写入剪贴板，voice-history.jsonl 新增记录字段均为合法 JSON 字符串；发现并修复 json_escape 缺少两侧引号的问题后复验通过。
- 未执行：真实外部 LLM 服务、洁净环境安装、真实桌面人工视觉检查。

## 已知限制

见 PROJECT_STATUS.md 与 REVIEW_REPORT-VOXT.md。不要把“设置中已暴露”理解为“重型后台能力已完整实现”。

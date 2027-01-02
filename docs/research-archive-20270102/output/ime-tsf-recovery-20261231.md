# 2026-12-31：文枢真实 TSF 输入复测

## 目标

在隔离的 Notepad 窗口确认文枢是否能接收按键、显示拼音候选并上屏；不改输入法源码、注册表、方案文件或用户词库。

## 现场证据

- 复测开始前 `%APPDATA%\Wenshu\user.yaml` 的 `previously_selected_schema` 是 `melt_eng`，更新时间 2026-12-31 21:03:34。
- Notepad 中调出 Rime 方案选单后，首项 `Easy English Nano` 处于选中状态；菜单第三项为 `雾凇拼音`。这确认 Rime 当前停在英文方案。
- 选中第三项 `雾凇拼音` 后，先输 `n`、再逐键补齐 `nihao`。拼音组合正常更新；`nihao` 候选首位为「你好」，候选带 `nova` 来源标记。
- 按空格后候选窗关闭，Notepad 文档中实际显示「你好」，证明本机 TSF 按键、候选窗与提交均通。
- UI 选择后 Rime 自动持久化 `%APPDATA%\Wenshu\user.yaml`：`previously_selected_schema: rime_ice`，`schema_access_time.rime_ice` 更新。`%APPDATA%\Wenshu\wenshu-input-state.txt` 更新为 `rime_ice:text`。
- 当前 `WenshuServer` 和 `wenshu-tray` 进程存活；其文件摘要与 stage 一致（此前复查记录）。

## 结论

本次“打拼音不出中文候选”的直接原因是 Rime 停在 `melt_eng`（`Easy English Nano`）英文方案，而不是 `rime_ice` 中文拼音方案。切换到 `rime_ice` 后，真实 TSF 输入及上屏成功；当前选择已由 Rime 保存。未修改源码、schema 文件、注册表、用户词库或模型。

## 限制

已在本机 Notepad 验证一个全拼样例。尚未验证重启后其它宿主的默认语言/输入配置、干净 Windows 安装/卸载或真人长时输入。此次成功不等于通用准确率保证。

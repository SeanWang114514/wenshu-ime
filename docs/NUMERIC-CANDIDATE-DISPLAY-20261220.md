# 数字收藏候选：完整显示与无序号

## 目标与当前状态
- 用户输入 131 后，候选展示完整收藏文本，例如 13122500717，不显示前置序号。
- 数字已经逐键上屏；鼠标选择只补剩余文本，不能把 131 再上屏一次。空格/回车仍只结束数字输入。
- **原生源码已由 CI38 完整编译并部署到本机。回归通过；未做真实输入框截图验收，因此仍请用户验证候选是否显示 13122500717、无前置序号且点击不重复上屏。**

## 根因与实现
- Rime Candidate.text 同时用于菜单和提交，因此直接把 suffix 改成完整文本会导致重复前缀。该尝试已撤回。
- Lua 用 comment 携带 `0x1f + NL1:<UTF-8字节数>:<完整文本>`，真实候选 text 保持原提交文本。长度可隔离 nova_badge 追加的概率尾注。
- 只有服务端通过会话属性 wenshu_num_display_v1=1 宣告能力时才生成标记，旧服务端回退原行为，不会泄漏内部注释。
- Weasel _GetCandidateInfo 在展示副本中读取完整文本、清除内部注释；不会改变 Rime 的候选或选择接口。
- _Respond 与 _GetContext 对整页全部为数字收藏时发送 grid_2d=2，复用现有 HorizontalLayout 的无序号能力。preview_all 同步使用展示文本并省略标签。
- 适用当前横向主题。其他布局与混合未标记候选仍按原编号规则，不宣称全面支持。

## 文件
- rime-sandbox/lua/num_live_trans.lua：带能力协商的显示元数据。
- packaging/patches/num-live-display.patch：原生改动补丁，仅含本轮数字显示改动，不含本机既存品牌补丁。
- 原生实现位于 weasel-vmenu 的 `wenshu-standalone` 分支，部署提交 `6c45b1613fc09a8e5fea7ff2c925f29ed2f8598b`；改动文件为 `RimeWithWeasel/RimeWithWeasel.cpp`、`include/RimeWithWeasel.h` 与 `WeaselTSF/CandidateList.cpp`。

## 验证记录
- tests/test_num_live_display_native.py：g++ 编译实际 C++ 解析函数摘录，13 个边界 case PASS。不是完整 Weasel 构建。
- tests/test_num_live_digit.py：处理器、Nova 数字直通、混合中英文收藏、重复前缀、UTF-8 长度和旧端回退 PASS。
- tests/test_num_live_commit.py：真实 rime.dll + 临时 profile，数字逐键提交、空格/回车不展开、显示元数据、选择API总提交不重复、旧端无标记 PASS。
- tests/test_digit_edit.py：退格恢复收藏、空格仅收尾、选择API只提交尾部 PASS。
- git diff --check、补丁应用/反向检查与独立审查通过。
- CI38（run 50564023511，commit 6c45b1613fc09a8e5fea7ff2c925f29ed2f8598b）完整构建成功；产物包 SHA-256 E879E82A8C3E203135FCBE6A3D52CE4660127F7C84936ADBE652E16581534318。
- 2026-12-20 09:25 本机安装确认：wenshux64.dll=3A45716E…99A0，wenshu.dll=A4676FAC…2BFA，WenshuServer.exe=50374AC1…A300；server 运行中，setup 自检 PASS 29/29。
- 源码 `num_live_trans.lua` 与已安装版本 SHA-256 一致（2355505C…A7975）；数字 131/空格/回车与选择 API 的 engine 回归 PASS。
- 发布包 1.1.1 的 ZIP SHA-256 6A5F1550CDC21665FDD7235AA74CAC79D985E56FE244DC972E9595F11F65BFAF，Setup SHA-256 2C032E90AF87D2F922F10756906F3FE9320AC74B1C54DF0BC399C52EA9D547AD；ZIP 完整性 250 files PASS。

## 遗留验收
- 未进行真实 TSF 文本框内的视觉/键盘交互验收；请用户重启或切换输入法后验证完整号码、无序号、鼠标上屏不重复，以及普通拼音/V 菜单不变。
- SayIt 状态文件在 09:22:18（本机原生部署前）已显示悬浮球 `enabled=false`，早先 09:19 状态读数为 true；本轮没有写入或启用 SayIt 配置，避免覆盖用户状态。
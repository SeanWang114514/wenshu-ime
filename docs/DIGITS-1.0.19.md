# 数字输入热修复 · 1.0.19
按下提交数字，松开时只为命中项创建候选。空格或回车补齐相同前缀的剩余部分。未改动 TSF 或用户收藏。
真实 Rime 在临时配置副本中重放 311、131、1315、777131、交叠按键并检查提交、候选与原始组合串。数字单测、切换快捷键及上下文测试通过。
独立审查：四条主要路径无阻断；补测交叠和残留组合。原应用界面、鼠标点选和干净系统安装未验证；宿主若不发送松键事件，数字仍提交但可能无候选。
打包目录运行 `./build-package.ps1 -Version 1.0.19 -OutDir ./out-20261219-r3 -DataRoot ./profile-data -SkipSyncCheck`。解包后 Assert-WenshuPackage 通过。
WenshuIME-1.0.19.zip，148321327 字节，SHA256 3E01648B62FEB082D47BAA9754DA34376E60384187C95ED1F27DA53CEDAA0783。
本机已应用脚本，无需重装。回退：将包旁 before-hotfix 中两个旧脚本还原到 %APPDATA%/Wenshu/lua，运行 WenshuDeployer.exe /deploy。
## 2026-12-19 追加热修：退格补位与候选余量

- 症状：输入 12 → 退格 → 31 后不再出现常用词；选中常用词时整串（13122500717）被再次插入。
- 根因一：数字缓冲在退格时被整段清空，后续补位永远凑不满 3 位前缀。
- 根因二：候选文本带完整号码，余量截取只写在空格/回车上屏路径，鼠标选词绕过了截断。
- 修复：退格只缩短一位并保留缓冲；候选文本在 num_live_trans 生成时就去掉已上屏前缀（键盘/鼠标一致）；上屏后通过 commit_notifier 清空缓冲。
- 验证：tests/test_digit_edit.py（12→退格→31、1312→退格、777→退格、选词余量）、test_num_live_digit.py、test_digit_events.py 全部 PASS；实机 1.0.19 用户目录热替换后复测 131 → 候选 22500717，提交得 22500717。
- 影响文件：rime-sandbox/lua/num_live_proc.lua、num_live_trans.lua；旧文件备份于 wenshu-package/out-20261219-r3/dist/before-digit-edit。
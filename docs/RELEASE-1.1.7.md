# 文枢输入法 1.1.7：原创外观

## 变更

- 候选窗默认使用文枢「墨白」，深色模式使用文枢「墨夜」；交付配置只包含这两套配色。
- 清理打包运行时携带的上游配色和预览图；包内仅保留两张自绘预览图。
- 新绘制无文字品牌图标，统一替换托盘、设置程序和安装器资源图标。
- 设置面板移除系统原版浅色回退选项；输入方案、词库、预测及快捷键逻辑未改。

## 资源

- `dev/preview/make_brand_icon.ps1` 生成 `dev/preview/wenshu-brand-1024.png` 和三份多尺寸 ICO。
- `dev/preview/make_scheme_previews.ps1` 自绘墨白、墨夜候选窗预览。
- `rime-sandbox/weasel.yaml` 仅保留 `wenshu_ink` 与 `wenshu_ink_dark`。
- `wenshu-package/build-package.ps1` 每次构建都会剔除上游预览文件并复制文枢自有预览，防止旧素材回流。
- `wenshu-package/scripts/install.ps1` 升级时清理程序目录遗留预览，并同步安装版本信息；保留工具校验清单。

## 验证

- `packaging/build-release.ps1 -Version 1.1.7 -KeepStage` 构建成功。
- stage 自检：`ACCEPT_RESULT: PASS 32/32`。
- ZIP 检查：预览图 2 张；`shared/weasel.yaml` 和 `user/weasel.yaml` 均只有墨白/墨夜两套配色，无上游配色条目。
- 设置程序重新编译成功；`VMenuSettings.exe` 及托盘、安装器品牌 ICO 均使用新图标，资源哈希清单匹配。
- 用户配置已重新部署；当前 `%APPDATA%\Wenshu\build\weasel.yaml` 只含墨白、墨夜，未发现上游默认配色。
- 管理员升级后核验：注册表与 `build-info.json` 均为 `1.1.7`，主运行时二进制与 stage 哈希一致；系统预览目录仅有两张文枢自绘图。
- 已安装版本自检：`ACCEPT_RESULT: PASS 35/35`；升级后 WenshuServer、托盘和设置进程均重新启动。

## 产物

- `out/WenshuIME-1.1.7.zip`：210,150,568 B，SHA-256 `80ECD32B0A74CDDECF7774BA2FA733629B5F8D3CBDE721B360B6F544A6F3D5D3`。
- `out/WenshuIME-Setup-1.1.7.exe`：202,231,677 B，SHA-256 `563152657E281B36670B52D6DBAD7370A95156F8F21E91668EDAE2A1DBD439A8`。

## 安装说明

尚未发布到 GitHub。1.1.7 已安装到当前系统，并将旧预览图清理逻辑纳入升级路径。

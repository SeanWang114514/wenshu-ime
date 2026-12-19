# lead 阶段笔记 2026-12-19（压缩摘要备份）

m00823–m00890 语音音频改造（lead 自做）
TASK AS OF BLOCK: 目标 goal-d4fdafa8-a9ca-4502-9818-efffb19e8805（完成之前所说的所有任务直到部署完成，revision 6 active roundsStarted 3 max 256），树 tree-dd60a62d526b7389。工作树 D:/VibeCoding/wenshu-ime，HEAD e67911f，大量既有未提交改动必须保留；用户目录 C:/Users/SeanWang/AppData/Roaming/Wenshu，程序 C:/Program Files/Wenshu；非管理员。
VMenuSettingsRs/src/pages/voice.rs 两处修复（已落盘，4/4 单测通过）：
- voice.rs:2430 fn btn_by_id 缺 BID_MODEL_INSTALL 分支（fallthrough 到 b_pace_reset），已加 BID_MODEL_INSTALL => &self.b_model_install。
- voice.rs:1779 fn mic_sel：旧实现同名设备找不到时会按索引 want 兜底选到别的设备；改为名字非空时只按名字匹配、找不到返回 -1。voice.rs:1568 mic_cur 文案仍写“会自动用系统默认”，与 -1 语义不完全一致，未改。
VoiceOverlayRs/src/audio.rs 采集层重写（编译通过，测试增至 27 项）：
- 新增 enum Input { Mic, System } 与 fn inputs(action:&str, source:&str)->Result<&'static [Input],String>：仅 action=="meeting" 读 meeting_source（空/mic→[Mic]，system→[System]，both→[Mic,System]，非法报错），其它动作固定 [Mic]。
- 新增 struct PacketClock(Option<u64>) 与 fn offset(&mut self, qpc:Option<u64>, cursor:usize, elapsed:usize, count:usize)->usize：WASAPI QPC 100ns/625 得 16k 样本位置；sample > elapsed+1600 或 <= cursor+32 退回 fallback=cursor.max(elapsed.saturating_sub(count))，防坏时间戳巨量分配。
- pub fn start_capture(spec:&str, action:&str, source:&str)->Result<(AudioBuf,CaptureHandle),String>；fn run_capture(spec, requested, buf, stop, failed, tx)；unsafe fn capture_packets 支持麦克风 + 系统回环（eRender 默认端点 + AUDCLNT_STREAMFLAGS_LOOPBACK）双源采集，both 时 push_samples 按 offset 写并 saturating_add(src/2) 混音，单源 copy_from_slice。
- AudioBuf::push_samples 签名改为 fn push_samples(&self, offset:usize, out:&[i16], mix:bool)，data 用 resize 补零。
- CaptureHandle 增加 failed: Arc<AtomicBool> 与 pub fn interrupted(&self)->bool（读 failed）；run_capture 只在 Err 时 failed.store(true)，正常 stop 不再误判设备断开。
- fn select_index(devs: impl Iterator<Item=(i64,&str)>, sel: Selector)->Result<i64,String>：Index 精确、IndexName 需索引+名字、Name 同名多设备判歧义报“所选麦克风已断开或存在同名设备，请重新选择”。
- pub fn device_line(spec:&str)->String 解析不到时原样返回 spec，绝不把别的设备写回配置。
- unsafe fn activate(dev:&IMMDevice, loopback:bool) 的 Initialize 第二参数按 loopback 传 AUDCLNT_STREAMFLAGS_LOOPBACK；旧 open_capture / resolve_device 已删除。
VoiceOverlayRs/src/main.rs 本轮改动（编译通过，26 项测试）：
- struct Engine 增 session: Option<(asr::AsrCfg,String)>；start_rec 在录音开始时固定 asr::load_cfg()+voice_action()+cfg::get("meeting_source") 快照，调 audio::start_capture(&spec,&action,&source)，删除“失败回退 default 设备”的旧逻辑（改 fn capture_failed 报“音频采集失败：…”）。
- 预览线程条件改 action=="transcribe" && !asr::is_cloud(&cfgv) && !copy，cfgv 移入 stream_thread(ctl,gen,frames,cfgv)；stream_thread 删 local_alive 轮询门禁。
- stop_rec 先 eng.session.take()；handle.interrupted() 为真则 abort_rec + capture_failed(“设备已断开，请检查音源”)；停止后 take() frames 取 samples，空样本 fail(“未收到音频，请检查所选音源”)，否则 recognize_thread(sh,ctl,gen,cfgv,action,samples)。
- recognize_thread 删掉 “if cloud || asr::local_alive(0.5)” 外层门禁，backend 由 cloud 决定，内部保留 transcribe/transcribe_stream 分支。
- 主循环 REC 分支改为 eng.handle.as_ref().is_some_and(|h| h.interrupted()) || 超 MAX_SECONDS(60.0) 触发 stop_rec。
- http.rs 已有 loopback 禁重定向补丁：WinHttpSetOption(Some(request.0), WINHTTP_OPTION_REDIRECT_POLICY, Some(&never_redirect)) 失败 fail closed；http::redirect_tests::loopback_redirect_is_not_followed（本地 TcpListener 回 302，断言第二个 listener 无连接）已通过。
Windows API 事实（windows-0.61.3）：CryptProtectData(pdatain:*const CRYPT_INTEGER_BLOB, szdatadescr:PCWSTR, poptionalentropy, pvreserved, ppromptstruct, dwflags:u32, pdataout:*mut CRYPT_INTEGER_BLOB)->Result<()>；CRYPT_INTEGER_BLOB{cbData:u32,pbData:*mut u8}；LocalFree 在 Win32::Foundation：pub unsafe fn LocalFree(hmem: Option<HLOCAL>)->HLOCAL，HLOCAL(pub *mut c_void)；AUDCLNT_STREAMFLAGS_LOOPBACK=131072u32、AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR=_AUDCLNT_BUFFERFLAGS(4i32)、GetBuffer 带 pu64qpcposition；WinHttpSetOption(hinternet:Option<*const c_void>, dwoption:u32, lpbuffer:Option<&[u8]>)->Result<()>。
构建环境：cargo +1.99.1-x86_64-pc-windows-gnu test --offline --target x86_64-pc-windows-gnu；PATH 需 C:/Users/SeanWang/.cargo/bin;D:/tools/llvm-dlltool；RUSTFLAGS="-C linker=rust-lld -C link-self-contained=yes"。两 crate 共用 target，并行 cargo 会 file lock 等待。Windows 上 rg pattern 里裸 () 会被当分组报 unclosed group，必须转义。

---

m00891–m01130 五个子代理派发与打包资产盘点（lead 决策）
派发（均带 Timeline: tree=tree-dd60a62d526b7389 与任务 id，明确只改白名单文件、不提交不发布、不碰用户环境）：
- rerank（candidate）：只改 rime-sandbox/lua/nova_weight.lua 与相关 tests。
- upgrade（installer,brand）：只改 D:/VibeCoding/wenshu-package 的 install/uninstall/verify-install 脚本。
- localasr（runtime）：只改 VoiceOverlayRs/src/asr.rs。
- models-ui（models）：只改 VMenuSettingsRs/src/pages/model_install.rs。
- key-store（privacy）：只改 VMenuSettingsRs/src/pages/data.rs、VoiceOverlayRs/src/cfg.rs、两侧 Cargo.toml 与新共享模块 shared/voice_keys.rs。
关键决策与理由：main.rs 由 lead 自己改（子代理只报接口需求），避免多人并写同一文件；录音开始时固定 AsrCfg 快照，防止半途切云端把本地录音发上网（隐私边界）；asr 层本地失败绝不回落云端。upgrade 负责 verify-install.ps1 与打包清单约定：tools/SHA256SUMS.txt 格式为“十六进制哈希、两个空格、文件名”，校验 VMenuSettings.exe、VoiceOverlay.exe、wenshu-tray.exe、brand.ico 四项。
打包资产盘点（D:/VibeCoding/wenshu-package）：build-package.ps1 30326 字节是真正入口（另有 build-package.ps1.bak-20261213-pre-newui 28176）；VERSION 内容为 6；release-assets.lock.json 3109 字节；根 verify-install.ps1 1915 与 scripts/verify-install.ps1 7699 两处；scripts/install.ps1 8049、scripts/uninstall.ps1 8675、scripts/verify-install.bat 215、scripts/README.txt 1273；download/ 目录存在；branded-bin/ 与 wenshu_icon_dib/ 目录存在。
build-package.ps1 关键事实：参数含 -Version/-OutDir/-PkgRoot/-RepoRoot/-ProgRoot/-ProfileRoot/-DataRoot/-BaseAsset/-SkipZip/-UiExe/-VoiceExe/-AllowUnpinnedTool；57-60 行解析 PkgRoot/RepoRoot（默认同级 wenshu-ime）/OutDir；64-92 行读 release-assets.lock.json、校验上游 zip 的 sizeBytes 与 sha256、用 7z 解到临时 runtimeExtract；107-117 行取 branded-bin、download/rime-userfreq.dll、scripts、profile-data（禁止默认读实时用户目录）；171 行 binWanted=('wenshu.dll','wenshux64.dll','WenshuServer.exe','WenshuDeployer.exe','WenshuSetup.exe')；201 行 toolWanted=('VMenuSettings-Wenshu.exe','vmenu-watcher-wenshu.ps1','WenshuSettings.ps1','repair-wenshu.ps1','update-rime-userfreq.ps1')；380-386 行把 voice-settings.txt 的 asr_api_key/asr_token/api_key/token 正则脱敏；410-415 行按 *Wenshu*/*文枢*/*语音*.bat/update-rime-userfreq.ps1/vmenu-watcher-wenshu.ps1 从 RepoRoot 根目录捞工具（会连带 dev 日志与旧 .bak，注释已记录 1.0.15 事故）；421-437 行无条件用 target/x86_64-pc-windows-gnu/release/vmenu-settings.exe 与 voice-overlay.exe 覆盖 tools，并对照 lock 的 firstpartyTools 哈希，不符要求 -AllowUnpinnedTool；503-504 生成 SHA256SUMS.txt；531-556 用 Compress-Archive 打 zip 并输出 SHA256。
已确认缺口（未修）：build-package 只捞 VMenuSettings-Wenshu.exe，缺 VMenuSettings.exe、wenshu-tray.exe、brand.ico；脱敏正则未匹配 dpapi_asr_api_key/dpapi_llm_api_key；watcher D:/VibeCoding/wenshu-ime/vmenu-watcher-wenshu.ps1 硬编码 Join-Path $PSScriptRoot 'VMenuSettings-Wenshu.exe'，且 $args = @('--rime', $RimeDir, '--mutex', ...) 未给 RimeDir 加引号（RimeDir 含空格时会断）。
真实引擎上下文探针 tests/test_engine_context.py（222 行，未跟踪）：用 ctypes 加载 rime.dll，Engine(dll, data_dir) 建 Traits(shared/user=root, prebuilt/staging=root/build, app_name=rime.ctxprobe)，方法 open() select_schema('rime_ice')、keys(seq) process_key、candidates() get_context、context_text() 读 property 'nova_context/text'、select(index)、take_commit()、finish()；--prepare 把 %APPDATA%/Wenshu 复制到 %TEMP%/rime-engine-probe 并排除 rime_ice.userdb；显式拒绝 data_dir 等于真实用户目录。
实测失败：python -B tests/test_engine_context.py "C:/Program Files/Wenshu/rime.dll" "%TEMP%/rime-engine-probe" 报 RuntimeError: missing nova_context/text；且该副本只有 probe-logs/ 与 user.yaml，缺 build/lua/词典。结论：必须先用 --prepare 生成带 build 的副本再跑，脚本取值路径仍需核实；此失败不能当作候选回归结论。
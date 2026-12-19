//! voice-overlay (Rust 重构)：语音输入悬浮球的等价实现。
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
//! 行为契约见 docs/spec-*.md；Python 原版 D:/rime-sandbox/voice-overlay.py。
#[macro_use]
mod log;
mod app_rules;
mod asr;
mod audio;
mod cfg;
mod hotkey;
mod http;
mod inject;
mod llm;
mod selection;
mod store;
mod ui;

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicIsize, AtomicU64, AtomicU8, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::time::{Duration, Instant};

use windows::core::w;
use windows::Win32::Foundation::{CloseHandle, GetLastError, ERROR_ALREADY_EXISTS};
use windows::Win32::System::Threading::{CreateMutexW, OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION};

// ---- 常量（与 Python 原版逐字对齐）----
const POLL_MS: u64 = 20;
const CFG_POLL_S: u128 = 400; // ms
const MAX_SECONDS: f64 = 60.0;
const TAP_MIN: f64 = 0.25;
const STREAM_MIN_AUDIO: f32 = 0.6;
const STREAM_MIN_DELTA: usize = 1;
const STREAM_INTERVAL: f64 = 0.4;
const STREAM_INTERVAL_MAX: f64 = 1.0;
const STREAM_TAIL_RATIO: f64 = 0.08;
const MOD_RELEASE_WAIT: f64 = 120.0;
const ABORT_RETRACT_WAIT: f64 = 10.0;
const TOAST_TEXT: &str = "已复制";
const TOAST_MS: u64 = 1600;

const HIDDEN: u8 = 0;
const REC: u8 = 1;
const PROC: u8 = 2;
const DONE: u8 = 3;

fn st(ctl: &Ctl) -> u8 {
    ctl.state.load(Ordering::SeqCst)
}
fn set_st(ctl: &Ctl, s: u8) {
    ctl.state.store(s, Ordering::SeqCst);
}

// ---- 共享控制块（替代 Python Overlay 的线程共享字段）----
struct Ctl {
    state: AtomicU8,
    emitted: Mutex<String>,
    stream_halt: AtomicBool,
    rec_gen: AtomicU64,
    copy_only: AtomicBool,
    target_hwnd: AtomicIsize,
    frames: Mutex<Option<Arc<Mutex<audio::AudioBuf>>>>,
    no_send: bool,
}

struct Shared {
    tx: mpsc::Sender<Msg>,
    ui: Mutex<ui::Ui>,
    stop: AtomicBool,
}

fn uisend(sh: &Shared, c: ui::Cmd) {
    if let Ok(u) = sh.ui.lock() {
        u.send(c);
    }
}

enum Msg {
    Click,
    Toggle,
    Toast(String),
    Fail(String),
    Quit,
    Chord(hotkey::ChordEvent),
    Result(Res),
}

struct Res {
    display: String,
    send: String,
    kept: usize,
    copy: bool,
    cloud_gen: Option<u64>,
    /// 失败原因（给人看的一句短话）；空串 = 没有记录，交给上层兜底文案。
    error: String,
    /// 成功注入 final 后是否补一次 VK_RETURN。
    post_enter: bool,
}

// ---- 主线程持有的每轮录音状态 ----
struct Engine {
    rec_start: Option<Instant>,
    handle: Option<audio::CaptureHandle>,
    session: Option<(asr::AsrCfg, String)>,
    pending_start: bool,
    pending_at: Option<Instant>,
    done_at: Option<Instant>,
}

fn exe_dir() -> PathBuf {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|q| q.to_path_buf()))
        .unwrap_or_else(|| PathBuf::from("."))
}

fn resolve_rime_dir() -> PathBuf {
    if let Ok(v) = std::env::var("RIME_DIR") {
        let p = PathBuf::from(&v);
        if p.is_dir() {
            return p;
        }
    }
    // Wenshu installs write Software\Wenshu\IME + %APPDATA%\Wenshu. Check them
    // before the Weasel residue, else a Wenshu-only machine finds no config.
    if let Some(v) = reg_read_string(w!("Software\\Wenshu\\IME"), w!("RimeUserDir")) {
        let p = PathBuf::from(v);
        if p.is_dir() { return p; }
    }
    if let Ok(a) = std::env::var("APPDATA") {
        let p = PathBuf::from(a).join("Wenshu");
        if p.is_dir() { return p; }
    }
    if let Some(v) = reg_read_string(w!("Software\\Rime\\Weasel"), w!("RimeUserDir")) {
        let p = PathBuf::from(v);
        if p.is_dir() {
            return p;
        }
    }
    if let Ok(a) = std::env::var("APPDATA") {
        let p = PathBuf::from(a).join("Rime");
        if p.is_dir() {
            return p;
        }
    }
    let legacy = PathBuf::from(r"D:\rime-sandbox");
    if legacy.is_dir() {
        return legacy;
    }
    exe_dir()
}

fn reg_read_string(sub: windows::core::PCWSTR, name: windows::core::PCWSTR) -> Option<String> {
    use windows::Win32::System::Registry::{
        RegCloseKey, RegOpenKeyExW, RegQueryValueExW, HKEY, HKEY_CURRENT_USER, KEY_READ, REG_SZ,
        REG_VALUE_TYPE,
    };
    unsafe {
        let mut hkey = HKEY::default();
        let rc = RegOpenKeyExW(HKEY_CURRENT_USER, sub, Some(0), KEY_READ, &mut hkey);
        if rc.is_err() {
            return None;
        }
        let mut ty = REG_VALUE_TYPE::default();
        let mut buf = [0u16; 512];
        let mut cb = (buf.len() * 2) as u32;
        let rc2 = RegQueryValueExW(
            hkey,
            name,
            None,
            Some(&mut ty as *mut REG_VALUE_TYPE),
            Some(buf.as_mut_ptr() as *mut u8),
            Some(&mut cb as *mut u32),
        );
        let _ = RegCloseKey(hkey);
        if rc2.is_err() || ty != REG_SZ {
            return None;
        }
        let n = (cb as usize / 2).saturating_sub(1);
        let s = String::from_utf16_lossy(&buf[..n.min(buf.len())]);
        Some(s)
    }
}

fn single_instance() -> bool {
    unsafe {
        match CreateMutexW(None, false, w!("RimeVoiceOverlaySingleton")) {
            Ok(h) => {
                let exists = GetLastError() == ERROR_ALREADY_EXISTS;
                // 句柄必须活到进程结束，否则互斥体一关，锁就没了
                std::mem::forget(h);
                !exists
            }
            Err(_) => true,
        }
    }
}

fn pid_alive(pid: u32) -> bool {
    unsafe {
        match OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) {
            Ok(h) => {
                let _ = CloseHandle(h);
                true
            }
            Err(_) => false,
        }
    }
}

fn hotkey_recording_active() -> bool {
    if let Some(v) = cfg::get("hotkey_recorder_pid") {
        if let Ok(pid) = v.trim().parse::<u32>() {
            if pid_alive(pid) {
                return true;
            }
        }
    }
    false
}

fn read_hotkey_spec() -> Result<Vec<u32>, String> {
    let raw = cfg::hotkey_raw();
    match raw {
        Some(v) if !v.trim().is_empty() => hotkey::parse_hotkey(v.trim()),
        _ => hotkey::parse_hotkey(hotkey::DEFAULT_HOTKEY),
    }
}

fn mic_list_path() -> PathBuf {
    cfg::rime_dir().join("mic-devices.txt")
}
fn mic_list_request() -> PathBuf {
    cfg::rime_dir().join("mic-devices.refresh")
}

fn write_mic_list() {
    let mut lines: Vec<String> = vec!["default|系统默认设备（跟随 Windows）".to_string()];
    for d in audio::list_devices() {
        lines.push(format!("{}|{}", d.index, d.name.replace('|', "/")));
    }
    let body = lines.join("\n") + "\n";
    match std::fs::write(mic_list_path(), body) {
        Ok(_) => log!("mic list written: {} devices", lines.len() - 1),
        Err(e) => log!("mic list write failed: {:?}", e),
    }
}

// ---- 焦点 ----
fn focus_ok(ctl: &Ctl) -> bool {
    let t = ctl.target_hwnd.load(Ordering::SeqCst);
    if t == 0 {
        return true;
    }
    inject::foreground() == t
}

fn verdict_name(v: inject::Verdict) -> &'static str {
    match v {
        inject::Verdict::Edit => "edit",
        inject::Verdict::NonEdit => "nonedit",
        inject::Verdict::Unknown => "unknown",
    }
}

// ---- 显示/提示 ----
fn show(sh: &Shared) {
    uisend(sh, ui::Cmd::Show { text: None });
}
fn hide(sh: &Shared) {
    uisend(sh, ui::Cmd::SetText(None));
    uisend(sh, ui::Cmd::Hide);
}

fn toast(sh: &Shared, ctl: &Ctl, eng: &mut Engine, text: &str) {
    set_st(ctl, DONE);
    uisend(sh, ui::Cmd::SetVis(ui::Vis::Copy));
    uisend(sh, ui::Cmd::SetText(Some(text.to_string())));
    show(sh);
    log!("toast: {}", text);
    eng.done_at = Some(Instant::now() + Duration::from_millis(ui::toast_ms(text.chars().count(), None)));
}

fn check_feedback(sh: &Shared, ctl: &Ctl, eng: &mut Engine) {
    set_st(ctl, DONE);
    uisend(sh, ui::Cmd::SetVis(ui::Vis::Check));
    uisend(sh, ui::Cmd::SetText(None));
    show(sh);
    log!("toast: check");
    eng.done_at = Some(Instant::now() + Duration::from_millis(TOAST_MS));
}

fn finish_done(sh: &Shared, ctl: &Ctl, eng: &mut Engine) {
    if st(ctl) == DONE {
        set_st(ctl, HIDDEN);
        hide(sh);
        if eng.pending_start {
            eng.pending_start = false;
            eng.pending_at = Some(Instant::now() + Duration::from_millis(150));
        }
    }
}

/// 出错态：橙色 ！ + 感叹号右边写出原因（和「已复制」共用同一条胶囊提示路径）。
fn fail(sh: &Shared, ctl: &Ctl, eng: &mut Engine, text: &str) {
    set_st(ctl, DONE);
    uisend(sh, ui::Cmd::SetVis(ui::Vis::Bang));
    uisend(sh, ui::Cmd::SetText(Some(text.to_string())));
    show(sh);
    log!("error toast: {}", text);
    // 出错文案比「已复制」更需要读：最少留 3.2s，长句子按 toast_ms 上限 5s
    let ms = ui::toast_ms(text.chars().count(), None).max(3200);
    eng.done_at = Some(Instant::now() + Duration::from_millis(ms));
}

fn capture_failed(sh: &Shared, ctl: &Ctl, eng: &mut Engine, why: &str) {
    ctl.stream_halt.store(true, Ordering::SeqCst);
    fail(sh, ctl, eng, &format!("音频采集失败：{why}"));
}

// ---- 录音开始/结束/中止 ----
fn start_rec(sh: &Arc<Shared>, ctl: &Arc<Ctl>, eng: &mut Engine) {
    ctl.stream_halt.store(false, Ordering::SeqCst);
    let gen = ctl.rec_gen.fetch_add(1, Ordering::SeqCst) + 1;
    if let Ok(mut e) = ctl.emitted.lock() {
        e.clear();
    }
    ctl.copy_only.store(false, Ordering::SeqCst);
    if let Ok(mut f) = ctl.frames.lock() {
        *f = None;
    }
    let cfgv = asr::load_cfg();
    let action = voice_action();
    let source = cfg::get("meeting_source").unwrap_or_default();
    uisend(sh, ui::Cmd::SetText(None));

    let fg = inject::foreground();
    ctl.target_hwnd.store(fg, Ordering::SeqCst);
    let facts = inject::focus_facts();
    let copy = inject::wants_copy(facts.verdict, facts.uia_ok);
    ctl.copy_only.store(copy, Ordering::SeqCst);
    log!(
        "focus target={} fg={} focus={} caret={} uia={} ct={} name={:?} -> {}",
        verdict_name(facts.verdict),
        if facts.fg_cls.is_empty() { "?" } else { facts.fg_cls.as_str() },
        if facts.focus_cls.is_empty() { "-" } else { facts.focus_cls.as_str() },
        facts.caret,
        if facts.uia_ok { "on" } else { "off" },
        if facts.uia_ct.is_empty() { "-" } else { facts.uia_ct.as_str() },
        facts.uia_name,
        if copy { "copy only" } else { "inject" }
    );

    let spec = cfg::get("asr_input_device").unwrap_or_default().trim().to_string();
    let (buf, handle) = match audio::start_capture(&spec, &action, &source) {
        Ok(v) => v,
        Err(e) => {
            capture_failed(sh, ctl, eng, &e);
            return;
        }
    };
    eng.rec_start = Some(Instant::now());
    eng.session = Some((cfgv.clone(), action.clone()));

    let arc = Arc::new(Mutex::new(buf));
    if let Ok(mut f) = ctl.frames.lock() {
        *f = Some(arc.clone());
    }
    eng.handle = Some(handle);
    set_st(ctl, REC);
    uisend(sh, ui::Cmd::SetVis(ui::Vis::Rec));
    show(sh);
    log!("record start (action={})", action);
    if action == "transcribe" && !asr::is_cloud(&cfgv) && !copy {
        let ctl2 = ctl.clone();
        std::thread::spawn(move || stream_thread(ctl2, gen, arc, cfgv));
    }
}

fn stop_rec(sh: &Arc<Shared>, ctl: &Arc<Ctl>, eng: &mut Engine) {
    let dur = eng.rec_start.map(|t| t.elapsed().as_secs_f64()).unwrap_or(0.0);
    ctl.stream_halt.store(true, Ordering::SeqCst);
    let Some((cfgv, action)) = eng.session.take() else { return; };
    if let Some(h) = eng.handle.take() {
        let interrupted = h.interrupted();
        h.stop();
        if interrupted {
            abort_rec(sh, ctl, eng, "audio device disconnected");
            capture_failed(sh, ctl, eng, "设备已断开，请检查音源");
            return;
        }
    }
    if dur < TAP_MIN {
        log!("record discarded (too short: {:.2}s)", dur);
        if let Ok(mut f) = ctl.frames.lock() {
            *f = None;
        }
        set_st(ctl, HIDDEN);
        hide(sh);
        return;
    }
    set_st(ctl, PROC);
    uisend(sh, ui::Cmd::SetVis(ui::Vis::Proc));
    let chunks = ctl
        .frames
        .lock()
        .ok()
        .and_then(|f| f.as_ref().map(|a| a.lock().map(|b| b.len() / 4000).unwrap_or(0)))
        .unwrap_or(0);
    log!("record stop, {:.2}s, {} chunks", dur, chunks);
    let gen = ctl.rec_gen.load(Ordering::SeqCst);
    let sh2 = sh.clone();
    let ctl2 = ctl.clone();
    let frames = ctl.frames.lock().ok().and_then(|mut slot| slot.take());
    let samples = frames.and_then(|f| f.lock().ok().map(|b| b.samples())).unwrap_or_default();
    if samples.is_empty() {
        fail(sh, ctl, eng, "未收到音频，请检查所选音源");
        return;
    }
    std::thread::spawn(move || recognize_thread(sh2, ctl2, gen, cfgv, action, samples));
}

fn abort_rec(sh: &Arc<Shared>, ctl: &Arc<Ctl>, eng: &mut Engine, why: &str) {
    eng.session = None;
    ctl.stream_halt.store(true, Ordering::SeqCst);
    let emitted = ctl.emitted.lock().map(|mut e| std::mem::take(&mut *e)).unwrap_or_default();
    if let Some(h) = eng.handle.take() {
        h.stop();
    }
    if let Ok(mut f) = ctl.frames.lock() {
        *f = None;
    }
    log!("record aborted {}", why);
    if !emitted.is_empty() && !ctl.no_send {
        let ctl2 = ctl.clone();
        std::thread::spawn(move || retract_thread(ctl2, emitted));
    }
    if st(ctl) == REC {
        set_st(ctl, HIDDEN);
        hide(sh);
    }
}

fn retract_thread(ctl: Arc<Ctl>, emitted: String) {
    if !inject::wait_modifiers_up(ABORT_RETRACT_WAIT) {
        log!("retract skipped: modifiers still held");
        return;
    }
    if !focus_ok(&ctl) {
        log!("retract skipped: focus changed (text left in place)");
        return;
    }
    let n = emitted.chars().count();
    if inject::send_backspaces(n, None) {
        log!("retracted {} streamed chars", n);
    }
}

// ---- 流式识别（按住期间边识别边注入）----
fn stream_thread(ctl: Arc<Ctl>, gen: u64, frames: Arc<Mutex<audio::AudioBuf>>, cfgv: asr::AsrCfg) {
    let mut last_bytes: usize = 0;
    let mut last_run = Instant::now() - Duration::from_secs(10);
    let mut prev = String::new();
    loop {
        std::thread::sleep(Duration::from_millis(50));
        if ctl.stream_halt.load(Ordering::SeqCst) || gen != ctl.rec_gen.load(Ordering::SeqCst) {
            return;
        }
        let bytes = match frames.lock() {
            Ok(b) => b.bytes(),
            Err(_) => return,
        };
        if bytes == last_bytes {
            continue;
        }
        let audio_len = bytes as f32 / (16000.0 * 2.0);
        if audio_len < STREAM_MIN_AUDIO {
            continue;
        }
        let interval = STREAM_INTERVAL_MAX.min(STREAM_INTERVAL.max(audio_len as f64 * STREAM_TAIL_RATIO));
        if last_run.elapsed().as_secs_f64() < interval {
            continue;
        }
        last_run = Instant::now();
        last_bytes = bytes;
        let samples = match frames.lock() {
            Ok(b) => b.samples(),
            Err(_) => return,
        };
        let wav = asr::wav_bytes(&samples);
        let partial = asr::transcribe(&cfgv, &wav);
        if ctl.stream_halt.load(Ordering::SeqCst) || gen != ctl.rec_gen.load(Ordering::SeqCst) {
            return;
        }
        let partial = match partial {
            Some(p) => p,
            None => {
                log!("stream: asr failed, streaming stops");
                return;
            }
        };
        let emitted = ctl.emitted.lock().map(|e| e.clone()).unwrap_or_default();
        let (delta, mode) = inject::stream_round(&prev, &partial, &emitted);
        prev = partial;
        if mode == "deferred" {
            log!(
                "stream revise deferred (emitted={}, partial={})",
                emitted.chars().count(),
                prev.chars().count()
            );
            continue;
        }
        if mode == "forward" {
            log!("stream revise forward +{} chars (mid part fixed at release)", delta.chars().count());
        }
        if delta.chars().count() < STREAM_MIN_DELTA {
            continue;
        }
        if inject::foreground() != ctl.target_hwnd.load(Ordering::SeqCst) {
            log!("stream stop: focus changed");
            ctl.stream_halt.store(true, Ordering::SeqCst);
            return;
        }
        if !ctl.no_send {
            inject::send_text(&delta);
        }
        let total = if let Ok(mut e) = ctl.emitted.lock() {
            e.push_str(&delta);
            e.chars().count()
        } else {
            0
        };
        log!("stream +{} chars (total {})", delta.chars().count(), total);
    }
}

fn emit_cloud_partial(ctl: &Ctl, text: &str, gen: u64) -> bool {
    {
        let e = match ctl.emitted.lock() {
            Ok(e) => e,
            Err(_) => return false,
        };
        if gen != ctl.rec_gen.load(Ordering::SeqCst) || st(ctl) != PROC {
            return false;
        }
        if ctl.copy_only.load(Ordering::SeqCst) || !text.starts_with(&*e) {
            return true;
        }
    }
    let emitted_len = ctl.emitted.lock().map(|e| e.chars().count()).unwrap_or(0);
    let delta: String = text.chars().skip(emitted_len).collect();
    if delta.is_empty() {
        return true;
    }
    if !ctl.no_send && !inject::wait_modifiers_up(MOD_RELEASE_WAIT) {
        log!("cloud stream stopped: modifiers still held");
        return false;
    }
    if gen != ctl.rec_gen.load(Ordering::SeqCst) || st(ctl) != PROC || !focus_ok(ctl) {
        log!("cloud stream stopped: recording or focus changed");
        return false;
    }
    if !ctl.no_send && !inject::send_text(&delta) {
        ctl.copy_only.store(true, Ordering::SeqCst);
        log!("cloud stream send failed -> final clipboard fallback");
        return true;
    }
    if let Ok(mut e) = ctl.emitted.lock() {
        e.push_str(&delta);
    }
    log!("cloud stream +{} chars", delta.chars().count());
    true
}

fn retract_guard(ctl: &Ctl, text: &str, trim: usize, insert: String) -> String {
    if ctl.no_send {
        return text.to_string();
    }
    if !inject::wait_modifiers_up(MOD_RELEASE_WAIT) {
        log!("reconcile timeout: keep streamed text, append nothing");
        return String::new();
    }
    if !focus_ok(ctl) {
        log!("reconcile retract skipped: focus changed (text left in place)");
        return String::new();
    }
    let secs = cfg::reconcile_secs() as f64;
    let t0 = Instant::now();
    if !inject::send_backspaces(trim, Some(secs)) {
        log!("reconcile retract failed: append nothing");
        return String::new();
    }
    log!(
        "reconcile: removed {} chars in {:.0}ms (budget {:.1}s)",
        trim,
        t0.elapsed().as_secs_f64() * 1000.0,
        secs
    );
    insert
}

fn reconcile(ctl: &Ctl, text: &str) -> String {
    let emitted = ctl.emitted.lock().map(|mut e| std::mem::take(&mut *e)).unwrap_or_default();
    match inject::reconcile_plan(text, &emitted) {
        inject::Plan::None(s) => s,
        inject::Plan::Keep(s) => {
            log!(
                "reconcile: keep {}, tail +{}",
                emitted.chars().count(),
                s.chars().count()
            );
            s
        }
        inject::Plan::KeepAll => String::new(),
        inject::Plan::Trim { trim, insert } => {
            log!(
                "reconcile: trim (emitted={}, final={}, del={}, ins={})",
                emitted.chars().count(),
                text.chars().count(),
                trim,
                insert.chars().count()
            );
            retract_guard(ctl, text, trim, insert)
        }
        inject::Plan::Rewrite { trim, insert } => {
            log!(
                "reconcile: rewrite (emitted={}, final={})",
                emitted.chars().count(),
                text.chars().count()
            );
            retract_guard(ctl, text, trim, insert)
        }
    }
}

// ---- 语音动作（Voxt）分流：只在非默认 transcribe 时启用 ----
struct VoiceFlow {
    final_text: String,
    no_inject: bool,
    post_enter: bool,
    error: String,
}

fn normalize_action(raw: &str) -> String {
    let a = raw.trim().to_ascii_lowercase();
    match a.as_str() {
        "transcribe_ai" => "transcribe_clean".to_string(),
        "transcribe_clean" | "translate" | "rewrite" | "note" | "meeting" => a,
        _ => "transcribe".to_string(),
    }
}

fn voice_action() -> String {
    normalize_action(&cfg::get("voice_action").unwrap_or_default())
}

fn build_voice_prompt(action: &str, app_path: &str) -> (String, Option<String>) {
    let mut lines: Vec<String> = Vec::new();
    let extra = cfg::get("llm_prompt").unwrap_or_default().trim().to_string();
    match action {
        "transcribe_clean" => lines.push(if extra.is_empty() {
            "只修正错别字和标点，保持原意语言，不增删事实，直接输出文本".to_string()
        } else {
            extra.clone()
        }),
        "translate" => {
            let target = cfg::get("llm_translate_target").unwrap_or_default();
            let target = if target.trim().is_empty() {
                "简体中文".to_string()
            } else {
                target.trim().to_string()
            };
            lines.push(format!("把用户输入翻译成{}，只输出译文，不解释。", target));
            if !extra.is_empty() {
                lines.push(extra.clone());
            }
        }
        "rewrite" => lines.push(if extra.is_empty() {
            "改写下面文本，使表达更清晰流畅，保持原意和事实，直接输出改写结果".to_string()
        } else {
            extra.clone()
        }),
        "note" => lines.push(if extra.is_empty() {
            "把下面内容整理成简洁笔记，保留事实要点，直接输出 Markdown 条目".to_string()
        } else {
            extra.clone()
        }),
        "meeting" => lines.push(if extra.is_empty() {
            "把下面内容整理成会议记录，包含议题、结论、待办；只输出记录正文".to_string()
        } else {
            extra.clone()
        }),
        _ => {}
    }
    let dict = app_rules::dict_constraints();
    if !dict.is_empty() {
        lines.push("术语约束：".to_string());
        lines.push(dict);
    }
    let rule = app_rules::active_rule(app_path);
    let rule_key = rule
        .as_ref()
        .map(|r| r.post_insert_key.clone())
        .filter(|k| !k.is_empty());
    if let Some(r) = rule {
        lines.push("当前应用提示词：".to_string());
        lines.push(r.prompt);
    }
    (lines.join("\n"), rule_key)
}

fn record_failure_history(action: &str, backend: &str, raw: &str, err: &str) {
    if !cfg::get_flag("history_enabled", true) {
        return;
    }
    let app = app_rules::foreground_exe_path();
    let ts = store::timestamp_now();
    let _ = store::append_history(&store::HistoryEntry {
        timestamp: &ts,
        action,
        backend,
        app: &app,
        raw,
        final_text: "",
        error: err,
        retry_of: "",
        audio_kept: false,
    });
}

fn apply_voice_action(raw_asr: &str, action: &str, backend: &str, wav: &[u8]) -> VoiceFlow {
    let app = app_rules::foreground_exe_path();
    let (prompt, rule_key) = build_voice_prompt(action, &app);
    let mut source = raw_asr.to_string();
    let mode = cfg::get("selection_mode").unwrap_or_default().trim().to_ascii_lowercase();
    if matches!(action, "translate" | "rewrite" | "note" | "meeting") && mode == "selection_first" {
        match selection::read_selection_text() {
            Some(sel) => source = selection::choose_text(&sel, raw_asr),
            None => log!("selection empty -> use ASR text"),
        }
    }

    let mut error = String::new();
    let mut final_text = source.clone();
    if cfg::get_flag("llm_enabled", false) {
        match llm::complete(&prompt, &source) {
            Ok(v) => {
                final_text = if v.trim().is_empty() { source.clone() } else { v };
            }
            Err(e) => {
                error = format!("LLM failed: {}", e);
                log!("{}", error);
            }
        }
    } else {
        error = "LLM disabled".to_string();
        log!("llm disabled: keep original text for action {}", action);
    }

    let no_inject = action == "note" || action == "meeting";
    if no_inject {
        let record_text = if error.is_empty() {
            final_text.clone()
        } else {
            format!("> 处理提示：{}\n\n{}", error, final_text)
        };
        if action == "note" {
            if let Err(e) = store::append_note(&record_text) {
                log!("note write failed: {}", e);
            }
        } else if let Err(e) = store::append_meeting(&record_text) {
            log!("meeting write failed: {}", e);
        }
    }

    if cfg::get_flag("history_enabled", true) {
        let ts = store::timestamp_now();
        let audio_kept = store::maybe_keep_audio(wav);
        let _ = store::append_history(&store::HistoryEntry {
            timestamp: &ts,
            action,
            backend,
            app: &app,
            raw: &source,
            final_text: &final_text,
            error: &error,
            retry_of: "",
            audio_kept,
        });
    }

    let post_key = rule_key.unwrap_or_else(|| {
        cfg::get("post_insert_key").unwrap_or_default().trim().to_ascii_lowercase()
    });
    VoiceFlow {
        final_text,
        no_inject,
        post_enter: !no_inject && post_key == "enter",
        error,
    }
}

fn recognize_thread(sh: Arc<Shared>, ctl: Arc<Ctl>, gen: u64, cfgv: asr::AsrCfg, action: String, samples: Vec<i16>) {
    let wav = asr::wav_bytes(&samples);
    let cloud = asr::is_cloud(&cfgv);
    let copy_only = ctl.copy_only.load(Ordering::SeqCst);
    let text: Option<String>;
    let backend = if cloud { "cloud-asr" } else { "qwen3-asr" }.to_string();
    let mut stream_stopped = false;
    let _ = asr::take_err(); // 本轮失败原因只认这一轮记下的

    if cloud && !copy_only && action == "transcribe" {
        let stopped = std::sync::Arc::new(AtomicBool::new(false));
        let stopped2 = stopped.clone();
        let ctl2 = ctl.clone();
        text = asr::transcribe_stream(&cfgv, &wav, &mut |p: &str| {
            if emit_cloud_partial(&ctl2, p, gen) {
                true
            } else {
                stopped2.store(true, Ordering::SeqCst);
                false
            }
        });
        stream_stopped = stopped.load(Ordering::SeqCst);
    } else {
        text = asr::transcribe(&cfgv, &wav);
    }

    // 失败原因先取出来：下面两条收尾分支（流被中断 / 正常收尾）都要用它
    let mut err = String::new();
    if text.is_none() {
        let why = asr::take_err();
        log!(
            "recognize failed ({})",
            if why.is_empty() { "no reason recorded" } else { why.as_str() }
        );
        err = if why.is_empty() {
            "识别失败：服务无响应".to_string()
        } else {
            format!("识别失败：{}", why)
        };
        record_failure_history(&action, &backend, "", &err);
    }

    if gen != ctl.rec_gen.load(Ordering::SeqCst) || st(&ctl) != PROC { return; }
    if cloud {
        if !stream_stopped && !ctl.copy_only.load(Ordering::SeqCst) && !focus_ok(&ctl) {
            stream_stopped = true;
        }
    }
    if stream_stopped {
        if gen != ctl.rec_gen.load(Ordering::SeqCst) || st(&ctl) != PROC {
            return;
        }
        let partial = text.clone().unwrap_or_default();
        let stop_err = if err.is_empty() { "stream interrupted".to_string() } else { err.clone() };
        record_failure_history(&action, &backend, &partial, &stop_err);
        if let Ok(mut e) = ctl.emitted.lock() {
            e.clear();
        }
        let _ = sh.tx.send(Msg::Result(Res {
            display: text.unwrap_or_default(),
            send: String::new(),
            kept: 0,
            copy: false,
            cloud_gen: None,
            error: err.clone(),
            post_enter: false,
        }));
        return;
    }

    let text = text.unwrap_or_default();
    if !backend.is_empty() {
        log!("backend={} chars={}", backend, text.chars().count());
    }
    let flow = if action != "transcribe" && !text.is_empty() {
        Some(apply_voice_action(&text, &action, &backend, &wav))
    } else {
        None
    };
    if let Some(f) = flow.as_ref() {
        if !f.error.is_empty() {
            if !err.is_empty() {
                err.push_str("; ");
            }
            err.push_str(&f.error);
        }
    }
    let final_text = flow.as_ref().map(|f| f.final_text.clone()).unwrap_or_else(|| text.clone());
    let no_inject = flow.as_ref().map(|f| f.no_inject).unwrap_or(false);
    let post_enter = flow.as_ref().map(|f| f.post_enter).unwrap_or(false);
    if ctl.copy_only.load(Ordering::SeqCst) {
        let copied = !final_text.is_empty() && !ctl.no_send && !no_inject && inject::set_clipboard_text(&final_text);
        log!("clipboard fallback: {} chars, copied={}", final_text.chars().count(), copied);
        let _ = sh.tx.send(Msg::Result(Res {
            display: final_text,
            send: String::new(),
            kept: 0,
            copy: copied,
            cloud_gen: None,
            error: err.clone(),
            post_enter: false,
        }));
        return;
    }
    let had_streamed = ctl.emitted.lock().map(|e| !e.is_empty()).unwrap_or(false);
    if text.is_empty() && had_streamed {
        let kept = ctl.emitted.lock().map(|e| e.chars().count()).unwrap_or(0);
        let _ = sh.tx.send(Msg::Result(Res {
            display: String::new(),
            send: String::new(),
            kept,
            copy: false,
            cloud_gen: None,
            error: String::new(),
            post_enter: false,
        }));
        return;
    }
    let send_part = if no_inject {
        String::new()
    } else if !final_text.is_empty() || had_streamed {
        reconcile(&ctl, &final_text)
    } else {
        final_text.clone()
    };
    if !send_part.is_empty() && !ctl.no_send && !inject::wait_modifiers_up(MOD_RELEASE_WAIT) {
        log!("modifiers still held after {:.1}s, send anyway", MOD_RELEASE_WAIT);
    }
    let _ = sh.tx.send(Msg::Result(Res {
        display: final_text,
        send: send_part,
        kept: 0,
        copy: false,
        cloud_gen: if cloud { Some(gen) } else { None },
        error: err,
        post_enter,
    }));
}

// ---- 结果上屏 ----
fn on_result(sh: &Arc<Shared>, ctl: &Arc<Ctl>, eng: &mut Engine, mut res: Res) {
    if let Some(g) = res.cloud_gen {
        if g != ctl.rec_gen.load(Ordering::SeqCst) || st(ctl) != PROC {
            return;
        }
        if !focus_ok(ctl) {
            res.send.clear();
        }
    }
    let ok = if res.kept > 0 {
        log!("result: (empty final, {} streamed chars kept)", res.kept);
        true
    } else if !res.display.is_empty() {
        log!("result: {}", res.display);
        true
    } else {
        log!("result: (empty)");
        false
    };
    let mut copied = res.copy;
    if !res.send.is_empty() && !ctl.no_send {
        if !inject::send_text(&res.send) {
            copied = !res.display.is_empty() && inject::set_clipboard_text(&res.display);
            log!("send failed -> clipboard fallback: copied={}", copied);
        } else if res.post_enter {
            let _ = inject::send_return_key();
        }
    }
    if st(ctl) == REC {
        return;
    }
    if copied {
        toast(sh, ctl, eng, TOAST_TEXT);
        return;
    }
    if ok {
        check_feedback(sh, ctl, eng);
        return;
    }
    // 没识别到 / 识别失败：把原因写在感叹号右边（没有原因就兜底一句）
    let msg = if res.error.is_empty() {
        "没听清，再说一次"
    } else {
        res.error.as_str()
    };
    fail(sh, ctl, eng, msg);
}

fn on_chord(sh: &Arc<Shared>, ctl: &Arc<Ctl>, eng: &mut Engine, ev: hotkey::ChordEvent) {
    match ev {
        hotkey::ChordEvent::Start => {
            let s = st(ctl);
            if s == HIDDEN || s == DONE {
                if s == DONE {
                    log!("toast dismissed by new recording");
                }
                set_st(ctl, HIDDEN);
                hide(sh);
                start_rec(sh, ctl, eng);
            } else if s == PROC {
                eng.pending_start = true;
                log!("chord start queued (busy)");
            }
        }
        hotkey::ChordEvent::Stop => {
            if st(ctl) == REC {
                stop_rec(sh, ctl, eng);
            }
        }
        hotkey::ChordEvent::Abort(why) => {
            // Python 在检测到第三键时总是先打这一行，只有录音中才真的中止
            log!("{}", why);
            if st(ctl) == REC {
                abort_rec(sh, ctl, eng, "(third key)");
            }
        }
    }
}

fn on_toggle(sh: &Arc<Shared>, ctl: &Arc<Ctl>, eng: &mut Engine) {
    let s = st(ctl);
    if s == HIDDEN || s == DONE {
        if s == DONE {
            set_st(ctl, HIDDEN);
            hide(sh);
        }
        start_rec(sh, ctl, eng);
    } else if s == REC {
        stop_rec(sh, ctl, eng);
    }
}

// ---- 热键轮询线程 ----
fn poll_thread(sh: Arc<Shared>, mut det: hotkey::HotkeyPoller) {
    log!("keyboard poller started ({}ms, no hook) hotkey={}", POLL_MS, det.label());
    let mut next_cfg = Instant::now() + Duration::from_millis(CFG_POLL_S as u64);
    let mut suspended = false;
    let mut mtime = cfg::settings_mtime();
    loop {
        if sh.stop.load(Ordering::SeqCst) {
            break;
        }
        let now = Instant::now();
        if now >= next_cfg {
            next_cfg = now + Duration::from_millis(CFG_POLL_S as u64);
            // 设备清单请求
            let req = mic_list_request();
            if req.is_file() {
                let _ = std::fs::remove_file(&req);
                write_mic_list();
            }
            // 配置热更新
            let m = cfg::settings_mtime();
            if m != mtime {
                mtime = m;
                let spec = read_hotkey_spec();
                if spec.is_err() {
                    if let Err(err) = &spec {
                        log!("hotkey config invalid ({}), use default", err);
                    }
                }
                let old = det.keys().to_vec();
                det.set_keys(spec);
                if det.keys() != old.as_slice() {
                    log!("hotkey reloaded -> {}", det.label());
                }
            }
            // 录制暂停
            let rec = hotkey_recording_active();
            if rec != suspended {
                suspended = rec;
                det.set_paused(rec);
                log!(
                    "hotkey poller {} (settings window recording)",
                    if rec { "paused" } else { "resumed" }
                );
            }
        }
        if !suspended {
            if let Some(ev) = det.poll() {
                let _ = sh.tx.send(Msg::Chord(ev));
            }
        }
        std::thread::sleep(Duration::from_millis(POLL_MS));
    }
    log!("keyboard poller stopped");
}

// ---- CLI 辅助命令 ----
fn cmd_selftest() -> i32 {
    let ok = inject::selftest();
    if ok {
        log::out("selftest -> OK".to_string());
        0
    } else {
        log::out("selftest -> FAILED".to_string());
        1
    }
}

fn cmd_probe_focus() -> i32 {
    for l in inject::probe_focus_lines() {
        log::out(l);
    }
    0
}

fn cmd_copy_text(text: &str) -> i32 {
    let ok = inject::set_clipboard_text(text);
    let back = inject::get_clipboard_text();
    log::out(format!("source          -> {:?}", text));
    log::out(format!("set_clipboard_text -> {}", ok));
    log::out(format!("read back       -> {:?}", back));
    let good = ok && back == text;
    log::out(format!(
        "result          -> {}",
        if good { "OK (clipboard ok)" } else { "FAILED" }
    ));
    if good {
        0
    } else {
        1
    }
}

fn log_asr_backend() {
    let cfgv = asr::load_cfg();
    if asr::is_cloud(&cfgv) {
        log!(
            "asr backend=cloud url={} model={}",
            cfgv.cloud_url,
            if cfgv.cloud_model.is_empty() { "(empty)" } else { cfgv.cloud_model.as_str() }
        );
    } else {
        log!("asr backend=local");
    }
}

fn cmd_retry_last() -> i32 {
    let last = match store::read_last() {
        Ok(Some(v)) => v,
        Ok(None) => {
            log::out("retry-last: 没有历史记录可重试".to_string());
            return 1;
        }
        Err(e) => {
            log::out(format!("retry-last: 读取历史失败: {}", e));
            return 1;
        }
    };
    let action = normalize_action(&last.action);
    if action == "transcribe" {
        log::out("retry-last: 该历史动作不含 LLM 提示词，无法重试".to_string());
        return 1;
    }
    if !cfg::get_flag("llm_enabled", false) {
        log::out("retry-last: llm_enabled=0，无法重试".to_string());
        return 1;
    }
    let (prompt, _) = build_voice_prompt(&action, &last.app);
    let ts = store::timestamp_now();
    match llm::complete(&prompt, &last.raw) {
        Ok(final_text) => {
            let copied = inject::set_clipboard_text(&final_text);
            let _ = store::append_history(&store::HistoryEntry {
                timestamp: &ts,
                action: &action,
                backend: "retry",
                app: &last.app,
                raw: &last.raw,
                final_text: &final_text,
                error: "",
                retry_of: &last.timestamp,
                audio_kept: false,
            });
            if copied {
                log::out(format!("retry-last: 已复制 {} 字到剪贴板", final_text.chars().count()));
                0
            } else {
                log::out("retry-last: LLM 成功，但剪贴板写入失败".to_string());
                1
            }
        }
        Err(e) => {
            log::out(format!("retry-last: LLM 失败: {}", e));
            let _ = store::append_history(&store::HistoryEntry {
                timestamp: &ts,
                action: &action,
                backend: "retry",
                app: &last.app,
                raw: &last.raw,
                final_text: "",
                error: &format!("retry failed: {}", e),
                retry_of: &last.timestamp,
                audio_kept: false,
            });
            1
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let app_dir = exe_dir();
    log::init(app_dir.join("voice-overlay.log"));

    if args.first().map(|s| s.as_str()) == Some("--selftest") {
        std::process::exit(cmd_selftest());
    }
    if args.first().map(|s| s.as_str()) == Some("--probe-focus") {
        std::process::exit(cmd_probe_focus());
    }
    if args.first().map(|s| s.as_str()) == Some("--copy-text") {
        let t = args.get(1).cloned().unwrap_or_else(|| TOAST_TEXT.to_string());
        std::process::exit(cmd_copy_text(&t));
    }

    // --rime <dir> 显式指定用户目录
    if let Some(i) = args.iter().position(|a| a == "--rime") {
        if let Some(p) = args.get(i + 1) {
            cfg::set_rime_dir(PathBuf::from(p));
        }
    } else {
        cfg::set_rime_dir(resolve_rime_dir());
    }

    if args.iter().any(|a| a == "--retry-last") {
        std::process::exit(cmd_retry_last());
    }

    let simulate = args.first().map(|s| s == "--simulate").unwrap_or(false);
    let opaque = args.first().map(|s| s == "--debug-opaque").unwrap_or(false);
    let canvas = args.iter().any(|a| a == "--canvas");
    let toast_text: Option<String> = if let Some(i) = args.iter().position(|a| a == "--toast") {
        match args.get(i + 1) {
            Some(v) if !v.starts_with('-') => Some(v.clone()),
            _ => Some(TOAST_TEXT.to_string()),
        }
    } else {
        None
    };
    // --fail 是「只弹一条出错提示」的短命进程：和真机上那条路径完全一致
    // （橙色 ！ + 右边写原因），用来肉眼验收错误文案的排版。
    let fail_text: Option<String> = if let Some(i) = args.iter().position(|a| a == "--fail") {
        match args.get(i + 1) {
            Some(v) if !v.starts_with('-') => Some(v.clone()),
            _ => Some("麦克风打不开：设备被占用".to_string()),
        }
    } else {
        None
    };
    let no_send = simulate || opaque || toast_text.is_some() || fail_text.is_some();

    if !no_send && !single_instance() {
        log!("another instance running, exit");
        std::process::exit(0);
    }

    log_asr_backend();
    log!("focus module: ok");
    log!("uia module: ok");

    let (tx, rx) = mpsc::channel::<Msg>();
    let (ctx, crx) = mpsc::channel::<()>();
    let (rtx, rrx) = mpsc::channel::<()>();
    let ui = ui::start(ui::UiOpts {
        force_canvas: canvas,
        debug_opaque: opaque,
        on_click: ctx,
        ready: rtx,
    });
    let _ = rrx.recv_timeout(Duration::from_secs(5));

    let sh = Arc::new(Shared {
        tx,
        ui: Mutex::new(ui),
        stop: AtomicBool::new(false),
    });
    let ctl = Arc::new(Ctl {
        state: AtomicU8::new(HIDDEN),
        emitted: Mutex::new(String::new()),
        stream_halt: AtomicBool::new(false),
        rec_gen: AtomicU64::new(0),
        copy_only: AtomicBool::new(false),
        target_hwnd: AtomicIsize::new(0),
        frames: Mutex::new(None),
        no_send,
    });

    let mut det = hotkey::HotkeyPoller::new(read_hotkey_spec());
    log!("hotkey={}", det.label());

    // 启动即写设备清单，顺手清残留刷新请求
    let _ = std::fs::remove_file(mic_list_request());
    std::thread::spawn(write_mic_list);

    {
        let sh2 = sh.clone();
        std::thread::spawn(move || poll_thread(sh2, det));
    }

    // 模拟/调试短命行为
    if simulate {
        let tx2 = sh.tx.clone();
        std::thread::spawn(move || {
            // 400ms 全按下 -> 5400ms 松开 -> 9500ms 销毁（与 Python 一致）
            std::thread::sleep(Duration::from_millis(400));
            let _ = tx2.send(Msg::Chord(hotkey::ChordEvent::Start));
            std::thread::sleep(Duration::from_millis(5000));
            let _ = tx2.send(Msg::Chord(hotkey::ChordEvent::Stop));
            std::thread::sleep(Duration::from_millis(4100));
            let _ = tx2.send(Msg::Quit);
        });
    } else if opaque {
        let tx2 = sh.tx.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(300));
            let _ = tx2.send(Msg::Toggle);
            std::thread::sleep(Duration::from_millis(7700));
            let _ = tx2.send(Msg::Quit);
        });
    } else if let Some(t) = toast_text.clone() {
        let tx2 = sh.tx.clone();
        let ms = ui::toast_ms(t.chars().count(), None);
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(300));
            let _ = tx2.send(Msg::Toast(t));
            std::thread::sleep(Duration::from_millis(300 + ms + 1000));
            let _ = tx2.send(Msg::Quit);
        });
    } else if let Some(t) = fail_text.clone() {
        let tx2 = sh.tx.clone();
        let ms = ui::toast_ms(t.chars().count(), None);
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(300));
            let _ = tx2.send(Msg::Fail(t));
            std::thread::sleep(Duration::from_millis(300 + ms + 1000));
            let _ = tx2.send(Msg::Quit);
        });
    }

    if simulate {
        log!("overlay started (simulate)");
    } else if toast_text.is_some() {
        log!("overlay started (toast)");
    } else if fail_text.is_some() {
        log!("overlay started (fail)");
    } else {
        log!("overlay started");
    }

    let mut eng = Engine {
        rec_start: None,
        handle: None,
        session: None,
        pending_start: false,
        pending_at: None,
        done_at: None,
    };

    loop {
        if sh.stop.load(Ordering::SeqCst) {
            break;
        }
        while crx.try_recv().is_ok() {
            on_toggle(&sh, &ctl, &mut eng);
        }
        while let Ok(m) = rx.try_recv() {
            match m {
                Msg::Click => on_toggle(&sh, &ctl, &mut eng),
                Msg::Toggle => on_toggle(&sh, &ctl, &mut eng),
                Msg::Chord(ev) => on_chord(&sh, &ctl, &mut eng, ev),
                Msg::Result(r) => on_result(&sh, &ctl, &mut eng, r),
                Msg::Toast(t) => {
                    if st(&ctl) != REC {
                        toast(&sh, &ctl, &mut eng, &t);
                    }
                }
                Msg::Fail(t) => {
                    if st(&ctl) != REC {
                        fail(&sh, &ctl, &mut eng, &t);
                    }
                }
                Msg::Quit => {
                    sh.stop.store(true, Ordering::SeqCst);
                    break;
                }
            }
        }
        let now = Instant::now();
        match st(&ctl) {
            REC => {
                if let Some(t0) = eng.rec_start {
                    if eng.handle.as_ref().is_some_and(|h| h.interrupted()) || now.duration_since(t0).as_secs_f64() > MAX_SECONDS {
                        stop_rec(&sh, &ctl, &mut eng);
                    } else {
                        let lvl = ctl
                            .frames
                            .lock()
                            .ok()
                            .and_then(|f| f.as_ref().map(|a| a.lock().map(|b| b.take_level()).unwrap_or(0.0)))
                            .unwrap_or(0.0);
                        uisend(&sh, ui::Cmd::SetLevel(lvl));
                    }
                }
            }
            DONE => {
                if let Some(d) = eng.done_at {
                    if now >= d {
                        eng.done_at = None;
                        finish_done(&sh, &ctl, &mut eng);
                    }
                }
            }
            _ => {}
        }
        if let Some(p) = eng.pending_at {
            if now >= p {
                eng.pending_at = None;
                start_rec(&sh, &ctl, &mut eng);
            }
        }
        std::thread::sleep(Duration::from_millis(60));
    }

    sh.stop.store(true, Ordering::SeqCst);
    // 只关自己拉起的 llama-server，外部已运行的实例不动。
    asr::shutdown_local();
    shutdown(&sh);
}

fn shutdown(sh: &Arc<Shared>) {
    if let Ok(mut u) = sh.ui.lock() {
        u.quit();
    }
}

#[cfg(test)]
mod action_tests {
    use super::normalize_action;

    #[test]
    fn transcribe_ai_maps_to_llm_cleanup() {
        assert_eq!(normalize_action("transcribe_ai"), "transcribe_clean");
        assert_eq!(normalize_action(" TRANSCRIBE_AI "), "transcribe_clean");
        assert_eq!(normalize_action("transcribe"), "transcribe");
    }
}

#![allow(dead_code)]
// voice.rs —— 语音页 = 文枢内置语音（WenshuVoice）状态/配置入口。
// 语音组件随文枢安装包提供，位于程序目录 voice\WenshuVoice.exe；本页直接调用
// --wenshu-status / --wenshu-open / --wenshu-quit，不依赖外部 SayIt 安装或 PowerShell 脚本，也不读取密钥文件。
use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{self, Receiver};

use windows::Win32::Foundation::{HWND, RECT};
use windows::Win32::UI::WindowsAndMessaging::GetClientRect;
use windows::Win32::Graphics::Gdi::InvalidateRect;

use crate::gdi::{rect, Draw};
use crate::pages::{ui, Ctx, Page};
use crate::theme::*;
use crate::Fonts;

const ID_REFRESH: u32 = 600;
const ID_OPEN: u32 = 601;
const ID_QUIT: u32 = 602;
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

const TITLE: &str = "文枢语音（内置）";
const NOTE: &str = "听写、润色、翻译、字幕、会议与助手已随文枢安装包内置。点「打开文枢语音」进入完整设置；点「刷新状态」读取当前配置摘要。";
const ST_INIT: &str = "尚未读取。点「刷新状态」获取文枢语音当前状态。";
const ST_BUSY: &str = "正在读取文枢语音状态…";
const ST_EMPTY: &str = "（文枢语音未返回状态）";
const ST_NO_EXE: &str = "未找到内置语音组件，请重新安装文枢。";
const ST_WORKING: &str = "文枢语音正在处理中，请稍候…";
const ST_OPENING: &str = "正在打开文枢语音…";
const ST_OPENED: &str = "已请求打开文枢语音主窗口";
const ST_QUITTING: &str = "正在退出文枢语音后台…";
const ST_QUIT_SENT: &str = "已请求退出文枢语音后台";

type StatusResult = Result<String, String>;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Action {
    Status,
    Open,
    Quit,
}

impl Action {
    fn arg(self) -> &'static str {
        match self {
            Self::Status => "--wenshu-status",
            Self::Open => "--wenshu-open",
            Self::Quit => "--wenshu-quit",
        }
    }
}

/// 组件与 exe 同目录下的 voice\WenshuVoice.exe；兼容旧布局的同目录文件。
fn select_voice_exe(dir: &Path) -> Option<PathBuf> {
    let bundled = dir.join("voice").join("WenshuVoice.exe");
    if bundled.is_file() {
        return Some(bundled);
    }
    let beside = dir.join("WenshuVoice.exe");
    beside.is_file().then_some(beside)
}

fn voice_exe_path() -> Option<PathBuf> {
    select_voice_exe(std::env::current_exe().ok()?.parent()?)
}

/// 查询状态并等它退出；非零退出码作为错误返回。
fn run_status(exe: &Path) -> StatusResult {
    let out = std::process::Command::new(exe)
        .arg(Action::Status.arg())
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .map_err(|e| format!("执行内置语音状态查询失败：{}", e))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if err.is_empty() {
            format!("文枢语音状态查询失败（退出码 {:?}）", out.status.code())
        } else {
            err
        });
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

/// 打开/退出只负责拉起进程并立即返回，不等待语音主程序退出。
fn spawn_voice(exe: &Path, arg: &str) -> StatusResult {
    std::process::Command::new(exe)
        .arg(arg)
        .creation_flags(CREATE_NO_WINDOW)
        .spawn()
        .map(|_| String::new())
        .map_err(|e| format!("启动文枢语音失败：{}", e))
}

/// 只保留前 12 行/1200 字，避免异常输出刷屏；含 api key 的行直接丢弃。
fn safe_status(s: String) -> String {
    let kept: Vec<&str> = s
        .lines()
        .filter(|l| {
            let lo = l.to_lowercase();
            !(lo.contains("api") && lo.contains("key"))
        })
        .take(12)
        .collect();
    kept.join("\n").chars().take(1200).collect()
}

fn open_notice(result: &StatusResult) -> Result<&'static str, String> {
    match result {
        Ok(_) => Ok(ST_OPENED),
        Err(e) => Err(format!("打开文枢语音失败：{}", e)),
    }
}

fn quit_notice(result: &StatusResult) -> Result<&'static str, String> {
    match result {
        Ok(_) => Ok(ST_QUIT_SENT),
        Err(e) => Err(format!("退出文枢语音失败：{}", e)),
    }
}

/// --restart-overlay：兼容旧入口，改为拉起文枢语音主窗口。
pub fn cli_restart_overlay(_rime: &Path) -> i32 {
    let Some(exe) = voice_exe_path() else {
        eprintln!("{ST_NO_EXE}");
        return 1;
    };
    match spawn_voice(&exe, Action::Open.arg()) {
        Ok(_) => {
            println!("已请求打开文枢语音主窗口。");
            0
        }
        Err(e) => {
            eprintln!("打开文枢语音失败：{}", e);
            1
        }
    }
}

/// --hotkeytest：自检已移至文枢语音原生设置；返回 2 表示本入口不再执行自检，不虚假通过。
pub fn cli_hotkey_selftest() -> i32 {
    println!("快捷键自检已移至文枢语音设置；本入口不再执行自检（退出码 2）。");
    2
}

/// --pacetest：同上，替换时长自检已移至文枢语音设置。
pub fn cli_pace_selftest() -> i32 {
    println!("替换时长自检已移至文枢语音设置；本入口不再执行自检（退出码 2）。");
    2
}

pub struct VoicePage {
    hwnd: HWND,
    dpi: i32,
    rime: PathBuf,
    fonts: Option<Fonts>,
    vp: RECT,
    status: String,
    status_err: bool,
    rx: Option<(Action, Receiver<StatusResult>)>,
    hover: u32,
    down: u32,
}

impl VoicePage {
    pub fn new(rime: &Path) -> Self {
        Self {
            hwnd: HWND::default(),
            dpi: 96,
            rime: rime.to_path_buf(),
            fonts: None,
            vp: RECT::default(),
            status: ST_INIT.into(),
            status_err: false,
            rx: None,
            hover: 0,
            down: 0,
        }
    }

    fn sc(&self, v: i32) -> i32 {
        ui::sc(v, self.dpi)
    }

    fn inv(&self) {
        unsafe {
            let _ = InvalidateRect(Some(self.hwnd), None, false);
        }
    }

    fn page(&self) -> RECT {
        let mut c = RECT::default();
        unsafe {
            let _ = GetClientRect(self.hwnd, &mut c);
        }
        rect(0, self.vp.top, c.right.max(1), self.vp.bottom)
    }

    fn card(&self) -> RECT {
        let p = self.page();
        let h = self.sc(304);
        rect(
            self.sc(16),
            self.vp.top + self.sc(16),
            p.right - self.sc(16),
            self.vp.top + self.sc(16) + h,
        )
    }

    /// 卡片内相对坐标 -> 客户区坐标
    fn rr(&self, x: i32, y: i32, w: i32, h: i32) -> RECT {
        let c = self.card();
        rect(c.left + x, c.top + y, c.left + x + w, c.top + y + h)
    }

    fn btn_rects(&self) -> (RECT, RECT, RECT) {
        let c = self.card();
        let y = c.bottom - self.sc(56);
        let bh = self.sc(32);
        let gap = self.sc(10);
        let w_refresh = self.sc(104);
        let w_quit = self.sc(104);
        let avail = c.right - c.left - self.sc(32);
        let w_open = (avail - w_refresh - w_quit - gap * 2).max(self.sc(132));
        let x1 = c.left + self.sc(16);
        let x2 = x1 + w_refresh + gap;
        let x3 = x2 + w_open + gap;
        (
            rect(x1, y, x1 + w_refresh, y + bh),
            rect(x2, y, x2 + w_open, y + bh),
            rect(x3, y, x3 + w_quit, y + bh),
        )
    }

    /// 后台线程跑状态/打开/退出；主线程只在 on_timer 里 try_recv，不阻塞 UI。
    fn start(&mut self, action: Action) -> bool {
        if self.rx.is_some() {
            return false;
        }
        if action == Action::Status {
            self.status = ST_BUSY.into();
            self.status_err = false;
        }
        let (tx, rx) = mpsc::channel();
        self.rx = Some((action, rx));
        std::thread::spawn(move || {
            let Some(exe) = voice_exe_path() else {
                let _ = tx.send(Err(ST_NO_EXE.to_string()));
                return;
            };
            let r = match action {
                Action::Status => run_status(&exe).map(safe_status),
                Action::Open => spawn_voice(&exe, Action::Open.arg()),
                Action::Quit => spawn_voice(&exe, Action::Quit.arg()),
            };
            let _ = tx.send(r);
        });
        true
    }

    fn refresh(&mut self) -> bool {
        self.start(Action::Status)
    }

    fn open(&mut self) -> bool {
        self.start(Action::Open)
    }

    fn quit(&mut self) -> bool {
        self.start(Action::Quit)
    }
}

impl Page for VoicePage {
    fn build(&mut self, hwnd: HWND, dpi: i32, rime: &Path, fonts: &Fonts) {
        self.hwnd = hwnd;
        self.dpi = dpi;
        self.rime = rime.to_path_buf();
        self.fonts = Some(*fonts);
    }

    fn set_viewport(&mut self, vp: RECT) {
        self.vp = vp;
    }

    fn layout(&mut self, vp: RECT) {
        self.vp = vp;
    }

    fn on_show(&mut self, _ctx: &mut Ctx) {
        self.refresh();
    }

    fn paint(&mut self, d: &Draw, _vp: RECT) {
        let fonts = self.fonts.unwrap_or_else(|| Fonts::new(self.dpi));
        let pg = self.page();
        let c = self.card();
        let s = |v: i32| self.sc(v);

        d.push_clip(pg);
        d.fill(pg, BG);
        ui::card(d, c, self.dpi);

        d.text_left(
            self.rr(s(16), s(12), c.right - c.left - s(32), s(26)),
            TITLE,
            fonts.page,
            TEXT,
        );
        d.text_left(
            self.rr(s(16), s(44), c.right - c.left - s(32), s(18)),
            "当前状态摘要",
            fonts.hint,
            SUB,
        );

        let boxr = self.rr(s(16), s(64), c.right - c.left - s(32), s(110));
        d.round_rect(boxr, s(6), (255, 255, 255), Some(STROKE));
        let col = if self.status_err { DANGER } else { TEXT };
        d.text_wrap(
            rect(boxr.left + s(10), boxr.top + s(8), boxr.right - s(10), boxr.bottom - s(8)),
            &self.status,
            fonts.ui,
            col,
        );

        d.text_wrap(
            self.rr(s(16), s(182), c.right - c.left - s(32), s(44)),
            NOTE,
            fonts.hint,
            SUB,
        );

        let (rb, ob, qb) = self.btn_rects();
        let b1 = ui::Btn::new("刷新状态", ui::BTN_PLAIN, rb.left, rb.top, rb.right - rb.left, rb.bottom - rb.top, ID_REFRESH);
        ui::paint_btn(d, &b1, &fonts, self.dpi, self.hover == ID_REFRESH, self.down == ID_REFRESH);
        let b2 = ui::Btn::new("打开文枢语音", ui::BTN_PRIMARY, ob.left, ob.top, ob.right - ob.left, ob.bottom - ob.top, ID_OPEN);
        ui::paint_btn(d, &b2, &fonts, self.dpi, self.hover == ID_OPEN, self.down == ID_OPEN);
        let b3 = ui::Btn::new("退出后台", ui::BTN_PLAIN, qb.left, qb.top, qb.right - qb.left, qb.bottom - qb.top, ID_QUIT);
        ui::paint_btn(d, &b3, &fonts, self.dpi, self.hover == ID_QUIT, self.down == ID_QUIT);

        d.pop_clip();
    }

    fn on_mouse_move(&mut self, x: i32, y: i32, _ctx: &mut Ctx) {
        let (rb, ob, qb) = self.btn_rects();
        let h = if ui::hit(rb, x, y) {
            ID_REFRESH
        } else if ui::hit(ob, x, y) {
            ID_OPEN
        } else if ui::hit(qb, x, y) {
            ID_QUIT
        } else {
            0
        };
        if h != self.hover {
            self.hover = h;
            self.inv();
        }
    }

    fn on_lbutton_down(&mut self, x: i32, y: i32, ctx: &mut Ctx) -> bool {
        let (rb, ob, qb) = self.btn_rects();
        if ui::hit(rb, x, y) {
            self.down = ID_REFRESH;
            if self.refresh() {
                ctx.set_status(ST_BUSY, true);
            } else {
                ctx.set_status(ST_WORKING, false);
            }
            self.inv();
            return true;
        }
        if ui::hit(ob, x, y) {
            self.down = ID_OPEN;
            if self.open() {
                ctx.set_status(ST_OPENING, true);
            } else {
                ctx.set_status(ST_WORKING, false);
            }
            self.inv();
            return true;
        }
        if ui::hit(qb, x, y) {
            self.down = ID_QUIT;
            if self.quit() {
                ctx.set_status(ST_QUITTING, true);
            } else {
                ctx.set_status(ST_WORKING, false);
            }
            self.inv();
            return true;
        }
        false
    }

    fn on_lbutton_up(&mut self, _x: i32, _y: i32, _ctx: &mut Ctx) {
        if self.down != 0 {
            self.down = 0;
            self.inv();
        }
    }

    fn on_timer(&mut self, ctx: &mut Ctx) -> bool {
        let result = match &self.rx {
            Some((_, rx)) => rx.try_recv(),
            None => return false,
        };
        match result {
            Ok(result) => {
                let Some((action, _)) = self.rx.take() else {
                    return false;
                };
                match (action, result) {
                    (Action::Status, Ok(t)) => {
                        self.status = if t.is_empty() { ST_EMPTY.into() } else { t };
                        self.status_err = false;
                        ctx.set_status("文枢语音状态已刷新", true);
                    }
                    (Action::Status, Err(e)) => {
                        self.status = format!("读取状态失败：{}", e);
                        self.status_err = true;
                        ctx.set_error("读取文枢语音状态失败");
                    }
                    (Action::Open, result) => match open_notice(&result) {
                        Ok(msg) => ctx.set_status(msg, true),
                        Err(msg) => ctx.set_error(msg),
                    },
                    (Action::Quit, result) => match quit_notice(&result) {
                        Ok(msg) => ctx.set_status(msg, true),
                        Err(msg) => ctx.set_error(msg),
                    },
                }
                true
            }
            Err(mpsc::TryRecvError::Empty) => false,
            Err(mpsc::TryRecvError::Disconnected) => {
                let Some((action, _)) = self.rx.take() else {
                    return false;
                };
                match action {
                    Action::Status => {
                        self.status = "读取状态失败：后台线程已退出".into();
                        self.status_err = true;
                        ctx.set_error("读取文枢语音状态失败");
                    }
                    Action::Open => ctx.set_error("打开文枢语音失败：后台线程已退出"),
                    Action::Quit => ctx.set_error("退出文枢语音失败：后台线程已退出"),
                }
                true
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn open_and_quit_notices_report_spawn_result() {
        assert_eq!(open_notice(&Ok(String::new())), Ok(ST_OPENED));
        let err = open_notice(&Err("boom".into())).unwrap_err();
        assert!(err.contains("打开文枢语音失败"));
        assert!(err.contains("boom"));
        assert_eq!(quit_notice(&Ok(String::new())), Ok(ST_QUIT_SENT));
        let err = quit_notice(&Err("boom".into())).unwrap_err();
        assert!(err.contains("退出文枢语音失败"));
        assert!(err.contains("boom"));
    }

    #[test]
    fn safe_status_keeps_summary_without_api_key() {
        let s = "文枢语音：已安装\napi_key=secret\n运行状态：运行中".to_string();
        assert_eq!(safe_status(s), "文枢语音：已安装\n运行状态：运行中");
    }

    #[test]
    fn select_voice_exe_finds_bundled_component() {
        let dir = std::env::temp_dir().join(format!("wenshu-voice-exe-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("voice")).unwrap();
        assert!(select_voice_exe(&dir).is_none());
        let exe = dir.join("voice").join("WenshuVoice.exe");
        std::fs::write(&exe, b"stub").unwrap();
        assert_eq!(select_voice_exe(&dir), Some(exe));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn missing_voice_exe_returns_error() {
        let exe = std::env::temp_dir().join(format!("wenshu-voice-missing-{}.exe", std::process::id()));
        let _ = std::fs::remove_file(&exe);
        let err = run_status(&exe).unwrap_err();
        assert!(err.contains("执行内置语音状态查询失败"), "unexpected: {err}");
        let err = spawn_voice(&exe, Action::Open.arg()).unwrap_err();
        assert!(err.contains("启动文枢语音失败"), "unexpected: {err}");
    }
}

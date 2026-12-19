#![allow(dead_code)]
// voice.rs —— 语音页 = SayIt v2.2.7 状态/配置入口。
// 旧 GPU/Qwen/ASR/API/热键页与后台探测已整体移除；本页只调用同目录的
// 配置SayIt.ps1（-Action Status / -Action Open），不读任何密钥文件。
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

const TITLE: &str = "语音悬浮球（SayIt v2.2.7）";
const NOTE: &str = "模型、API、麦克风由 SayIt 原生设置管理。点「打开 SayIt」进入设置；点「刷新状态」读取当前配置摘要。";
const ST_INIT: &str = "尚未读取。点「刷新状态」获取 SayIt 当前状态。";
const ST_BUSY: &str = "正在读取 SayIt 状态…";
const ST_EMPTY: &str = "（SayIt 未返回状态）";
const ST_NO_SCRIPT: &str = "未找到 SayIt 配置桥接脚本，请重新安装文枢。";

type StatusResult = Result<String, String>;

/// ponytail: 脚本与 exe 同目录，不硬编码绝对路径；脚本负责输出安全摘要。
fn script_path() -> Option<PathBuf> {
    let dir = std::env::current_exe().ok()?.parent()?.to_path_buf();
    let p = dir.join("sayit").join("配置SayIt.ps1");
    let p = if p.is_file() { p } else { dir.join("配置SayIt.ps1") };
    p.is_file().then_some(p)
}

/// 调用 配置SayIt.ps1。wait=true 读取 stdout 文本；wait=false 只拉起，不阻塞 UI。
fn run_sayit(action: &str, wait: bool) -> StatusResult {
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let script = script_path().ok_or_else(|| ST_NO_SCRIPT.to_string())?;
    let mut cmd = std::process::Command::new("powershell.exe");
    cmd.args(["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File"])
        .arg(&script)
        .args(["-Action", action])
        .creation_flags(CREATE_NO_WINDOW);
    if !wait {
        cmd.spawn().map_err(|e| format!("启动 SayIt 失败：{}", e))?;
        return Ok(String::new());
    }
    let out = cmd.output().map_err(|e| format!("执行 配置SayIt.ps1 失败：{}", e))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if err.is_empty() {
            format!("配置SayIt.ps1 -Action {} 失败（退出码 {:?}）", action, out.status.code())
        } else {
            err
        });
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

/// ponytail: 只保留前 12 行/1200 字，避免异常输出刷屏；含 api key 的行直接丢弃。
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

/// --restart-overlay：兼容旧入口，改为拉起 SayIt 主窗口。
pub fn cli_restart_overlay(_rime: &Path) -> i32 {
    match run_sayit("Open", true) {
        Ok(_) => {
            println!("已请求打开 SayIt 主窗口。");
            0
        }
        Err(e) => {
            eprintln!("打开 SayIt 失败：{}", e);
            1
        }
    }
}

/// --hotkeytest：自检已移至 SayIt 原生设置；返回 2 表示本入口不再执行自检，不虚假通过。
pub fn cli_hotkey_selftest() -> i32 {
    println!("快捷键自检已移至 SayIt v2.2.7 原生设置；本入口不再执行自检（退出码 2）。");
    2
}

/// --pacetest：同上，替换时长自检已移至 SayIt 原生设置。
pub fn cli_pace_selftest() -> i32 {
    println!("替换时长自检已移至 SayIt v2.2.7 原生设置；本入口不再执行自检（退出码 2）。");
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
    rx: Option<Receiver<StatusResult>>,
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
        let h = self.sc(268);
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

    fn btn_rects(&self) -> (RECT, RECT) {
        let c = self.card();
        let y = c.bottom - self.sc(56);
        let bw = self.sc(120);
        let bh = self.sc(32);
        let x1 = c.left + self.sc(16);
        let x2 = x1 + bw + self.sc(12);
        (
            rect(x1, y, x1 + bw, y + bh),
            rect(x2, y, x2 + self.sc(160), y + bh),
        )
    }

    /// 后台线程跑 Status；主线程只在 on_timer 里 try_recv，不阻塞 UI。
    fn refresh(&mut self) {
        if self.rx.is_some() {
            return;
        }
        self.status = ST_BUSY.into();
        self.status_err = false;
        let (tx, rx) = mpsc::channel();
        self.rx = Some(rx);
        std::thread::spawn(move || {
            let r = run_sayit("Status", true).map(safe_status);
            let _ = tx.send(r);
        });
    }

    /// Open 只 spawn，不等脚本返回，避免卡住 UI。
    fn open(&self, ctx: &mut Ctx) {
        match run_sayit("Open", false) {
            Ok(_) => ctx.set_status("已请求打开 SayIt 主窗口", true),
            Err(e) => ctx.set_error(format!("打开 SayIt 失败：{}", e)),
        }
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
            self.rr(s(16), s(182), c.right - c.left - s(32), s(30)),
            NOTE,
            fonts.hint,
            SUB,
        );

        let (rb, ob) = self.btn_rects();
        let b1 = ui::Btn::new("刷新状态", ui::BTN_PLAIN, rb.left, rb.top, rb.right - rb.left, rb.bottom - rb.top, ID_REFRESH);
        ui::paint_btn(d, &b1, &fonts, self.dpi, self.hover == ID_REFRESH, self.down == ID_REFRESH);
        let b2 = ui::Btn::new("打开 SayIt", ui::BTN_PRIMARY, ob.left, ob.top, ob.right - ob.left, ob.bottom - ob.top, ID_OPEN);
        ui::paint_btn(d, &b2, &fonts, self.dpi, self.hover == ID_OPEN, self.down == ID_OPEN);

        d.pop_clip();
    }

    fn on_mouse_move(&mut self, x: i32, y: i32, _ctx: &mut Ctx) {
        let (rb, ob) = self.btn_rects();
        let h = if ui::hit(rb, x, y) {
            ID_REFRESH
        } else if ui::hit(ob, x, y) {
            ID_OPEN
        } else {
            0
        };
        if h != self.hover {
            self.hover = h;
            self.inv();
        }
    }

    fn on_lbutton_down(&mut self, x: i32, y: i32, ctx: &mut Ctx) -> bool {
        let (rb, ob) = self.btn_rects();
        if ui::hit(rb, x, y) {
            self.down = ID_REFRESH;
            self.refresh();
            ctx.set_status(ST_BUSY, true);
            self.inv();
            return true;
        }
        if ui::hit(ob, x, y) {
            self.down = ID_OPEN;
            self.open(ctx);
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
        let Some(rx) = &self.rx else {
            return false;
        };
        match rx.try_recv() {
            Ok(Ok(t)) => {
                self.status = if t.is_empty() { ST_EMPTY.into() } else { t };
                self.status_err = false;
                self.rx = None;
                ctx.set_status("SayIt 状态已刷新", true);
                true
            }
            Ok(Err(e)) => {
                self.status = format!("读取状态失败：{}", e);
                self.status_err = true;
                self.rx = None;
                ctx.set_error("读取 SayIt 状态失败");
                true
            }
            Err(mpsc::TryRecvError::Empty) => false,
            Err(mpsc::TryRecvError::Disconnected) => {
                self.status = "读取状态失败：后台线程已退出".into();
                self.status_err = true;
                self.rx = None;
                true
            }
        }
    }
}

#![windows_subsystem = "windows"]

mod gdi;
mod pages;
mod theme;

use gdi::{make_font, rect, Draw};
use pages::{Ctx, Page};
use std::cell::RefCell;
use std::ffi::c_void;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use theme::*;
use windows::core::{w, PCWSTR, PWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::SystemInformation::GetTickCount64;
use windows::Win32::System::Threading::{
    AttachThreadInput, CreateMutexW, CreateProcessW, GetCurrentThreadId, OpenMutexW,
    CREATE_NO_WINDOW, PROCESS_INFORMATION, STARTF_USESHOWWINDOW, STARTUPINFOW,
    SYNCHRONIZATION_ACCESS_RIGHTS,
};
use windows::Win32::UI::HiDpi::{SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2};
use windows::Win32::UI::Controls::DRAWITEMSTRUCT;
use windows::Win32::UI::Input::KeyboardAndMouse::{
    keybd_event, GetAsyncKeyState, SetFocus, KEYEVENTF_KEYUP, VK_ESCAPE,
};
use windows::Win32::UI::HiDpi::{GetDpiForSystem, GetDpiForWindow};
use windows::Win32::UI::WindowsAndMessaging::*;

pub const WM_APP_FLAG: u32 = WM_APP + 1;
static PAINT_LOGGED: AtomicBool = AtomicBool::new(false);
const ID_TIMER_FLAG: usize = 1;
const ID_TIMER_CLOCK: usize = 2;
/// 当前页的轻量轮询（剪贴板页用来自动跟上 clipboard-cache.txt 的改动）
const ID_TIMER_POLL: usize = 3;
/// 「点窗口外面就收起」的鼠标轮询（本机 SetWindowPos/激活都不可靠，只能自己看光标）
const ID_TIMER_CLICK: usize = 4;
/// 守护：每 10 秒确认 VMenu.exe 的 sync / watch 还在跑（对齐 C# MainForm.MainTick）
const ID_TIMER_WD: usize = 5;

#[derive(Clone, Copy)]
pub struct Fonts {
    pub ui: HFONT,
    pub hint: HFONT,
    pub card: HFONT,
    pub page: HFONT,
    pub tab: HFONT,
    pub sym: HFONT,
}

pub struct App {
    pub hwnd: HWND,
    pub dpi: i32,
    pub fonts: Fonts,
    pub rime_dir: PathBuf,
    pub tabs: Vec<&'static str>,
    pub cur: usize,
    pub pages: Vec<Box<dyn Page>>,
    pub hover_tab: i32,
    pub status: String,
    pub status_ok: bool,
    /// 状态文字用红色（错误提示）
    pub status_err: bool,
    pub clock: String,
    pub viewport: RECT,
    pub tab_rects: Vec<RECT>,
    pub independent: bool,
    pub independent_button: RECT,
    /// 已把窗口交给独立进程：原进程保留互斥体但隐藏窗口，避免 watcher 立刻把它拉回来。
    pub handed_off: bool,
}

impl Fonts {
    fn new(dpi: i32) -> Self {
        let s = |px: i32| (px * dpi + 48) / 96;
        Fonts {
            ui: make_font(s(F_UI), false, "Microsoft YaHei UI"),
            hint: make_font(s(F_HINT), false, "Microsoft YaHei UI"),
            card: make_font(s(F_CARD), true, "Microsoft YaHei UI"),
            page: make_font(s(F_PAGE), true, "Microsoft YaHei UI"),
            tab: make_font(s(F_TAB), true, "Microsoft YaHei UI"),
            sym: make_font(s(13), false, "Segoe UI Symbol"),
        }
    }

    /// 释放这一组 GDI 字体句柄。
    /// HFONT 是进程级 GDI 对象，进程 GDI 配额只有 10000 个；早期版本从不 DeleteObject，
    /// 每换一次显示器（WM_DPICHANGED 重建）就白漏 6 个，长时间常驻后会出现「字体变方块 / 画不出来」。
    fn destroy(&self) {
        unsafe {
            for f in [self.ui, self.hint, self.card, self.page, self.tab, self.sym] {
                if !f.is_invalid() {
                    let _ = DeleteObject(HGDIOBJ(f.0));
                }
            }
        }
    }
}

fn scale(v: i32, dpi: i32) -> i32 {
    (v * dpi + 48) / 96
}

static mut APP: *mut App = std::ptr::null_mut();
static FIRST_INSTANCE: AtomicBool = AtomicBool::new(false);

fn app() -> &'static mut App {
    unsafe { &mut *APP }
}

/// 与 app() 相同，但在 APP 尚未赋值时返回 None。
/// WM_GETMINMAXINFO 会在 WM_CREATE 之前到达，此时 APP 还是空指针；
/// 新版 rustc 对「解引用空指针」会插桩 panic，直接 app() 会让进程一启动就 abort。
fn app_opt() -> Option<&'static mut App> {
    // 必须用 read_volatile 取 APP 的值：直接 APP.as_mut() 会被优化器当作
    // 「这个指针一定非空」（&mut *p 自带 nonnull 假设），于是 WM_GETMINMAXINFO
    // 里的 None 分支被整段删掉；该消息在 WM_CREATE 之前到达，APP 还是 null，
    // release + lto 构建下就变成 0xc0000005 访问冲突（读 0xe8(%rax)）。
    let p = unsafe { std::ptr::read_volatile(std::ptr::addr_of!(APP)) };
    unsafe { p.as_mut() }
}

fn now_clock() -> String {
    unsafe {
        let t = windows::Win32::System::SystemInformation::GetLocalTime();
        format!("{:02}:{:02}", t.wHour, t.wMinute)
    }
}

fn wide(s: &str) -> Vec<u16> {
    let mut v: Vec<u16> = s.encode_utf16().collect();
    v.push(0);
    v
}

pub fn resolve_rime_dir(explicit: Option<&str>) -> PathBuf {
    // 显式参数 -> 环境变量 RIME_DIR -> 注册表 RimeUserDir
    //   -> %APPDATA%\Wenshu -> %APPDATA%\Rime -> 旧开发目录 D:\rime-sandbox -> explicit。
    // 关键：文枢安装写 HKCU\Software\Wenshu\IME 的 RimeUserDir；纯文枢机器上没有
    // 小狼毫的 Software\Rime\Weasel 键。读不到文枢键才回退 Weasel（兼容开发机 /
    // 小狼毫共存环境）。watcher 会显式传 --rime，但用户直接双击 exe 时必须靠这里。
    if let Some(p) = explicit {
        let pb = PathBuf::from(p);
        if pb.is_dir() {
            return pb;
        }
    }
    if let Ok(env) = std::env::var("RIME_DIR") {
        let pb = PathBuf::from(env);
        if pb.is_dir() {
            return pb;
        }
    }
    if let Some(p) = reg_rime_user_dir() {
        if p.is_dir() {
            return p;
        }
    }
    // 纯文枢安装的用户目录是 %APPDATA%\Wenshu（install.ps1 复制 user/* 到这里），
    // 不是小狼毫的 %APPDATA%\Rime。必须先试文枢目录。
    if let Ok(appdata) = std::env::var("APPDATA") {
        let wenshu = PathBuf::from(&appdata).join("Wenshu");
        if wenshu.is_dir() {
            return wenshu;
        }
        let rime = PathBuf::from(appdata).join("Rime");
        if rime.is_dir() {
            return rime;
        }
    }
    let sandbox = PathBuf::from("D:\\rime-sandbox");
    if sandbox.is_dir() {
        return sandbox;
    }
    explicit.map(PathBuf::from).unwrap_or_else(|| PathBuf::from("D:\\rime-sandbox"))
}

/// 读 RimeUserDir（REGSZ）：先文枢键 HKCU\Software\Wenshu\IME，再回退
/// HKCU\Software\Rime\Weasel。纯文枢安装没有小狼毫键，只认后者会找不到配置。
fn reg_rime_user_dir() -> Option<PathBuf> {
    if let Some(p) = reg_rime_user_dir_from("Software\\Wenshu\\IME") {
        return Some(p);
    }
    reg_rime_user_dir_from("Software\\Rime\\Weasel")
}

fn reg_rime_user_dir_from(sub_key: &str) -> Option<PathBuf> {
    use std::ffi::OsString;
    use std::os::windows::ffi::OsStringExt;
    use windows::core::PCWSTR;
    use windows::Win32::System::Registry::{
        RegCloseKey, RegOpenKeyExW, RegQueryValueExW, HKEY_CURRENT_USER, KEY_READ, REG_SZ,
    };
    let sub: Vec<u16> = format!("{}\0", sub_key).encode_utf16().collect();
    let mut hkey = windows::Win32::System::Registry::HKEY::default();
    let rc = unsafe {
        RegOpenKeyExW(
            HKEY_CURRENT_USER,
            PCWSTR(sub.as_ptr()),
            Some(0),
            KEY_READ,
            &mut hkey,
        )
    };
    if rc.is_err() {
        return None;
    }
    let name: Vec<u16> = "RimeUserDir\0".encode_utf16().collect();
    let mut ty = REG_SZ;
    let mut sz: u32 = 0;
    // 先查大小
    let r = unsafe {
        RegQueryValueExW(hkey, PCWSTR(name.as_ptr()), None, Some(&mut ty), None, Some(&mut sz))
    };
    if r.is_err() || sz == 0 {
        unsafe { let _ = RegCloseKey(hkey); }
        return None;
    }
    let mut buf = vec![0u8; sz as usize];
    let r = unsafe {
        RegQueryValueExW(
            hkey,
            PCWSTR(name.as_ptr()),
            None,
            Some(&mut ty),
            Some(buf.as_mut_ptr()),
            Some(&mut sz),
        )
    };
    unsafe { let _ = RegCloseKey(hkey); }
    if r.is_err() {
        return None;
    }
    // UTF-16 LE，去掉结尾 NUL
    let mut u16s: Vec<u16> = buf
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .collect();
    while matches!(u16s.last(), Some(0)) {
        u16s.pop();
    }
    if u16s.is_empty() {
        return None;
    }
    let s = OsString::from_wide(&u16s);
    Some(PathBuf::from(s))
}

// 标记文件协议：open / hide / quit / tab:N
// 独立窗口用单独的 flag，避免与主面板互相删除/抢消息。
fn settings_flag_file(rime: &std::path::Path, independent: bool) -> PathBuf {
    rime.join(if independent { "independent-settings.flag" } else { "open-settings.flag" })
}

/// 命名内核对象名不能含反斜杠；把 rime 路径折成安全片段，给独立设置进程做单实例名。
fn independent_mutex_name(rime: &std::path::Path) -> String {
    let raw = rime.to_string_lossy();
    let part: String = raw
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-') { c } else { '_' })
        .collect();
    format!("WenshuVMenuSettingsGui.Independent.{}", part)
}

fn spawn_flag_watcher(hwnd: HWND, rime: PathBuf, independent: bool) {
    // HWND 不是 Send：线程里只带原始指针值（窗口活到进程结束，指针不会失效）
    let hw = hwnd.0 as isize;
    std::thread::spawn(move || {
        let hwnd = HWND(hw as *mut c_void);
        let flag = settings_flag_file(&rime, independent);
        loop {
            std::thread::sleep(std::time::Duration::from_millis(60));
            if let Ok(s) = std::fs::read_to_string(&flag) {
                let t = s.trim().to_string();
                if t.is_empty() {
                    continue;
                }
                let mut cmd = 0u32;
                let mut tab: usize = usize::MAX;
                if t == "open" {
                    cmd = 1;
                } else if t == "hide" {
                    cmd = 2;
                } else if t == "quit" {
                    cmd = 3;
                } else if let Some(n) = t.strip_prefix("tab:") {
                    if let Ok(n) = n.trim().parse::<usize>() {
                        cmd = 1;
                        tab = n;
                    }
                } else if t.bytes().all(|b| b.is_ascii_digit()) {
                    // 兼容 lua（lua/vmenu_core.lua 的 M.request_gui）写入的 Unix 时间戳。
                    // 旧协议只有 PowerShell 守护脚本用「文件是否存在」判断，内容随意；
                    // 这里必须把纯数字也当成「打开」，否则 v 菜单点「设置」会被本进程
                    // 以 60ms 的轮询抢先删掉标记文件、却不弹窗（旧脚本也再也看不到它）。
                    cmd = 1;
                }
                // 只有完整识别到指令才删除标记，避免 fs::write 写入一半时丢请求。
                if cmd == 0 {
                    continue;
                }
                let _ = std::fs::remove_file(&flag);
                unsafe {
                    let _ = PostMessageW(Some(hwnd), WM_APP_FLAG, WPARAM(cmd as usize), LPARAM(tab as isize));
                }
            }
        }
    });
}

// ===================== 守护：VMenu.exe 的 sync / watch 掉了就拉起 =====================
//
// 对齐 C# MainForm.MainTick（VMenuSettingsSrc/MainForm.cs:477-503）：每 10 秒用互斥体探活，
// 缺了就起 exe 同目录的 VMenu.exe `mode --rime <dir>`（隐藏窗口），拉起的子进程自己会用
// 同名互斥体做单实例判定，所以重复拉起只会立刻退出。
//
// 探活的互斥体名与 VMenu.cs:46-48 完全一致；注意 VMenu.exe 的 sync 循环必须每轮
// GC.KeepAlive(syncMutex)，否则句柄被终结器关掉、具名互斥体提前消失，这里就会每 10 秒
// 误判一次并不断拉起新进程（历史事故：堆了 10 个 sync 进程）。所以拉起还要有 30 秒退避。

static WD_LAST_SYNC: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
static WD_LAST_WATCH: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
const WD_GAP_MS: u64 = 30_000;

fn mutex_alive(name: &str) -> bool {
    let n = wide(name);
    unsafe {
        // SYNCHRONIZE：只问「这个对象还在不在」，不要求对该互斥体的任何操作权限
        match OpenMutexW(SYNCHRONIZATION_ACCESS_RIGHTS(0x0010_0000), false, PCWSTR(n.as_ptr())) {
            Ok(h) => {
                let _ = CloseHandle(h);
                true
            }
            Err(_) => false,
        }
    }
}

/// 起一个隐藏窗口的 VMenu.exe 子进程。成功返回 pid。
fn spawn_helper(mode: &str, rime: &std::path::Path) -> Option<u32> {
    let exe = std::env::current_exe().ok()?.parent()?.join("VMenu.exe");
    if !exe.is_file() {
        return None;
    }
    let exe_s = exe.to_string_lossy().to_string();
    let dir_s = exe.parent()?.to_string_lossy().to_string();
    let rime_s = rime.to_string_lossy().to_string();
    let mut cmd: Vec<u16> = format!("\"{}\" {} --rime \"{}\"", exe_s, mode, rime_s)
        .encode_utf16()
        .chain(std::iter::once(0))
        .collect();
    let app = wide(&exe_s);
    let cwd = wide(&dir_s);
    let mut si = STARTUPINFOW::default();
    si.cb = std::mem::size_of::<STARTUPINFOW>() as u32;
    si.dwFlags = STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE.0 as u16;
    let mut pi = PROCESS_INFORMATION::default();
    let r = unsafe {
        CreateProcessW(
            PCWSTR(app.as_ptr()),
            Some(PWSTR(cmd.as_mut_ptr())),
            None,
            None,
            false,
            CREATE_NO_WINDOW,
            None,
            PCWSTR(cwd.as_ptr()),
            &si,
            &mut pi,
        )
    };
    if r.is_err() {
        return None;
    }
    unsafe {
        let _ = CloseHandle(pi.hProcess);
        let _ = CloseHandle(pi.hThread);
    }
    Some(pi.dwProcessId)
}

fn wd_one(
    mode: &str,
    mutex: &str,
    last: &std::sync::atomic::AtomicU64,
    now: u64,
    rime: &std::path::Path,
) {
    if mutex_alive(mutex) {
        return;
    }
    let prev = last.load(Ordering::SeqCst);
    if prev != 0 && now.saturating_sub(prev) < WD_GAP_MS {
        return;
    }
    last.store(now, Ordering::SeqCst);
    match spawn_helper(mode, rime) {
        Some(pid) => winlog(&format!(
            "keepalive: {mode} 未在运行（{mutex} 不存在），已拉起 VMenu.exe pid={pid}"
        )),
        None => winlog(&format!(
            "keepalive: {mode} 未在运行（{mutex} 不存在），拉起 VMenu.exe 失败"
        )),
    }
}

fn keepalive_tick(rime: &std::path::Path) {
    let now = unsafe { GetTickCount64() };
    wd_one("sync", "RimeClipboardSync", &WD_LAST_SYNC, now, rime);
    wd_one("watch", "RimeVMenuWatcher", &WD_LAST_WATCH, now, rime);
}

unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    match msg {
        WM_CREATE => {
            let cs = &*(lp.0 as *const CREATESTRUCTW);
            APP = cs.lpCreateParams as *mut App;
            let a = app();
            a.hwnd = hwnd;
            let dpi = unsafe { GetDpiForWindow(hwnd) } as i32;
            a.dpi = if dpi > 0 { dpi } else { 96 };
            // main() 里为了构造 App 先按 96dpi 建了一组字体，这里必须释放掉再按真实 DPI 重建，
            // 否则这 6 个句柄从窗口建立起就永远漏着（DPI 再变还会再漏一组）。
            a.fonts.destroy();
            a.fonts = Fonts::new(a.dpi);
            // 建立页面
            let fonts = a.fonts;
            let dpi = a.dpi;
            let rime = a.rime_dir.clone();
            for i in 0..a.pages.len() {
                a.pages[i].build(hwnd, dpi, &rime, &fonts);
            }
            SetTimer(Some(hwnd), ID_TIMER_CLOCK, 10_000, None);
            SetTimer(Some(hwnd), ID_TIMER_POLL, 1_500, None);
            SetTimer(Some(hwnd), ID_TIMER_CLICK, 60, None);
            if !a.independent {
                SetTimer(Some(hwnd), ID_TIMER_WD, 10_000, None);
            }
            // 隐藏创建的窗口收不到 WM_SIZE（实测），必须自己取一次客户区，
            // 否则 viewport 一直是 0，首帧 paint 整个空白。
            a.viewport = client_rect(hwnd);
            relayout_and_invalidate();
            LRESULT(0)
        }
        WM_SIZE => {
            // WM_SIZE 同样可能在 WM_CREATE 之前到达（隐藏创建时通常不会，但不做假设）
            let cr = client_rect(hwnd);
            if let Some(a) = app_opt() {
                a.viewport = cr;
                winlog(&format!("wm_size w={} h={} dpi={}", cr.right, cr.bottom, a.dpi));
                relayout_and_invalidate();
            }
            LRESULT(0)
        }
        WM_GETMINMAXINFO => {
            // 没有这条，系统允许把窗口拖到极小：此时标签栏横向溢出、卡片宽度被 max(240) 兜住，
            // 表现为「标签被裁掉一半 + 内容全挤在一起」。给一个按 DPI 缩放的下限。
            let mmi = &mut *(lp.0 as *mut MINMAXINFO);
            let dpi = match app_opt() {
                Some(a) => a.dpi,
                None => {
                    let v = unsafe { GetDpiForSystem() } as i32;
                    if v > 0 { v } else { 96 }
                }
            };
            mmi.ptMinTrackSize.x = scale(760, dpi);
            mmi.ptMinTrackSize.y = scale(560, dpi);
            LRESULT(0)
        }
        WM_DPICHANGED => {
            // 拖到另一块缩放比例不同的显示器时，系统只会送这条消息。
            // 不处理的话所有 sc()/Fonts 都还按旧 DPI 算，窗口内容会整体缩小或溢出。
            let new_dpi = (wp.0 & 0xffff) as i32;
            let dpi = if new_dpi > 0 { new_dpi } else { app().dpi };
            if dpi != app().dpi {
                let a = app();
                let old = a.fonts;
                let hwnd_cur = a.hwnd;
                let rime = a.rime_dir.clone();
                // 顺序很重要：先按新 DPI 建新字体并让各页重建（voice 页的 EDIT 子控件会跟着重建、
                // 重新 WM_SETFONT），最后才释放旧字体，避免子控件拿着已被删除的句柄。
                a.fonts = Fonts::new(dpi);
                a.dpi = dpi;
                let fonts = a.fonts;
                for i in 0..a.pages.len() {
                    a.pages[i].build(hwnd_cur, dpi, &rime, &fonts);
                }
                old.destroy();
                winlog(&format!("wm_dpichanged dpi={}", dpi));
            }
            if lp.0 != 0 {
                // 按系统建议矩形改大小（它已按新 DPI 换算好），再重新布局
                let rc = &*(lp.0 as *const RECT);
                unsafe {
                    let _ = SetWindowPos(
                        hwnd,
                        None,
                        rc.left,
                        rc.top,
                        rc.right - rc.left,
                        rc.bottom - rc.top,
                        SWP_NOZORDER | SWP_NOACTIVATE,
                    );
                }
            }
            app().viewport = client_rect(hwnd);
            relayout_and_invalidate();
            LRESULT(0)
        }
        WM_KEYDOWN => {
            if wp.0 as u16 == VK_ESCAPE.0 {
                // Esc：有弹层（下拉）先收弹层，没有才收窗口。焦点在 EDIT 子控件里时收不到这条消息，
                // 那种情况下点外面或再按 Esc（焦点回到主窗口）都能收起。
                let handled = page_event(|p, ctx| p.on_escape(ctx));
                if !handled && !app().independent {
                    conceal(hwnd);
                }
            }
            LRESULT(0)
        }
        WM_PAINT => {
            paint(hwnd);
            LRESULT(0)
        }
        WM_ERASEBKGND => LRESULT(1),
        WM_MOUSEWHEEL => {
            let delta = ((wp.0 as i32) >> 16) as i32;
            let mut pt = POINT { x: (lp.0 & 0xffff) as i16 as i32, y: ((lp.0 >> 16) & 0xffff) as i16 as i32 };
            unsafe {
                let _ = ScreenToClient(hwnd, &mut pt);
            }
            let (x, y) = (pt.x, pt.y);
            let handled = page_event(|p, ctx| p.on_mouse_wheel(x, y, delta, ctx));
            if !handled {
                let a = app();
                let idx = a.cur;
                if a.pages[idx].scrollable() {
                    let step = if delta > 0 { -1 } else { 1 };
                    a.pages[idx].scroll_by(step * scale(60, a.dpi), a.viewport);
                    relayout_and_invalidate();
                }
            }
            LRESULT(0)
        }
        WM_LBUTTONDOWN => {
            let x = (lp.0 & 0xffff) as i16 as i32;
            let y = ((lp.0 >> 16) & 0xffff) as i16 as i32;
            let mut handled = on_click(x, y);
            if !handled && in_viewport(x, y) {
                handled = page_event(|p, ctx| p.on_lbutton_down(x, y, ctx));
            }
            // 窗口里面的点击一律不关闭（用户要求：只有点窗口外面才会收起）。
            // 空白处只当没点，窗口留在原地；关闭交给 WM_ACTIVATE 的「点到外面」判定。
            let _ = handled;
            LRESULT(0)
        }
        WM_ACTIVATE => {
            // 「点窗口外面才关」：只有当失去激活的同一时刻鼠标左键正被按下（=真的点了别处）
            // 才隐藏。输入法候选窗/其他程序抢焦点、窗口刚弹出时的焦点抖动都不算。
            let reason = (wp.0 & 0xffff) as u32;
            if reason == 0 {
                unsafe {
                    if (GetAsyncKeyState(0x01) as u16) & 0x8000 != 0 {
                        let next = HWND(lp.0 as *mut c_void);
                        let mut my_pid = 0u32;
                        let mut next_pid = 0u32;
                        let _ = GetWindowThreadProcessId(hwnd, Some(&mut my_pid as *mut u32));
                        if !next.is_invalid() {
                            let _ = GetWindowThreadProcessId(next, Some(&mut next_pid as *mut u32));
                        }
                        // 跳到自己进程的其它窗口（弹层、无边框对话框）不算「外面」
                        if !app().independent && (next.is_invalid() || next_pid != my_pid) {
                            conceal(hwnd);
                        }
                    }
                }
            }
            LRESULT(0)
        }
        WM_LBUTTONUP => {
            let x = (lp.0 & 0xffff) as i16 as i32;
            let y = ((lp.0 >> 16) & 0xffff) as i16 as i32;
            if in_viewport(x, y) {
                page_event(|p, ctx| p.on_lbutton_up(x, y, ctx));
            }
            LRESULT(0)
        }
        WM_LBUTTONDBLCLK => {
            let x = (lp.0 & 0xffff) as i16 as i32;
            let y = ((lp.0 >> 16) & 0xffff) as i16 as i32;
            if in_viewport(x, y) {
                page_event(|p, ctx| p.on_dbl_click(x, y, ctx));
            }
            LRESULT(0)
        }
        WM_MOUSEMOVE => {
            let x = (lp.0 & 0xffff) as i16 as i32;
            let y = ((lp.0 >> 16) & 0xffff) as i16 as i32;
            let a = app();
            let mut hov = -1;
            for (i, r) in a.tab_rects.iter().enumerate() {
                if x >= r.left && x < r.right && y >= r.top && y < r.bottom {
                    hov = i as i32;
                }
            }
            if hov != a.hover_tab {
                a.hover_tab = hov;
                unsafe {
                    let _ = InvalidateRect(Some(hwnd), None, false);
                }
            }
            if in_viewport(x, y) {
                page_event(|p, ctx| p.on_mouse_move(x, y, ctx));
            }
            LRESULT(0)
        }
        WM_COMMAND => {
            let id = (wp.0 & 0xffff) as u16;
            let code = ((wp.0 >> 16) & 0xffff) as u16;
            page_event(|p, ctx| p.on_command(id, code, ctx));
            relayout_and_invalidate();
            LRESULT(0)
        }
        WM_DRAWITEM => {
            let dis = &*(lp.0 as *const DRAWITEMSTRUCT);
            page_event(|p, ctx| p.draw_item(dis, ctx));
            LRESULT(0)
        }
        WM_APP_FLAG => {
            let cmd = wp.0 as u32;
            let tab = lp.0 as usize;
            match cmd {
                1 => {
                    if app().handed_off && !app().independent {
                        // 原窗口已交给独立进程：v→1 只转发给独立窗口，不让原窗口复活。
                        let rime = app().rime_dir.clone();
                        let independent_mutex = independent_mutex_name(&rime);
                        if mutex_alive(&independent_mutex) {
                            let flag = settings_flag_file(&rime, true);
                            let payload = if tab != usize::MAX { format!("tab:{}", tab) } else { "open".to_string() };
                            let _ = std::fs::write(flag, payload);
                        } else {
                            app().handed_off = false;
                            if tab != usize::MAX { app().switch_tab(tab); }
                            place_top(hwnd);
                            raise(hwnd);
                        }
                    } else {
                        if tab != usize::MAX {
                            app().switch_tab(tab);
                        }
                        if app().independent {
                            unsafe { let _ = ShowWindow(hwnd, SW_RESTORE); }
                            force_foreground(hwnd);
                        } else {
                            // 每次按下 v1 弹出都回到屏幕最上方，并压到所有普通窗口之上
                            place_top(hwnd);
                            raise(hwnd);
                        }
                    }
                }
                2 if !app().independent => conceal(hwnd),
                2 => {},
                3 => unsafe {
                    let _ = DestroyWindow(hwnd);
                },
                _ => {}
            }
            LRESULT(0)
        }
        WM_TIMER => {
            if wp.0 == ID_TIMER_CLOCK {
                app().clock = now_clock();
                unsafe {
                    let _ = InvalidateRect(Some(hwnd), None, false);
                }
            } else if wp.0 == ID_TIMER_CLICK {
                // 只有「按下的位置在窗口矩形之外」才收起：
                // WM_ACTIVATE 在本机经常根本不来（窗口没真正拿到激活），靠它判「点外面」不可靠，
                // 所以 60ms 轮询一次鼠标左键 + 光标位置。窗口内部任意点击都不会关。
                unsafe {
                    if IsWindowVisible(hwnd).as_bool()
                        && (GetAsyncKeyState(0x01) as u16) & 0x8000 != 0
                    {
                        let mut pt = POINT::default();
                        let mut wr = RECT::default();
                        if GetCursorPos(&mut pt).is_ok() && GetWindowRect(hwnd, &mut wr).is_ok() {
                            let outside = pt.x < wr.left
                                || pt.x >= wr.right
                                || pt.y < wr.top
                                || pt.y >= wr.bottom;
                            if outside && !app().independent {
                                conceal(hwnd);
                            }
                        }
                    }
                }
            } else if wp.0 == ID_TIMER_WD {
                let r = app().rime_dir.clone();
                keepalive_tick(&r);
            } else if wp.0 == ID_TIMER_POLL {
                // 当前页自己决定要不要重读文件（剪贴板页做 mtime 轮询）
                let changed = page_event(|p, ctx| p.on_timer(ctx));
                if changed {
                    relayout_and_invalidate();
                }
            }
            LRESULT(0)
        }
        WM_DESTROY => {
            // 常驻进程退出前把这组字体还回 GDI 池（TerminateProcess 也会回收，但正常退出路径要干净）
            app().fonts.destroy();
            unsafe {
                PostQuitMessage(0);
            }
            LRESULT(0)
        }
        _ => unsafe { DefWindowProcW(hwnd, msg, wp, lp) },
    }
}

fn client_rect(hwnd: HWND) -> RECT {
    let mut r = RECT::default();
    unsafe {
        let _ = GetClientRect(hwnd, &mut r);
    }
    r
}

fn relayout_and_invalidate() {
    let a = app();
    let w = a.viewport.right;
    let h = a.viewport.bottom;
    a.viewport = RECT { left: 0, top: 0, right: w, bottom: h };
    // 标签栏与内容区
    let tab_top = scale(14, a.dpi);
    let mut x = scale(20, a.dpi);
    a.tab_rects.clear();
    for t in a.tabs.clone().iter() {
        let tw = measure_tab(t, a);
        a.tab_rects.push(rect(x, tab_top, x + tw, tab_top + scale(30, a.dpi)));
        x += tw + scale(6, a.dpi);
    }
    let bw = scale(92, a.dpi);
    a.independent_button = rect((w - bw - scale(14, a.dpi)).max(scale(8, a.dpi)), tab_top, w - scale(14, a.dpi), tab_top + scale(30, a.dpi));
    // C# 的 ApplePage 从标签栏正下方开始（标签栏高 40 逻辑像素），页面自己留 48px 顶部说明行间距
    let top = scale(40, a.dpi);
    // 页面视口 = 标签栏与状态条之间的完整客户区，左右不再内缩
    // （C# 各页自己用 12px 卡片边距、20px 说明行左边距，所以这里必须给到客户区边缘）
    let vp = RECT {
        left: 0,
        top,
        right: w,
        bottom: h - scale(26, a.dpi),
    };
    a.viewport = RECT { left: 0, top: 0, right: w, bottom: h };
    let idx = a.cur;
    a.pages[idx].set_viewport(vp);
    a.pages[idx].layout(vp);
    unsafe {
        let _ = InvalidateRect(Some(a.hwnd), None, false);
    }
}

fn measure_tab(t: &str, a: &App) -> i32 {
    unsafe {
        let hdc = GetDC(Some(a.hwnd));
        let d = Draw::new(hdc);
        let w = d.text_width(t, a.fonts.tab);
        ReleaseDC(Some(a.hwnd), hdc);
        w + scale(34, a.dpi)
    }
}

/// 把窗口抬到最上层并尽量激活。
/// 按 v1 时本进程不是前台进程，光 ShowWindow 会被 Chrome 等前台窗口整个盖住，
/// 用户看起来就是「按了没反应」。TOPMOST→NOTOPMOST 这一步不依赖前台权限，
/// 能让窗口稳定浮到当时最前面，再尝试拿前台焦点。
fn winlog(msg: &str) {
    use std::io::Write;
    let p = std::env::temp_dir().join("vmsettings-window.log");
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(&p) {
        let _ = writeln!(f, "[{}] {}", now_clock(), msg);
    }
}

/// 抢前台：本进程不是前台进程时 SetForegroundWindow 会被系统拒绝，
/// 先用 AttachThreadInput 挂到当前前台线程，再模拟一次 ALT 抬起取得前台设置权限，
/// 然后 BringWindowToTop + SetForegroundWindow + SetFocus。
fn force_foreground(hwnd: HWND) {
    unsafe {
        let fg = GetForegroundWindow();
        let tid = GetWindowThreadProcessId(fg, None);
        let cur = GetCurrentThreadId();
        let mut attached = false;
        if tid != 0 && tid != cur && AttachThreadInput(cur, tid, true).as_bool() {
            attached = true;
        }
        keybd_event(0x12, 0, KEYEVENTF_KEYUP, 0);
        let _ = BringWindowToTop(hwnd);
        let fgok = SetForegroundWindow(hwnd).as_bool();
        let _ = SetFocus(Some(hwnd));
        if attached {
            let _ = AttachThreadInput(cur, tid, false);
        }
        let now = GetForegroundWindow();
        winlog(&format!(
            "force_foreground attached={} fgok={} foreground_is_us={}",
            attached,
            fgok,
            now == hwnd
        ));
    }
}

fn raise(hwnd: HWND) {
    unsafe {
        let topmost = HWND(-1isize as *mut c_void);
        let before = GetWindowLongW(hwnd, GWL_EXSTYLE);
        let _ = SetWindowPos(hwnd, Some(topmost), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
        let _ = ShowWindow(hwnd, SW_SHOW);
        force_foreground(hwnd);
        let after = GetWindowLongW(hwnd, GWL_EXSTYLE);
        winlog(&format!(
            "raise ex_before=0x{:X} ex_after=0x{:X} topmost={} foreground_is_us={}",
            before,
            after,
            (after & 0x8) != 0,
            GetForegroundWindow() == hwnd
        ));
    }
}

/// 收起窗口：必须先退出 TOPMOST，否则隐藏后层级标记会留在窗口上。
fn conceal(hwnd: HWND) {
    unsafe {
        let notopmost = HWND(-2isize as *mut c_void);
        let _ = SetWindowPos(hwnd, Some(notopmost), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        let _ = ShowWindow(hwnd, SW_HIDE);
    }
}

/// 把设置窗口摆到当前显示器工作区的最上方（水平居中，不改尺寸）。
fn place_top(hwnd: HWND) {
    unsafe {
        let mon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
        let mut mi = MONITORINFO {
            cbSize: std::mem::size_of::<MONITORINFO>() as u32,
            ..Default::default()
        };
        let _ = GetMonitorInfoW(mon, &mut mi);
        if mi.rcWork.right <= mi.rcWork.left {
            return;
        }
        let mut wr = RECT::default();
        let _ = GetWindowRect(hwnd, &mut wr);
        let w = wr.right - wr.left;
        let h = wr.bottom - wr.top;
        if w <= 0 || h <= 0 {
            return;
        }
        let rc = mi.rcWork;
        let x = rc.left + ((rc.right - rc.left) - w) / 2;
        let _ = SetWindowPos(hwnd, None, x, rc.top, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
    }
}

/// 标签栏点击：命中返回 true（页面不再收到这次点击）。
fn on_click(x: i32, y: i32) -> bool {
    let a = app();
    let b = a.independent_button;
        if x >= b.left && x < b.right && y >= b.top && y < b.bottom {
            if !a.independent {
                if a.handed_off { return true; }
                let exe = std::env::current_exe();
                let mutex = independent_mutex_name(&a.rime_dir);
                // 把原窗口的位置原样交给独立窗口：原窗口退出后，新窗口在同一矩形覆盖弹出。
                let mut wr = RECT::default();
                let rect_arg = if unsafe { GetWindowRect(a.hwnd, &mut wr) }.is_ok() {
                    format!("--rect={},{},{},{}", wr.left, wr.top, wr.right, wr.bottom)
                } else {
                    String::new()
                };
                let result = exe.ok().map(|exe| {
                    let mut cmd = std::process::Command::new(exe);
                    cmd.arg("--independent").arg("--show").arg("--tab").arg(a.cur.to_string())
                        .arg("--rime").arg(&a.rime_dir).arg("--mutex").arg(mutex);
                    if !rect_arg.is_empty() {
                        cmd.arg(rect_arg);
                    }
                    cmd.spawn()
                });
                a.status = match result {
                    Some(Ok(_)) => {
                        a.handed_off = true;
                        conceal(a.hwnd);
                        "已在原位置打开独立设置".into()
                    },
                    Some(Err(e)) => { a.handed_off = false; format!("独立窗口启动失败：{}", e) },
                    None => { a.handed_off = false; "独立窗口启动失败：无法定位程序".into() },
                };
            a.status_ok = a.status.starts_with("已在");
            a.status_err = !a.status_ok;
            unsafe { let _ = InvalidateRect(Some(a.hwnd), None, false); }
        }
        return true;
    }
    for i in 0..a.tab_rects.len() {
        let r = a.tab_rects[i];
        if x >= r.left && x < r.right && y >= r.top && y < r.bottom {
            if i != a.cur {
                a.switch_tab(i);
            }
            return true;
        }
    }
    false
}

fn in_viewport(x: i32, y: i32) -> bool {
    let a = app();
    if x < 0 || y < 0 || x >= a.viewport.right || y >= a.viewport.bottom {
        return false;
    }
    // 扣掉标签栏与状态条：页面只关心内容区。
    // 原来用的是 a.viewport.top（恒为 0），等于把标签栏那条 40px 也当成了页面命中区，
    // 结果点标签之间的空隙、点标签右侧空白都会落到页面控件上（页面在 y<40 也有命中框时误触发）。
    let top = scale(40, a.dpi);
    let bottom = a.viewport.bottom - scale(26, a.dpi);
    y >= top && y < bottom
}

/// 统一的事件派发：建一个临时 Ctx，事件返回后把状态合并回 App。
fn page_event<R>(f: impl FnOnce(&mut Box<dyn Page>, &mut Ctx) -> R) -> R {
    let a = app();
    let idx = a.cur;
    let mut ctx = Ctx {
        hwnd: a.hwnd,
        dpi: a.dpi,
        rime: a.rime_dir.clone(),
        fonts: a.fonts,
        status: String::new(),
        status_ok: false,
        status_err: false,
        quit: false,
        tab_request: None,
    };
    let r = f(&mut a.pages[idx], &mut ctx);
    if !ctx.status.is_empty() {
        a.status = ctx.status.clone();
        a.status_ok = ctx.status_ok;
        a.status_err = ctx.status_err;
    }
    if let Some(t) = ctx.tab_request {
        a.switch_tab(t);
    }
    if ctx.quit {
        unsafe {
            let _ = DestroyWindow(a.hwnd);
        }
    }
    r
}

impl App {
    pub fn switch_tab(&mut self, idx: usize) {
        if idx >= self.pages.len() || idx == self.cur {
            return;
        }
        let old = self.cur;
        self.pages[old].set_visible(false);
        self.cur = idx;
        self.pages[idx].set_visible(true);
        let hwnd = self.hwnd;
        let dpi = self.dpi;
        let rime = self.rime_dir.clone();
        let fonts = self.fonts;
        let mut ctx = Ctx {
            hwnd,
            dpi,
            rime,
            fonts,
            status: String::new(),
            status_ok: false,
            status_err: false,
            quit: false,
            tab_request: None,
        };
        self.pages[idx].on_show(&mut ctx);
        relayout_and_invalidate();
    }
}

fn paint(hwnd: HWND) {
    unsafe {
        let mut ps = PAINTSTRUCT::default();
        let hdc = BeginPaint(hwnd, &mut ps);
        let a = app();
        if a.viewport.right <= 0 || a.viewport.bottom <= 0 {
            a.viewport = client_rect(hwnd);
            relayout_and_invalidate();
        }
        let w = a.viewport.right;
        let h = a.viewport.bottom;
        // 双缓冲
        let mdc = CreateCompatibleDC(Some(hdc));
        let bmp = CreateCompatibleBitmap(hdc, w.max(1), h.max(1));
        let ob = SelectObject(mdc, bmp.into());
        let d = Draw::new(mdc);
        d.fill(rect(0, 0, w, h), BG);
        if !PAINT_LOGGED.swap(true, Ordering::SeqCst) {
            winlog(&format!(
                "paint w={} h={} tabs={} dpi={} cur={}",
                w,
                h,
                a.tab_rects.len(),
                a.dpi,
                a.cur
            ));
        }

        // 标签栏
        for (i, t) in a.tabs.iter().enumerate() {
            let r = a.tab_rects[i];
            let active = i == a.cur;
            if active {
                d.round_rect(r, scale(15, a.dpi), TAB_PILL, None);
                d.text_left(
                    rect(r.left + scale(17, a.dpi), r.top, r.right, r.bottom),
                    t,
                    a.fonts.tab,
                    TEXT,
                );
            } else {
                if a.hover_tab == i as i32 {
                    d.round_rect(r, scale(15, a.dpi), TAB_HOVER_BG, None);
                }
                d.text_left(
                    rect(r.left + scale(17, a.dpi), r.top, r.right, r.bottom),
                    t,
                    a.fonts.tab,
                    SUB,
                );
            }
        }

        // 右上角独立窗口入口：启动第二个独立进程打开设置，不抢占主面板的互斥体与 flag。
        let ib = a.independent_button;
        if ib.right > ib.left {
            d.round_rect(ib, scale(15, a.dpi), if a.independent { TAB_PILL } else { TAB_HOVER_BG }, None);
            d.text_left(
                rect(ib.left + scale(13, a.dpi), ib.top, ib.right, ib.bottom),
                if a.independent { "✓ 已独立打开" } else { "↗ 独立窗口" },
                a.fonts.hint,
                if a.independent { TEXT } else { SUB },
            );
        }

        // 页面内容
        let vp = a.viewport;
        let idx = a.cur;
        a.pages[idx].paint(&d, vp);

        // 状态条
        let sb_top = h - scale(26, a.dpi);
        d.fill(rect(0, sb_top, w, h), (243, 243, 245));
        d.hline(0, w, sb_top, STROKE);
        d.text_left(
            rect(scale(20, a.dpi), sb_top, w - scale(120, a.dpi), h),
            &a.status,
            a.fonts.hint,
            if a.status_err { DANGER } else if a.status_ok { OK_TEXT } else { SUB },
        );
        let clk = a.clock.clone();
        d.text_right(
            rect(scale(20, a.dpi), sb_top, w - scale(20, a.dpi), h),
            &format!("已打开 · {}", clk),
            a.fonts.hint,
            TERT,
        );

        let _ = windows::Win32::Graphics::Gdi::BitBlt(hdc, 0, 0, w, h, Some(mdc), 0, 0, SRCCOPY);
        SelectObject(mdc, ob);
        let _ = DeleteObject(bmp.into());
        let _ = DeleteDC(mdc);
        let _ = EndPaint(hwnd, &ps);
    }
}

fn main() {
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }
    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut rime: Option<String> = None;
    let mut show_now = false;
    let mut tab: i32 = -1;
    let mut no_mutex = false;
    let mut independent = false;
    let mut mutex_explicit = false;
    let mut restart_overlay = false;
    // 独立窗口继承原窗口矩形；不传则保持原来的居中显示。
    let mut restore_rect: Option<RECT> = None;
    // 单实例互斥体名。默认与 Rime(Weasel) 线一致；文枢线用 --mutex WenshuVMenuSettingsGui，
    // 让两条线的面板各占一个互斥体、互不顶掉（对齐 C# Program.cs 的 --mutex）。
    let mut mutex_name = String::from("RimeVMenuSettingsGui");
    let mut i = 0;
    while i < args.len() {
        let lo = args[i].to_lowercase();
        if lo == "--rime" && i + 1 < args.len() {
            rime = Some(args[i + 1].clone());
            i += 2;
            continue;
        } else if lo == "--show" || lo == "-show" || lo == "-shownow" {
            show_now = true;
        } else if lo == "--independent" {
            independent = true;
        } else if lo == "--nomutex" {
            // 仅开发自测：绕过单实例互斥体（正式启动不要带）
            no_mutex = true;
        } else if lo == "--restart-overlay" || lo == "-restart-overlay" {
            // 与 C# Program.cs 兼容：语音输入-悬浮球.bat 以此入口拉起/重启悬浮球，
            // 拉起成功后立即退出（不常驻、不抢面板互斥体）。
            restart_overlay = true;
        } else if lo == "--mutex" && i + 1 < args.len() {
            mutex_name = args[i + 1].clone();
            mutex_explicit = true;
            i += 2;
            continue;
        } else if lo == "--hotkeytest" || lo == "-hotkeytest" {
            // 与 C# Program.cs:71 一致：跑快捷键自检、打印结果、立即退出（不占互斥体、不建窗口）
            std::process::exit(pages::voice::cli_hotkey_selftest());
        } else if lo == "--pacetest" || lo == "-pacetest" {
            // 与 C# Program.cs:74 一致：替换预览时长的刻度换算/夹紧/解析自检
            std::process::exit(pages::voice::cli_pace_selftest());
        } else if lo == "--tab" && i + 1 < args.len() {
            tab = args[i + 1].parse().unwrap_or(-1);
            i += 2;
            continue;
        } else if let Some(v) = args[i].strip_prefix("--rect=") {
            let p: Vec<i32> = v.split(',').filter_map(|x| x.trim().parse().ok()).collect();
            if p.len() == 4 && p[2] > p[0] && p[3] > p[1] {
                restore_rect = Some(RECT { left: p[0], top: p[1], right: p[2], bottom: p[3] });
            }
        }
        i += 1;
    }
    let rime_dir = resolve_rime_dir(rime.as_deref());
    if independent && !mutex_explicit {
        mutex_name = independent_mutex_name(&rime_dir);
    }

    // --restart-overlay：只负责重启语音悬浮球，完毕即退出（对齐 C# OverlayProcess.Restart）。
    // 不建窗口、不抢 RimeVMenuSettingsGui 互斥体，避免与常驻面板互相顶掉。
    if restart_overlay {
        std::process::exit(pages::voice::cli_restart_overlay(&rime_dir));
    }

    unsafe {
        let mname = wide(&mutex_name);
        SetLastError(WIN32_ERROR(0));
        let m = CreateMutexW(None, true, PCWSTR(mname.as_ptr()));
        let err = GetLastError();
        let first = no_mutex || (m.is_ok() && err.0 != 183u32);
        FIRST_INSTANCE.store(first, Ordering::SeqCst);
        if !first {
            if show_now {
                let flag = settings_flag_file(&rime_dir, independent);
                // 重复打开时把目标页一起带给已存在的实例，否则 cmd=1 的 tab=usize::MAX
                // 会让独立窗口只回到前台、不切换到按钮所在页。
                let payload = if tab >= 0 { format!("tab:{}", tab) } else { "open".to_string() };
                let _ = std::fs::write(flag, payload);
            }
            return;
        }
    }

    let hinst = unsafe { GetModuleHandleW(None) }.unwrap();
    let cls = w!("VMenuSettingsRsMain");
    unsafe {
        let wc = WNDCLASSW {
            style: CS_HREDRAW | CS_VREDRAW | CS_DBLCLKS,
            lpfnWndProc: Some(wndproc),
            hInstance: hinst.into(),
            hIcon: LoadIconW(Some(hinst.into()), PCWSTR(1 as *const u16)).unwrap_or_default(),
            hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(),
            lpszClassName: cls,
            ..Default::default()
        };
        RegisterClassW(&wc);
    }

    let tabs: Vec<&'static str> = vec![
        "剪贴板历史",
        "常用语",
        "词库管理",
        "设置与缓存",
        "语音输入",
        "防误触",
        "Nova 调试",
    ];
    let pages: Vec<Box<dyn Page>> = vec![
        Box::new(pages::clipboard::ClipboardPage::new(&rime_dir)),
        Box::new(pages::phrases::PhrasesPage::new(&rime_dir)),
        Box::new(pages::dict::DictPage::new(&rime_dir)),
        Box::new(pages::settings::SettingsPage::new(&rime_dir)),
        Box::new(pages::voice::VoicePage::new(&rime_dir)),
        Box::new(pages::antimiss::AntiMissPage::new(&rime_dir)),
        Box::new(pages::nova::NovaPage::new(&rime_dir)),
    ];
    let app_box = Box::new(App {
        hwnd: HWND::default(),
        dpi: 96,
        fonts: unsafe { Fonts::new(96) },
        rime_dir: rime_dir.clone(),
        tabs,
        cur: if tab >= 0 && (tab as usize) < 7 { tab as usize } else { 0 },
        pages,
        hover_tab: -1,
        status: "已打开".into(),
        status_ok: false,
        status_err: false,
        clock: now_clock(),
        viewport: RECT::default(),
        tab_rects: Vec::new(),
        independent,
        independent_button: RECT::default(),
        handed_off: false,
    });
    let raw = Box::into_raw(app_box);
    unsafe {
        // 本进程是 PER_MONITOR_AWARE_V2：CreateWindowExW 收物理像素，必须按系统 DPI 放大，
        // 否则在 150% 缩放下窗口只有 976 物理像素宽（看起来极小）。布局内部一律用 sc() 缩放。
        let sd = { let v = GetDpiForSystem() as i32; if v > 0 { v } else { 96 } };
        let (ww, wh) = (976 * sd / 96, 659 * sd / 96);
        let title_main = wide("文枢输入法 · 可视化设置");
        let title_independent = wide("文枢输入法 · 独立设置");
        let title = if independent { title_independent.as_ptr() } else { title_main.as_ptr() };
        let ex_style = if independent { WINDOW_EX_STYLE::default() } else { WS_EX_TOPMOST };
        let hwnd = CreateWindowExW(
            ex_style,
            cls,
            PCWSTR(title),
            WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            ww,
            wh,
            None,
            None,
            Some(hinst.into()),
            Some(raw as *const c_void),
        )
        .unwrap();
        let a = app();
        a.hwnd = hwnd;
        a.pages[a.cur].set_visible(true);
        if independent {
            // 独立设置窗口是普通层级的可持久窗口：外部点击不收起，但用户可以正常切换/最小化/关闭。
            if let Some(rc) = restore_rect {
                let _ = SetWindowPos(hwnd, None, rc.left, rc.top, rc.right - rc.left, rc.bottom - rc.top, SWP_NOZORDER | SWP_NOACTIVATE);
            }
            let _ = ShowWindow(hwnd, SW_SHOW);
            force_foreground(hwnd);
        } else {
            place_top(hwnd);
            // 初始可见性：常驻进程默认隐藏（与 C# 版一致：开机自启不弹窗）
            if show_now {
                raise(hwnd);
            }
        }
        spawn_flag_watcher(hwnd, rime_dir.clone(), independent);
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).into() {
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}

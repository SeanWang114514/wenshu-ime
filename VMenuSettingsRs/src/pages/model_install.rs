// 只安装本地 llama-server 可用的同版本 Qwen3-ASR + 音频投影器。
use crate::gdi::make_font;
use crate::pages::ui;
use std::ffi::{c_void, OsString};
use std::fs;
use std::os::windows::ffi::{OsStrExt, OsStringExt};
use std::os::windows::fs::OpenOptionsExt;
use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};

use windows::core::{w, PCWSTR};
use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows::Win32::Graphics::Gdi::{DeleteObject, COLOR_WINDOW, HBRUSH, HFONT};
use windows::Win32::Storage::FileSystem::{MoveFileW, FILE_SHARE_READ};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::SystemInformation::GetSystemDirectoryW;
use windows::Win32::System::Threading::CREATE_NO_WINDOW;
use windows::Win32::UI::Input::KeyboardAndMouse::EnableWindow;
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::Win32::UI::WindowsAndMessaging::{
    LBN_SELCHANGE, LBS_HASSTRINGS, LBS_NOTIFY, LB_ADDSTRING, LB_GETCURSEL, LB_SETCURSEL,
};

pub struct ModelChoice {
    pub dir: String,
}

struct Asset {
    name: &'static str,
    bytes: u64,
    sha256: &'static str,
}

struct ModelEntry {
    id: &'static str,
    name: &'static str,
    repo: &'static str,
    revision: &'static str,
    files: [Asset; 2],
}

// Hugging Face /api/models/{repo}/revision/{revision}?blobs=true: LFS size + SHA-256.
static CATALOG: &[ModelEntry] = &[
    ModelEntry {
        id: "asr.qwen3-0.6b-gguf",
        name: "Qwen3-ASR 0.6B · Q8_0",
        repo: "ggml-org/Qwen3-ASR-0.6B-GGUF",
        revision: "b98bf4381df3b400b929dcaff0dc83b6dafe221b",
        files: [
            Asset {
                name: "Qwen3-ASR-0.6B-Q8_0.gguf",
                bytes: 804749536,
                sha256: "05c9e10cecb37f6fc0cac0e786195dba82f12c15021f0b8a09473dbf3b6f090d",
            },
            Asset {
                name: "mmproj-Qwen3-ASR-0.6B-Q8_0.gguf",
                bytes: 214392544,
                sha256: "3b5e371a03e7d14bc1b5a66f38ff3c5eec3a99b3f96deb72b3814da9adafb16d",
            },
        ],
    },
    ModelEntry {
        id: "asr.qwen3-1.7b-gguf",
        name: "Qwen3-ASR 1.7B · Q8_0",
        repo: "ggml-org/Qwen3-ASR-1.7B-GGUF",
        revision: "3b2c29585c2180452ccb14d3b6b58127f352400d",
        files: [
            Asset {
                name: "Qwen3-ASR-1.7B-Q8_0.gguf",
                bytes: 2165035232,
                sha256: "cd5f5ce9d7c9c03ff47d54d7f2726e63a39e61e3001640c5d08b6e4d3aed1e6d",
            },
            Asset {
                name: "mmproj-Qwen3-ASR-1.7B-Q8_0.gguf",
                bytes: 355709376,
                sha256: "24eaf9a96fa94fe36ed0c1de68d44cccdb3f2229ee614e5b1b5bab951bc37883",
            },
        ],
    },
];

const ID_LIST: u16 = 11;
const ID_DETAIL: u16 = 12;
const ID_DOWNLOAD: u16 = 101;
const ID_VERIFY: u16 = 102;
const ID_OPEN: u16 = 103;
const ID_CLOSE: u16 = 2; // IDCANCEL

struct State {
    hwnd: HWND,
    job: Option<Job>,
    list: HWND,
    detail: HWND,
    sel: usize,
    result: Option<ModelChoice>,
    done: bool,
}

static mut MODEL_STATE: *mut State = std::ptr::null_mut();

unsafe fn st() -> &'static mut State {
    &mut *MODEL_STATE
}

fn wide(s: &str) -> Vec<u16> {
    let mut v: Vec<u16> = s.encode_utf16().collect();
    v.push(0);
    v
}

fn model_dir(id: &str) -> Result<PathBuf, String> {
    let base = std::env::var("LOCALAPPDATA")
        .map(PathBuf::from)
        .map_err(|_| "无法读取 LOCALAPPDATA")?;
    if !base.is_absolute() {
        return Err("LOCALAPPDATA 不是绝对路径".into());
    }
    Ok(base.join("WenshuInput").join("Models").join(id))
}

fn set_detail(s: &State) {
    let e = &CATALOG[s.sel];
    let dir = model_dir(e.id)
        .map(|p| p.display().to_string())
        .unwrap_or_else(|err| err);
    let mut text = format!("{}\r\n本地识别需要支持 Qwen3-ASR 的 llama-server.exe（不含在模型中）。下载仅访问 Hugging Face，不更改语音后端。\r\n\r\n仓库：{} · Apache-2.0\r\n修订：{}\r\n本地目录：{}\r\n", e.name, e.repo, e.revision, dir);
    for a in &e.files {
        text.push_str(&format!(
            "\r\n{} · {} 字节\r\nSHA-256：{}\r\n",
            a.name, a.bytes, a.sha256
        ));
    }
    text.push_str("\r\n下载可续传 .part；已有文件可离线校验。两项通过后自动选用此目录。关闭窗口会取消操作并保留进度。");
    unsafe {
        let _ = SetWindowTextW(s.detail, PCWSTR(wide(&text).as_ptr()));
    }
}

fn system_command(exe: &str) -> Result<Command, String> {
    let mut buf = [0u16; 512];
    let n = unsafe { GetSystemDirectoryW(Some(&mut buf)) } as usize;
    if n == 0 || n >= buf.len() {
        return Err("无法定位 Windows 系统目录".into());
    }
    let mut cmd = Command::new(PathBuf::from(OsString::from_wide(&buf[..n])).join(exe));
    cmd.creation_flags(CREATE_NO_WINDOW.0)
        .stdin(Stdio::null())
        .stderr(Stdio::null());
    Ok(cmd)
}

fn size(path: &Path) -> Result<Option<u64>, String> {
    match fs::symlink_metadata(path) {
        Ok(m) if m.is_file() => Ok(Some(m.len())),
        Ok(_) => Err(format!("不是普通文件：{}", path.display())),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(format!("无法读取 {}：{}", path.display(), e)),
    }
}

// 每次只运行一个系统工具；窗口定时器推进，关闭时终止并回收当前子进程。
struct Job {
    dir: PathBuf,
    online: bool,
    staged: Vec<(PathBuf, PathBuf)>,
    verifying: Vec<fs::File>,
    index: usize,
    downloading: bool,
    child: Option<Child>,
    _lock: fs::File,
}

impl Drop for Job {
    fn drop(&mut self) {
        if let Some(child) = &mut self.child {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

impl Job {
    fn new(dir: PathBuf, online: bool) -> Result<Self, String> {
        if online {
            fs::create_dir_all(&dir).map_err(|e| format!("无法创建模型目录：{e}"))?;
        }
        let lock = fs::File::options()
            .write(true)
            .create(true)
            .truncate(false)
            .share_mode(0)
            .open(dir.join(".install.lock"))
            .map_err(|e| {
                format!(
                    "请检查模型目录是否存在、可写或被其他安装窗口占用。\n{}\n{e}",
                    dir.display()
                )
            })?;
        Ok(Self {
            dir,
            online,
            staged: Vec::new(),
            verifying: Vec::new(),
            index: 0,
            downloading: false,
            child: None,
            _lock: lock,
        })
    }

    fn advance(&mut self, e: &ModelEntry) -> Result<bool, String> {
        if let Some(child) = &mut self.child {
            let Some(status) = child.try_wait().map_err(|err| err.to_string())? else {
                return Ok(false);
            };
            let child = self.child.take().unwrap();
            let a = &e.files[self.index];
            if !status.success() {
                let action = if self.downloading {
                    "下载失败，已保留进度，可重试"
                } else {
                    "certutil 校验失败"
                };
                return Err(format!("{}：{action}（{status}）", a.name));
            }
            if !self.downloading {
                let out = child.wait_with_output().map_err(|err| err.to_string())?;
                if !String::from_utf8_lossy(&out.stdout)
                    .lines()
                    .any(|line| line.trim().replace(' ', "").eq_ignore_ascii_case(a.sha256))
                {
                    return Err(format!(
                        "{} 的 SHA-256 不符。未覆盖已有文件，请移走损坏的文件或 .part 再试。\n{}",
                        a.name,
                        self.dir.display()
                    ));
                }
                self.index += 1;
            }
        }
        if self.index == e.files.len() {
            self.verifying.clear();
            // 两项都通过后再落位；MoveFileW 不会覆盖并发写入的正式文件。
            for (part, target) in &self.staged {
                let src: Vec<u16> = part.as_os_str().encode_wide().chain([0]).collect();
                let dst: Vec<u16> = target.as_os_str().encode_wide().chain([0]).collect();
                unsafe { MoveFileW(PCWSTR(src.as_ptr()), PCWSTR(dst.as_ptr())) }
                    .map_err(|err| format!("无法落位 {}：{err}", target.display()))?;
            }
            return Ok(true);
        }
        let a = &e.files[self.index];
        let target = self.dir.join(a.name);
        let part = self.dir.join(format!("{}.part", a.name));
        let existing = size(&target)?;
        let path = if existing.is_some() { &target } else { &part };
        let len = if let Some(n) = existing {
            n
        } else {
            size(&part)?.unwrap_or(0)
        };
        if len != a.bytes {
            if existing.is_some() || len > a.bytes {
                return Err(format!(
                    "尺寸不符，未覆盖原文件，请移走后重试：\n{}",
                    path.display()
                ));
            }
            if !self.online || self.downloading {
                return Err(format!(
                    "文件缺失或不完整，请点击下载：\n{}",
                    path.display()
                ));
            }
            let url = format!(
                "https://huggingface.co/{}/resolve/{}/{}",
                e.repo, e.revision, a.name
            );
            self.child = Some(
                system_command("curl.exe")?
                    .args([
                        "-q",
                        "--fail",
                        "--location",
                        "--proto",
                        "=https",
                        "--proto-redir",
                        "=https",
                        "--max-filesize",
                        &a.bytes.to_string(),
                        "--retry",
                        "3",
                        "--connect-timeout",
                        "20",
                        "--speed-limit",
                        "1",
                        "--speed-time",
                        "60",
                        "-C",
                        "-",
                        "-o",
                    ])
                    .arg(&part)
                    .arg(url)
                    .stdout(Stdio::null())
                    .spawn()
                    .map_err(|err| format!("无法启动系统 curl.exe：{err}"))?,
            );
            self.downloading = true;
        } else {
            // 第一份校验完后第二份可能仍需下载；期间禁止改写或替换已验证的文件。
            self.verifying.push(
                fs::File::options()
                    .read(true)
                    .share_mode(FILE_SHARE_READ.0)
                    .open(path)
                    .map_err(|err| format!("无法锁定待校验文件 {}：{err}", path.display()))?,
            );
            self.child = Some(
                system_command("certutil.exe")?
                    .arg("-hashfile")
                    .arg(path)
                    .arg("SHA256")
                    .stdout(Stdio::piped())
                    .spawn()
                    .map_err(|err| format!("无法启动系统 certutil.exe：{err}"))?,
            );
            if existing.is_none() {
                self.staged.push((part, target));
            }
            self.downloading = false;
        }
        Ok(false)
    }
}

fn refresh_sel(s: &mut State) {
    unsafe {
        let i = SendMessageW(s.list, LB_GETCURSEL, Some(WPARAM(0)), Some(LPARAM(0))).0;
        if i >= 0 && (i as usize) < CATALOG.len() {
            s.sel = i as usize;
            set_detail(s);
        }
    }
}

unsafe fn close_dialog(s: &mut State) {
    s.done = true;
    s.job = None;
    let _ = KillTimer(Some(s.hwnd), 1);
    let _ = DestroyWindow(s.hwnd);
}

unsafe fn busy(s: &State, on: bool) {
    for id in [ID_LIST, ID_DOWNLOAD, ID_VERIFY] {
        if let Ok(h) = GetDlgItem(Some(s.hwnd), id as i32) {
            let _ = EnableWindow(h, !on);
        }
    }
}

unsafe fn step(s: &mut State, start: Option<bool>) -> Result<(), String> {
    let e = &CATALOG[s.sel];
    if let Some(online) = start {
        if s.job.is_some() {
            return Ok(());
        }
        let dir = model_dir(e.id)?;
        if CATALOG
            .iter()
            .any(|other| other.id != e.id && other.files.iter().all(|a| dir.join(a.name).is_file()))
        {
            return Err(format!(
                "目录中已有其他档位的完整模型，请分开存放：\n{}",
                dir.display()
            ));
        }
        s.job = Some(Job::new(dir, online)?);
        if SetTimer(Some(s.hwnd), 1, 300, None) == 0 {
            return Err("无法启动下载进度计时器".into());
        }
        busy(s, true);
    }
    let Some(job) = &mut s.job else { return Ok(()) };
    if job.advance(e)? {
        s.result = Some(ModelChoice {
            dir: job.dir.to_string_lossy().into_owned(),
        });
        close_dialog(s);
    } else {
        let a = &e.files[job.index];
        let action = if job.downloading {
            let bytes = size(&job.dir.join(format!("{}.part", a.name)))?.unwrap_or(0);
            format!("正在下载 {:.1}%", 100.0 * bytes as f64 / a.bytes as f64)
        } else {
            "正在校验 SHA-256".into()
        };
        let text = format!(
            "{} / 2 · {action}\r\n{}\r\n\r\n点击取消可停止操作并保留 .part 供下次续传。",
            job.index + 1,
            a.name
        );
        let _ = SetWindowTextW(s.detail, PCWSTR(wide(&text).as_ptr()));
    }
    Ok(())
}

unsafe fn run_step(start: Option<bool>) {
    if let Err(err) = step(st(), start) {
        let hwnd = st().hwnd;
        let _ = KillTimer(Some(hwnd), 1);
        st().job = None;
        busy(st(), false);
        set_detail(st());
        let _ = MessageBoxW(
            Some(hwnd),
            PCWSTR(wide(&err).as_ptr()),
            w!("未安装模型"),
            MB_OK | MB_ICONERROR,
        );
    }
}

fn open_page(s: &State) {
    let e = &CATALOG[s.sel];
    let url = format!("https://huggingface.co/{}/tree/{}", e.repo, e.revision);
    unsafe {
        let _ = ShellExecuteW(
            Some(s.hwnd),
            w!("open"),
            PCWSTR(wide(&url).as_ptr()),
            None,
            None,
            SW_SHOWNORMAL,
        );
    }
}

unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    match msg {
        WM_CREATE => {
            MODEL_STATE = (*(lp.0 as *const CREATESTRUCTW)).lpCreateParams as *mut State;
            st().hwnd = hwnd;
            LRESULT(0)
        }
        WM_COMMAND => {
            let id = wp.0 as u16;
            let code = (wp.0 >> 16) as u16;
            if id == ID_LIST && st().job.is_none() && u32::from(code) == LBN_SELCHANGE {
                refresh_sel(st());
                return LRESULT(0);
            }
            match id {
                ID_DOWNLOAD => run_step(Some(true)),
                ID_VERIFY => run_step(Some(false)),
                ID_OPEN => open_page(st()),
                ID_CLOSE => close_dialog(st()),
                _ => {}
            }
            LRESULT(0)
        }
        WM_TIMER if wp.0 == 1 => {
            run_step(None);
            LRESULT(0)
        }
        WM_CLOSE => {
            close_dialog(st());
            LRESULT(0)
        }
        WM_DESTROY => LRESULT(0),
        _ => DefWindowProcW(hwnd, msg, wp, lp),
    }
}

fn make_control(
    parent: HWND,
    class: &windows::core::PCWSTR,
    text: &str,
    style: WINDOW_STYLE,
    r: RECT,
    id: u16,
    font: HFONT,
) -> HWND {
    unsafe {
        let h = CreateWindowExW(
            WINDOW_EX_STYLE::default(),
            *class,
            PCWSTR(wide(text).as_ptr()),
            style,
            r.left,
            r.top,
            r.right - r.left,
            r.bottom - r.top,
            Some(parent),
            Some(HMENU(id as usize as *mut c_void)),
            Some(GetModuleHandleW(None).unwrap().into()),
            None,
        )
        .unwrap_or_default();
        let _ = SendMessageW(
            h,
            WM_SETFONT,
            Some(WPARAM(font.0 as usize)),
            Some(LPARAM(1)),
        );
        h
    }
}

pub fn show(owner: HWND, dpi: i32) -> Option<ModelChoice> {
    unsafe {
        let hinst = GetModuleHandleW(None).unwrap();
        let cls = w!("WenshuModelInstall");
        let wc = WNDCLASSW {
            style: CS_HREDRAW | CS_VREDRAW,
            lpfnWndProc: Some(wndproc),
            hInstance: hinst.into(),
            hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(),
            hbrBackground: HBRUSH((COLOR_WINDOW.0 + 1) as usize as *mut c_void),
            lpszClassName: cls,
            ..Default::default()
        };
        RegisterClassW(&wc);
        let s = |v: i32| ui::sc(v, dpi);
        let w = s(760);
        let h = s(520);
        let mut cr = rect(0, 0, w, h);
        let _ = AdjustWindowRectEx(
            &mut cr,
            WS_POPUP | WS_CAPTION | WS_SYSMENU,
            false,
            WINDOW_EX_STYLE::default(),
        );
        let font = make_font(s(12), false, "Microsoft YaHei UI");
        let mut state = Box::new(State {
            hwnd: HWND::default(),
            job: None,
            list: HWND::default(),
            detail: HWND::default(),
            sel: 0,
            result: None,
            done: false,
        });
        MODEL_STATE = &mut *state as *mut State;
        let hwnd = CreateWindowExW(
            WINDOW_EX_STYLE::default(),
            cls,
            PCWSTR(wide("模型安装 · 文枢语音后台").as_ptr()),
            WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_CLIPCHILDREN,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            cr.right - cr.left,
            cr.bottom - cr.top,
            Some(owner),
            None,
            Some(hinst.into()),
            Some(&mut *state as *mut State as *const c_void),
        )
        .unwrap_or_default();
        if hwnd.0.is_null() {
            let _ = DeleteObject(font.into());
            MODEL_STATE = std::ptr::null_mut();
            return None;
        }
        let list_bits = (WS_CHILD.0 | WS_VISIBLE.0 | WS_BORDER.0 | WS_VSCROLL.0 | WS_TABSTOP.0)
            as i32
            | LBS_NOTIFY
            | LBS_HASSTRINGS;
        let list_style = WINDOW_STYLE(list_bits as u32);
        state.list = make_control(
            hwnd,
            &w!("LISTBOX"),
            "",
            list_style,
            rect(s(16), s(16), s(300), s(430)),
            ID_LIST,
            font,
        );
        let detail_bits = WS_CHILD.0 | WS_VISIBLE.0 | WS_BORDER.0 | WS_VSCROLL.0 | 0x0004 | 0x0800;
        state.detail = make_control(
            hwnd,
            &w!("EDIT"),
            "",
            WINDOW_STYLE(detail_bits),
            rect(s(316), s(16), s(744), s(430)),
            ID_DETAIL,
            font,
        );
        let btn = |text: &str, id: u16, x: i32| {
            make_control(
                hwnd,
                &w!("BUTTON"),
                text,
                WINDOW_STYLE(WS_CHILD.0 | WS_VISIBLE.0 | WS_TABSTOP.0),
                rect(x, s(446), x + s(140), s(480)),
                id,
                font,
            )
        };
        btn("下载并选用", ID_DOWNLOAD, s(16));
        btn("离线校验并选用", ID_VERIFY, s(166));
        btn("打开模型页", ID_OPEN, s(316));
        btn("取消", ID_CLOSE, s(466));
        for e in CATALOG.iter() {
            let label = format!(
                "{}  |  {:.2} GB",
                e.name,
                e.files.iter().map(|a| a.bytes).sum::<u64>() as f64 / 1e9
            );
            let buf = wide(&label);
            let _ = SendMessageW(
                state.list,
                LB_ADDSTRING,
                Some(WPARAM(0)),
                Some(LPARAM(buf.as_ptr() as isize)),
            );
        }
        let _ = SendMessageW(state.list, LB_SETCURSEL, Some(WPARAM(0)), Some(LPARAM(0)));
        set_detail(&state);
        let _ = EnableWindow(owner, false);
        let _ = ShowWindow(hwnd, SW_SHOW);
        let _ = SetForegroundWindow(hwnd);
        let mut msg = MSG::default();
        while !state.done {
            let gm = GetMessageW(&mut msg, None, 0, 0);
            if gm.0 <= 0 {
                close_dialog(&mut state);
                if gm.0 == 0 {
                    PostQuitMessage(msg.wParam.0 as i32);
                }
                break;
            }
            if IsDialogMessageW(hwnd, &msg).as_bool() {
                continue;
            }
            let _ = TranslateMessage(&msg);
            let _ = DispatchMessageW(&msg);
        }
        let result = state.result;
        let _ = DeleteObject(font.into());
        let _ = EnableWindow(owner, true);
        let _ = SetForegroundWindow(owner);
        MODEL_STATE = std::ptr::null_mut();
        result
    }
}

fn rect(l: i32, t: i32, r: i32, b: i32) -> RECT {
    RECT {
        left: l,
        top: t,
        right: r,
        bottom: b,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn offline_pair_rejects_corruption_and_reuses_verified_files() {
        const HASH: &str = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
        let e = ModelEntry {
            files: ["Qwen3-ASR.gguf", "mmproj-test.gguf"].map(|name| Asset {
                name,
                bytes: 3,
                sha256: HASH,
            }),
            ..CATALOG[0]
        };
        let dir = std::env::temp_dir().join(format!("文枢 ASR {}", std::process::id()));
        fs::create_dir(&dir).unwrap();
        let main = dir.join(e.files[0].name);
        let proj = dir.join(e.files[1].name);
        let p1 = main.with_extension("gguf.part");
        let p2 = proj.with_extension("gguf.part");
        let check = || -> Result<(), String> {
            let mut job = Job::new(dir.clone(), false)?;
            while !job.advance(&e)? {
                job.child.as_mut().unwrap().wait().unwrap();
            }
            Ok(())
        };
        assert!(check().is_err());
        fs::write(&p1, b"abc").unwrap();
        fs::write(&p2, b"bad").unwrap();
        assert!(check().unwrap_err().contains("SHA-256"));
        assert!(!main.exists() && !proj.exists() && p1.exists());
        fs::write(&p2, b"abc").unwrap();
        let mut cancelled = Job::new(dir.clone(), false).unwrap();
        assert!(!cancelled.advance(&e).unwrap());
        assert!(Job::new(dir.clone(), false).is_err());
        assert!(fs::write(&p1, b"bad").is_err());
        drop(cancelled);
        assert!(!main.exists() && !proj.exists());
        check().unwrap();
        check().unwrap();
        assert!(main.is_file() && proj.is_file() && !p1.exists() && !p2.exists());
        fs::write(&main, b"bad").unwrap();
        fs::write(&p1, b"abc").unwrap();
        assert!(check().is_err());
        assert_eq!(fs::read(&main).unwrap(), b"bad");
        fs::remove_dir_all(dir).unwrap();
    }
}

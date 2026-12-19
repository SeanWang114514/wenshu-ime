#![windows_subsystem = "windows"]
use std::ffi::OsString;
use std::os::windows::ffi::OsStrExt;
use std::path::PathBuf;
use windows::core::{w, PCWSTR};
use windows::Win32::Foundation::{GetLastError, ERROR_ALREADY_EXISTS, HWND, LPARAM, WPARAM, HINSTANCE};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Threading::CreateMutexW;
use windows::Win32::UI::Shell::{
    Shell_NotifyIconW, ShellExecuteW, NOTIFYICONDATAW, NIF_ICON, NIF_MESSAGE, NIF_TIP,
    NIM_ADD, NIM_DELETE,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetMessageW,
    LoadImageW, PostQuitMessage, RegisterClassW, TranslateMessage, SW_SHOWNORMAL, CS_HREDRAW, CS_VREDRAW,
    HWND_MESSAGE, IMAGE_ICON, LR_LOADFROMFILE, MSG, WM_DESTROY, WM_LBUTTONUP,
    WNDCLASSW, WS_EX_NOACTIVATE,
};

const WM_TRAYICON: u32 = 0x8000 + 1;
const TRAY_ID: u32 = 1;

fn wide(p: &PathBuf) -> Vec<u16> {
    let s: OsString = p.as_os_str().to_os_string();
    s.encode_wide().chain(std::iter::once(0)).collect()
}

fn exe_dir() -> PathBuf {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|x| x.to_path_buf()))
        .unwrap_or_else(|| PathBuf::from("."))
}

fn log(msg: &str) {
    let p = exe_dir().join("wenshu-tray.log");
    use std::io::Write;
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(p) {
        let _ = writeln!(f, "{} {}", chrono_stamp(), msg);
    }
}

fn chrono_stamp() -> String {
    let d = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    let (h, m, s) = ((d / 3600) % 24, (d / 60) % 60, d % 60);
    format!("{:02}:{:02}:{:02}", h, m, s)
}

unsafe extern "system" fn wnd_proc(hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> windows::Win32::Foundation::LRESULT {
    match msg {
        WM_TRAYICON => {
            if (lparam.0 as u32 & 0xffff) == WM_LBUTTONUP {
                let exe = exe_dir().join("VMenuSettings.exe");
                if exe.is_file() {
                    let p = wide(&exe);
                    unsafe {
                        let _ = ShellExecuteW(
                            Some(hwnd),
                            w!("open"),
                            PCWSTR::from_raw(p.as_ptr()),
                            w!(""),
                            w!(""),
                            SW_SHOWNORMAL,
                        );
                    }
                    log("open VMenuSettings.exe");
                } else {
                    log(&format!("settings exe missing: {}", exe.display()));
                }
            }
            windows::Win32::Foundation::LRESULT(0)
        }
        WM_DESTROY => {
            let nid = NOTIFYICONDATAW {
                cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32,
                hWnd: hwnd,
                uID: TRAY_ID,
                ..Default::default()
            };
            unsafe {
                let _ = Shell_NotifyIconW(NIM_DELETE, &nid);
            }
            log("tray icon removed");
            PostQuitMessage(0);
            windows::Win32::Foundation::LRESULT(0)
        }
        _ => unsafe { DefWindowProcW(hwnd, msg, wparam, lparam) },
    }
}

fn main() {
    let mutex = unsafe { CreateMutexW(None, true, w!("Local\\WenshuTrayIcon_SingleInstance")) };
    match mutex {
        Ok(h) => {
            if unsafe { GetLastError() } == ERROR_ALREADY_EXISTS {
                log("another instance running, exit");
                return;
            }
            log("single-instance mutex acquired");
            // keep handle alive
            let _ = h;
        }
        Err(e) => {
            log(&format!("CreateMutexW failed: {:?}", e));
            return;
        }
    }

    let hmodule = unsafe { GetModuleHandleW(None) }.unwrap_or_default();
    let hinstance = HINSTANCE(hmodule.0);
    let class_name = w!("WenshuTrayIconClass");
    let wc = WNDCLASSW {
        style: CS_HREDRAW | CS_VREDRAW,
        lpfnWndProc: Some(wnd_proc),
        cbClsExtra: 0,
        cbWndExtra: 0,
        hInstance: hinstance.into(),
        hIcon: Default::default(),
        hCursor: Default::default(),
        hbrBackground: Default::default(),
        lpszMenuName: PCWSTR::null(),
        lpszClassName: class_name,
    };
    let atom = unsafe { RegisterClassW(&wc) };
    if atom == 0 {
        log("RegisterClassW failed");
        return;
    }

    let hwnd = unsafe {
        CreateWindowExW(
            WS_EX_NOACTIVATE,
            class_name,
            w!(""),
            Default::default(),
            0,
            0,
            0,
            0,
            Some(HWND_MESSAGE),
            None,
            Some(hinstance),
            None,
        )
    };
    let hwnd = match hwnd {
        Ok(h) => h,
        Err(e) => {
            log(&format!("CreateWindowExW failed: {:?}", e));
            return;
        }
    };

    // 包内图标优先：用户目录里可能残留旧版本图标，不能让它顶掉文枢品牌。
    let bundled = exe_dir().join("brand.ico");
    let icon_path = if bundled.is_file() {
        bundled
    } else {
        PathBuf::from(std::env::var("APPDATA").unwrap_or_default())
            .join("Wenshu")
            .join("brand.ico")
    };
    let icon = if icon_path.is_file() {
        let p = wide(&icon_path);
        unsafe {
            LoadImageW(
                None,
                PCWSTR::from_raw(p.as_ptr()),
                IMAGE_ICON,
                0,
                0,
                LR_LOADFROMFILE,
            )
        }
        .ok()
        .map(|h| windows::Win32::UI::WindowsAndMessaging::HICON(h.0))
    } else {
        None
    };

    let mut tip = [0u16; 128];
    for (i, c) in "文枢输入法".encode_utf16().enumerate() {
        if i + 1 < tip.len() {
            tip[i] = c;
        }
    }
    let flags = if icon.is_some() { NIF_ICON | NIF_MESSAGE | NIF_TIP } else { NIF_MESSAGE | NIF_TIP };
    let nid = NOTIFYICONDATAW {
        cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32,
        hWnd: hwnd,
        uID: TRAY_ID,
        uFlags: flags,
        uCallbackMessage: WM_TRAYICON,
        hIcon: icon.unwrap_or_default(),
        szTip: tip,
        ..Default::default()
    };
    let added = unsafe { Shell_NotifyIconW(NIM_ADD, &nid) };
    if !added.as_bool() {
        let err = unsafe { GetLastError() };
        log(&format!("Shell_NotifyIconW(NIM_ADD) failed err={:?} hwnd={:?} icon_null={} size={}", err, hwnd, icon.is_none(), std::mem::size_of::<NOTIFYICONDATAW>()));
        unsafe {
            let _ = DestroyWindow(hwnd);
        }
        return;
    }
    log(&format!("tray icon added from {}", icon_path.display()));

    let mut msg = MSG::default();
    loop {
        let r = unsafe { GetMessageW(&mut msg, None, 0, 0) };
        if r.0 < 0 || r.0 == 0 {
            break;
        }
        unsafe {
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
    log("message loop ended");
}
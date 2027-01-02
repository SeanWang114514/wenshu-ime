//! 全屏保护：任一显示器上出现非白名单应用的可见全屏窗口时暂停鼠标手势。

#[cfg_attr(not(windows), allow(dead_code))]
const FULLSCREEN_TOLERANCE_PX: i32 = 2;

#[cfg_attr(not(windows), allow(dead_code))]
pub(super) fn allowlist_matches(allowlist: &[String], image_path: &str) -> bool {
    let normalized = image_path.replace('/', "\\").to_lowercase();
    let name = normalized
        .rsplit('\\')
        .next()
        .unwrap_or(normalized.as_str());
    allowlist.iter().any(|entry| {
        let entry = entry.trim().replace('/', "\\").to_lowercase();
        !entry.is_empty() && (entry == normalized || entry == name)
    })
}

#[cfg_attr(not(windows), allow(dead_code))]
pub(super) fn rect_covers_monitor(
    client: (i32, i32, i32, i32),
    monitor: (i32, i32, i32, i32),
    tolerance: i32,
) -> bool {
    let (left, top, right, bottom) = client;
    let (monitor_left, monitor_top, monitor_right, monitor_bottom) = monitor;
    right > left
        && bottom > top
        && left <= monitor_left.saturating_add(tolerance)
        && top <= monitor_top.saturating_add(tolerance)
        && right >= monitor_right.saturating_sub(tolerance)
        && bottom >= monitor_bottom.saturating_sub(tolerance)
}

#[cfg_attr(not(windows), allow(dead_code))]
fn is_desktop_shell_class(class: &str) -> bool {
    matches!(
        class.to_ascii_lowercase().as_str(),
        "progman"
            | "workerw"
            | "shell_traywnd"
            | "shell_secondarytraywnd"
            | "applicationframewindow"
    )
}

#[cfg(windows)]
mod imp {
    use super::*;
    use std::mem::size_of;
    use windows::core::PWSTR;
    use windows::Win32::Foundation::{CloseHandle, BOOL, HMODULE, HWND, LPARAM, POINT, RECT};
    use windows::Win32::Graphics::Dwm::{DwmGetWindowAttribute, DWMWA_CLOAKED};
    use windows::Win32::Graphics::Gdi::{
        ClientToScreen, GetMonitorInfoW, MonitorFromWindow, MONITORINFO, MONITOR_DEFAULTTONEAREST,
    };
    use windows::Win32::System::Threading::{
        OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32,
        PROCESS_QUERY_LIMITED_INFORMATION,
    };
    use windows::Win32::UI::Accessibility::{SetWinEventHook, UnhookWinEvent, HWINEVENTHOOK};
    use windows::Win32::UI::WindowsAndMessaging::{
        EnumWindows, GetClassNameW, GetClientRect, GetWindowLongPtrW, GetWindowThreadProcessId,
        IsIconic, IsWindowVisible, EVENT_OBJECT_CLOAKED, EVENT_OBJECT_DESTROY, EVENT_OBJECT_HIDE,
        EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_SHOW, EVENT_OBJECT_UNCLOAKED,
        EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_MINIMIZEEND, EVENT_SYSTEM_MINIMIZESTART,
        EVENT_SYSTEM_MOVESIZEEND, GWL_EXSTYLE, OBJID_WINDOW, WINEVENT_OUTOFCONTEXT,
        WINEVENT_SKIPOWNPROCESS, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TRANSPARENT,
    };

    struct FullscreenScan<'a> {
        allowlist: &'a [String],
        own_process_id: u32,
        blocked: bool,
    }

    fn window_class(window: HWND) -> String {
        let mut buffer = [0u16; 128];
        let copied = unsafe { GetClassNameW(window, &mut buffer) };
        if copied <= 0 {
            return String::new();
        }
        String::from_utf16_lossy(&buffer[..copied as usize])
    }

    fn process_image_path(process_id: u32) -> Option<String> {
        let process =
            unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, process_id).ok()? };
        let mut stack_buf = [0u16; 1024];
        let mut length = stack_buf.len() as u32;
        let result = unsafe {
            QueryFullProcessImageNameW(
                process,
                PROCESS_NAME_WIN32,
                PWSTR(stack_buf.as_mut_ptr()),
                &mut length,
            )
        };
        let _ = unsafe { CloseHandle(process) };
        if result.is_err() || length == 0 {
            return None;
        }
        Some(String::from_utf16_lossy(&stack_buf[..length as usize]))
    }

    unsafe extern "system" fn scan_fullscreen(window: HWND, lparam: LPARAM) -> BOOL {
        let scan = &mut *(lparam.0 as *mut FullscreenScan);
        if window.0.is_null() || !IsWindowVisible(window).as_bool() || IsIconic(window).as_bool() {
            return BOOL(1);
        }
        let ex_style = GetWindowLongPtrW(window, GWL_EXSTYLE) as u32;
        if (ex_style & (WS_EX_TOOLWINDOW.0 | WS_EX_NOACTIVATE.0 | WS_EX_TRANSPARENT.0)) != 0 {
            return BOOL(1);
        }
        let mut cloaked = 0u32;
        if DwmGetWindowAttribute(
            window,
            DWMWA_CLOAKED,
            (&mut cloaked as *mut u32).cast(),
            size_of::<u32>() as u32,
        )
        .is_ok()
            && cloaked != 0
        {
            return BOOL(1);
        }
        if is_desktop_shell_class(&window_class(window)) {
            return BOOL(1);
        }
        let mut process_id = 0u32;
        GetWindowThreadProcessId(window, Some(&mut process_id));
        if process_id == 0 || process_id == scan.own_process_id {
            return BOOL(1);
        }
        let mut client = RECT::default();
        if GetClientRect(window, &mut client).is_err()
            || client.right <= client.left
            || client.bottom <= client.top
        {
            return BOOL(1);
        }
        let mut top_left = POINT {
            x: client.left,
            y: client.top,
        };
        let mut bottom_right = POINT {
            x: client.right,
            y: client.bottom,
        };
        if !ClientToScreen(window, &mut top_left).as_bool()
            || !ClientToScreen(window, &mut bottom_right).as_bool()
        {
            return BOOL(1);
        }
        let monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
        let mut info = MONITORINFO {
            cbSize: size_of::<MONITORINFO>() as u32,
            ..Default::default()
        };
        if !GetMonitorInfoW(monitor, &mut info).as_bool() {
            return BOOL(1);
        }
        let monitor_rect = (
            info.rcMonitor.left,
            info.rcMonitor.top,
            info.rcMonitor.right,
            info.rcMonitor.bottom,
        );
        if !rect_covers_monitor(
            (top_left.x, top_left.y, bottom_right.x, bottom_right.y),
            monitor_rect,
            FULLSCREEN_TOLERANCE_PX,
        ) {
            return BOOL(1);
        }
        // 无法读取进程路径时不能当作白名单应用，按非白名单处理。
        let Some(path) = process_image_path(process_id) else {
            scan.blocked = true;
            return BOOL(0);
        };
        if !allowlist_matches(scan.allowlist, &path) {
            scan.blocked = true;
            return BOOL(0);
        }
        BOOL(1)
    }

    pub(crate) fn blocks_gestures(allowlist: &[String]) -> bool {
        let mut scan = FullscreenScan {
            allowlist,
            own_process_id: std::process::id(),
            blocked: false,
        };
        let _ = unsafe {
            EnumWindows(
                Some(scan_fullscreen),
                LPARAM(&mut scan as *mut FullscreenScan<'_> as isize),
            )
        };
        scan.blocked
    }

    unsafe extern "system" fn fullscreen_event_proc(
        _hook: HWINEVENTHOOK,
        event: u32,
        _window: HWND,
        id_object: i32,
        id_child: i32,
        _thread: u32,
        _time: u32,
    ) {
        if matches!(
            event,
            EVENT_OBJECT_SHOW
                | EVENT_OBJECT_HIDE
                | EVENT_OBJECT_DESTROY
                | EVENT_OBJECT_CLOAKED
                | EVENT_OBJECT_UNCLOAKED
                | EVENT_OBJECT_LOCATIONCHANGE
        ) && (id_object != OBJID_WINDOW.0 || id_child != 0)
        {
            return;
        }
        super::super::mark_fullscreen_dirty();
    }

    pub(crate) struct EventHooks {
        hooks: Vec<HWINEVENTHOOK>,
    }

    impl EventHooks {
        pub(crate) fn install() -> Self {
            const EVENTS: &[u32] = &[
                EVENT_SYSTEM_FOREGROUND,
                EVENT_SYSTEM_MINIMIZESTART,
                EVENT_SYSTEM_MINIMIZEEND,
                EVENT_SYSTEM_MOVESIZEEND,
                EVENT_OBJECT_SHOW,
                EVENT_OBJECT_HIDE,
                EVENT_OBJECT_DESTROY,
                EVENT_OBJECT_CLOAKED,
                EVENT_OBJECT_UNCLOAKED,
                EVENT_OBJECT_LOCATIONCHANGE,
            ];
            let flags = WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS;
            let mut hooks = Vec::with_capacity(EVENTS.len());
            for event in EVENTS {
                let hook = unsafe {
                    SetWinEventHook(
                        *event,
                        *event,
                        HMODULE(std::ptr::null_mut()),
                        Some(fullscreen_event_proc),
                        0,
                        0,
                        flags,
                    )
                };
                if !hook.0.is_null() {
                    hooks.push(hook);
                }
            }
            Self { hooks }
        }
    }

    impl Drop for EventHooks {
        fn drop(&mut self) {
            for hook in self.hooks.drain(..) {
                let _ = unsafe { UnhookWinEvent(hook) };
            }
        }
    }
}

#[cfg(windows)]
pub(super) use imp::{blocks_gestures, EventHooks};

#[cfg(not(windows))]
pub(super) fn blocks_gestures(_allowlist: &[String]) -> bool {
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn allowlist_matches_exact_path_or_exe_name_case_insensitively() {
        let allowlist = vec!["player.exe".to_string(), "d:\\games\\tool.exe".to_string()];
        assert!(allowlist_matches(&allowlist, "C:\\Games\\Player.EXE"));
        assert!(allowlist_matches(&allowlist, "D:\\GAMES\\TOOL.EXE"));
        assert!(!allowlist_matches(&allowlist, "C:\\Games\\tool.exe"));
        assert!(!allowlist_matches(&allowlist, "C:\\Games\\myplayer.exe"));
        assert!(!allowlist_matches(&allowlist, "C:\\Games\\player.exe.bak"));
    }

    #[test]
    fn fullscreen_requires_client_covering_whole_monitor() {
        let monitor = (0, 0, 1920, 1080);
        assert!(rect_covers_monitor(
            (0, 0, 1920, 1080),
            monitor,
            FULLSCREEN_TOLERANCE_PX
        ));
        assert!(rect_covers_monitor(
            (0, 0, 1919, 1079),
            monitor,
            FULLSCREEN_TOLERANCE_PX
        ));
        // 普通最大化有标题栏或任务栏，客户区不会覆盖整个显示器。
        assert!(!rect_covers_monitor(
            (0, 0, 1920, 1040),
            monitor,
            FULLSCREEN_TOLERANCE_PX
        ));
        assert!(!rect_covers_monitor(
            (0, 30, 1920, 1080),
            monitor,
            FULLSCREEN_TOLERANCE_PX
        ));
        assert!(!rect_covers_monitor(
            (100, 100, 1820, 980),
            monitor,
            FULLSCREEN_TOLERANCE_PX
        ));
        // 多显示器：副屏全屏同样命中。
        let secondary = (1920, 0, 3840, 1080);
        assert!(rect_covers_monitor(
            (1920, 0, 3840, 1080),
            secondary,
            FULLSCREEN_TOLERANCE_PX
        ));
        assert!(!rect_covers_monitor(
            (1920, 0, 3840, 1080),
            monitor,
            FULLSCREEN_TOLERANCE_PX
        ));
    }

    #[test]
    fn desktop_shell_windows_are_not_treated_as_fullscreen_apps() {
        assert!(is_desktop_shell_class("WorkerW"));
        assert!(is_desktop_shell_class("Progman"));
        assert!(is_desktop_shell_class("Shell_TrayWnd"));
        assert!(!is_desktop_shell_class("UnityWndClass"));
    }
}

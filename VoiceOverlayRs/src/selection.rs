// selection.rs —— 选区读取（剪贴板快照 -> Ctrl+C -> 读回 -> 恢复），失败不阻塞。

use std::time::Duration;

use windows::Win32::UI::Input::KeyboardAndMouse::{keybd_event, KEYBD_EVENT_FLAGS, KEYEVENTF_KEYUP};

use crate::inject::{self, Verdict};

/// 纯决策：选区为空时回退到 ASR 文本。
pub fn choose_text(selection: &str, fallback: &str) -> String {
    let s = selection.trim();
    if s.is_empty() {
        fallback.trim().to_string()
    } else {
        s.to_string()
    }
}

fn send_ctrl_c() -> bool {
    if !inject::wait_modifiers_up(1.0) {
        return false;
    }
    unsafe {
        keybd_event(0x11u8, 0, KEYBD_EVENT_FLAGS(0), 0); // Ctrl down
        keybd_event(0x43u8, 0, KEYBD_EVENT_FLAGS(0), 0); // C down
        std::thread::sleep(Duration::from_millis(30));
        keybd_event(0x43u8, 0, KEYEVENTF_KEYUP, 0);
        keybd_event(0x11u8, 0, KEYEVENTF_KEYUP, 0);
    }
    true
}

/// 读取当前选区文本；任何一步失败都返回 None，并把剪贴板恢复原状。
pub fn read_selection_text() -> Option<String> {
    // 非文本编辑焦点时绝不发 Ctrl+C，避免终端中断或其他快捷键误触。
    if inject::focus_facts().verdict != Verdict::Edit {
        return None;
    }
    let snapshot = inject::get_clipboard_text();
    let sentinel = "__VOXT_SELECTION_SENTINEL_9d4f__";
    if !inject::set_clipboard_text(sentinel) {
        return None;
    }
    let copied = send_ctrl_c();
    std::thread::sleep(Duration::from_millis(180));
    let read = if copied {
        inject::get_clipboard_text()
    } else {
        String::new()
    };
    if snapshot.is_empty() {
        let _ = inject::clear_clipboard();
    } else {
        let _ = inject::set_clipboard_text(&snapshot);
    }
    if read.trim().is_empty() || read == sentinel {
        None
    } else {
        Some(read)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn empty_selection_falls_back_to_asr() {
        assert_eq!(choose_text("   ", "听写内容"), "听写内容");
        assert_eq!(choose_text("  选中文本  ", "听写内容"), "选中文本");
    }
}

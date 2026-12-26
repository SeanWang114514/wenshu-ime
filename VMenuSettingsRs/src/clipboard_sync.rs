// clipboard_sync.rs —— 设置进程内的最小剪贴板历史采集器
//
// 只由主 UI 线程的 WM_TIMER 调用 tick：不建窗口、不建线程，也不缓存历史列表。
// 与旧 VMenu.exe sync 共用 "RimeClipboardSync" 互斥体；若已有任一实例持有，
// new() 返回 None，本采集器整体停用。设置窗口主进程和独立窗口谁先持有谁采集。

use crate::pages::data;
use std::ffi::c_void;
use std::path::Path;

const CF_UNICODETEXT: u32 = 13;
const SYNC_MUTEX_NAME: &str = "RimeClipboardSync";
const ERROR_ALREADY_EXISTS: u32 = 183;
/// 单条最多读取的 UTF-16 码元数；截断时避免留下半个代理对。
const MAX_CLIPBOARD_UTF16: usize = 4096;

#[allow(non_snake_case)]
#[link(name = "user32", kind = "raw-dylib")]
extern "system" {
    fn GetClipboardSequenceNumber() -> u32;
    fn IsClipboardFormatAvailable(format: u32) -> i32;
    fn OpenClipboard(owner: isize) -> i32;
    fn GetClipboardData(format: u32) -> isize;
    fn CloseClipboard() -> i32;
}

#[allow(non_snake_case)]
#[link(name = "kernel32", kind = "raw-dylib")]
extern "system" {
    fn GlobalLock(mem: isize) -> *mut u16;
    fn GlobalUnlock(mem: isize) -> i32;
    fn GlobalSize(mem: isize) -> usize;
    fn CreateMutexW(attrs: *mut c_void, initial_owner: i32, name: *const u16) -> isize;
    fn CloseHandle(handle: isize) -> i32;
    fn GetLastError() -> u32;
    fn SetLastError(err: u32);
}

/// OpenClipboard 成功即由 Drop 关闭；早退或失败都不会漏掉 CloseClipboard。
struct ClipboardGuard;

impl ClipboardGuard {
    fn open() -> Option<Self> {
        (unsafe { OpenClipboard(0) } != 0).then_some(Self)
    }
}

impl Drop for ClipboardGuard {
    fn drop(&mut self) {
        unsafe {
            CloseClipboard();
        }
    }
}

/// GlobalLock 成功后由 Drop 解锁；剪贴板内存归系统所有，不能 GlobalFree。
struct GlobalLockGuard(isize);

impl Drop for GlobalLockGuard {
    fn drop(&mut self) {
        unsafe {
            GlobalUnlock(self.0);
        }
    }
}

enum ClipboardRead {
    Text(String),
    NoText,
    Retry,
}

/// 在已打开的剪贴板上复制一份 Unicode 文本；所有锁都由 RAII 释放。
fn read_clipboard_unicode() -> ClipboardRead {
    let Some(_clipboard) = ClipboardGuard::open() else {
        return ClipboardRead::Retry;
    };

    unsafe {
        if IsClipboardFormatAvailable(CF_UNICODETEXT) == 0 {
            return ClipboardRead::NoText;
        }

        let mem = GetClipboardData(CF_UNICODETEXT);
        if mem == 0 {
            return ClipboardRead::Retry;
        }

        let ptr = GlobalLock(mem);
        if ptr.is_null() {
            return ClipboardRead::Retry;
        }
        let _locked = GlobalLockGuard(mem);

        let bytes = GlobalSize(mem);
        if bytes < 2 {
            return ClipboardRead::Retry;
        }

        let total_units = bytes / 2;
        let scan_units = total_units.min(MAX_CLIPBOARD_UTF16);
        let units = std::slice::from_raw_parts(ptr, scan_units);

        let (mut len, terminated) = match units.iter().position(|&u| u == 0) {
            Some(i) => (i, true),
            None => (scan_units, false),
        };
        if !terminated && len > 0 && (0xD800..=0xDBFF).contains(&units[len - 1]) {
            // 上限刚好切在高代理项上：丢掉它，避免生成一个假的 U+FFFD。
            len -= 1;
        }

        ClipboardRead::Text(String::from_utf16_lossy(&units[..len]))
    }
}

/// 压平 CRLF / CR / LF 及常见 Unicode 行分隔符，再按现有剪贴板页的规则 trim。
/// 连续换行按原数量变空格（不折叠其它空白）；结果为空则不收录。
fn normalize_clipboard_text(raw: &str) -> Option<String> {
    let mut flat = String::with_capacity(raw.len());
    let mut chars = raw.chars().peekable();
    while let Some(ch) = chars.next() {
        if ch == '\r' {
            if chars.peek() == Some(&'\n') {
                chars.next();
            }
            flat.push(' ');
        } else if matches!(
            ch,
            '\n' | '\u{000B}' | '\u{000C}' | '\u{0085}' | '\u{2028}' | '\u{2029}'
        ) {
            flat.push(' ');
        } else {
            flat.push(ch);
        }
    }
    let text = flat.trim();
    (!text.is_empty()).then(|| text.to_string())
}

/// 去重（删除旧位置）、置顶、截到 data::MAX_CLIP。调用方保证 incoming 已规范化。
fn merge_clipboard(mut items: Vec<String>, incoming: String) -> Vec<String> {
    items.retain(|old| old != &incoming);
    items.insert(0, incoming);
    items.truncate(data::MAX_CLIP);
    items
}

pub struct ClipboardSync {
    /// 非拥有者句柄；只要句柄不关，具名互斥体就一直存在。
    mutex: isize,
    last_seq: u32,
}

impl ClipboardSync {
    /// 取得 RimeClipboardSync 的单实例权。旧 sync 或另一个设置窗口已在跑时返回 None。
    pub fn new() -> Option<Self> {
        let name: Vec<u16> = SYNC_MUTEX_NAME
            .encode_utf16()
            .chain(std::iter::once(0))
            .collect();

        unsafe {
            SetLastError(0);
            // initial_owner = false：仅持句柄占位，不做线程所有权/ReleaseMutex 管理。
            let mutex = CreateMutexW(std::ptr::null_mut(), 0, name.as_ptr());
            if mutex == 0 {
                return None;
            }
            if GetLastError() == ERROR_ALREADY_EXISTS {
                CloseHandle(mutex);
                return None;
            }
            Some(Self {
                mutex,
                // 以启动时的序号为基线，避免把启动前已有的旧剪贴板收进来。
                last_seq: GetClipboardSequenceNumber(),
            })
        }
    }

    /// 主 UI 线程定时调用。读取/写盘失败都不推进序号，下个 tick 自动重试。
    pub fn tick(&mut self, rime: &Path) {
        let seq = unsafe { GetClipboardSequenceNumber() };
        if seq == 0 || seq == self.last_seq {
            return;
        }

        match read_clipboard_unicode() {
            ClipboardRead::Retry => {}
            ClipboardRead::NoText => self.last_seq = seq,
            ClipboardRead::Text(raw) => {
                let Some(item) = normalize_clipboard_text(&raw) else {
                    self.last_seq = seq;
                    return;
                };

                let paths = data::Paths::new(rime);
                let items = data::load_clipboard(&paths);
                let next = merge_clipboard(items, item);
                if data::save_clipboard(&paths, &next).is_ok() {
                    self.last_seq = seq;
                }
            }
        }
    }
}

impl Drop for ClipboardSync {
    fn drop(&mut self) {
        unsafe {
            CloseHandle(self.mutex);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn flattens_line_endings_and_trims() {
        assert_eq!(
            normalize_clipboard_text("  第一行\r\n第二行\r第三行\n末行  "),
            Some("第一行 第二行 第三行 末行".to_string())
        );
        assert_eq!(
            normalize_clipboard_text("a\u{2028}b\u{2029}c\u{0085}d\u{000B}e\u{000C}f"),
            Some("a b c d e f".to_string())
        );
    }

    #[test]
    fn keeps_inner_spaces_tabs_and_emoji() {
        assert_eq!(
            normalize_clipboard_text("\t甲  乙\t丙 😀 "),
            Some("甲  乙\t丙 😀".to_string())
        );
    }

    #[test]
    fn rejects_blank_text() {
        assert_eq!(normalize_clipboard_text(""), None);
        assert_eq!(normalize_clipboard_text(" \r\n\t\u{2028} "), None);
    }

    #[test]
    fn merge_dedups_moves_to_top_and_caps() {
        let mut old: Vec<String> = (0..data::MAX_CLIP).map(|i| format!("item-{i}")).collect();
        old.push("item-7".to_string());

        let next = merge_clipboard(old, "item-7".to_string());
        assert_eq!(next.len(), data::MAX_CLIP);
        assert_eq!(next[0], "item-7");
        assert_eq!(next.iter().filter(|x| x.as_str() == "item-7").count(), 1);
        assert!(next.iter().any(|x| x == "item-49"));

        let next = merge_clipboard(next, "新内容".to_string());
        assert_eq!(next[0], "新内容");
        assert_eq!(next.len(), data::MAX_CLIP);
        assert!(!next.iter().any(|x| x == "item-49"));
    }
}

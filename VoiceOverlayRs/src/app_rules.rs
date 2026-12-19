// app_rules.rs —— 按前台 exe 路径匹配提示词/按键，以及术语词典约束。

use std::ffi::c_void;
use std::path::PathBuf;

use windows::core::PWSTR;
use windows::Win32::Foundation::{CloseHandle, HWND};
use windows::Win32::System::Threading::{
    OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION,
};
use windows::Win32::UI::WindowsAndMessaging::GetWindowThreadProcessId;

use crate::cfg;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Rule {
    pub exe_sub: String,
    pub prompt: String,
    pub post_insert_key: String,
}

/// 每行格式：exe子串=提示词|按键；按键可省略。
pub fn parse_rules(text: &str) -> Vec<Rule> {
    let mut out = Vec::new();
    for line in text.lines() {
        let s = line.trim();
        if s.is_empty() || s.starts_with('#') {
            continue;
        }
        let Some((exe, rest)) = s.split_once('=') else {
            continue;
        };
        let exe = exe.trim();
        if exe.is_empty() {
            continue;
        }
        let (prompt, key) = match rest.split_once('|') {
            Some((p, k)) => (p.trim(), k.trim().to_ascii_lowercase()),
            None => (rest.trim(), String::new()),
        };
        if prompt.is_empty() {
            continue;
        }
        out.push(Rule {
            exe_sub: exe.to_string(),
            prompt: prompt.to_string(),
            post_insert_key: key,
        });
    }
    out
}

/// 每行格式：术语 或 错词=正词，转成给 LLM 的术语约束行。
pub fn parse_dict_line(line: &str) -> Option<String> {
    let s = line.trim();
    if s.is_empty() || s.starts_with('#') {
        return None;
    }
    if let Some((wrong, right)) = s.split_once('=') {
        let (wrong, right) = (wrong.trim(), right.trim());
        if wrong.is_empty() || right.is_empty() {
            None
        } else {
            Some(format!("「{}」应写作「{}」", wrong, right))
        }
    } else {
        Some(format!("保留术语「{}」", s))
    }
}

fn rules_path() -> PathBuf {
    let raw = cfg::get("app_rules_file").unwrap_or_default();
    if raw.trim().is_empty() {
        cfg::rime_dir().join("app-rules.txt")
    } else {
        PathBuf::from(raw.trim())
    }
}

fn dict_path() -> PathBuf {
    let raw = cfg::get("dict_file").unwrap_or_default();
    if raw.trim().is_empty() {
        cfg::rime_dir().join("voice-dict.txt")
    } else {
        PathBuf::from(raw.trim())
    }
}

/// 前台窗口所属进程的 exe 全路径（失败返回空串）。
pub fn foreground_exe_path() -> String {
    let hwnd = crate::inject::foreground();
    if hwnd == 0 {
        return String::new();
    }
    unsafe {
        let mut pid = 0u32;
        GetWindowThreadProcessId(HWND(hwnd as *mut c_void), Some(&mut pid));
        if pid == 0 {
            return String::new();
        }
        let Ok(handle) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else {
            return String::new();
        };
        let mut buf = [0u16; 1024];
        let mut len = buf.len() as u32;
        let ok = QueryFullProcessImageNameW(
            handle,
            PROCESS_NAME_WIN32,
            PWSTR(buf.as_mut_ptr()),
            &mut len,
        )
        .is_ok();
        let _ = CloseHandle(handle);
        if !ok || len == 0 {
            return String::new();
        }
        String::from_utf16_lossy(&buf[..(len as usize).min(buf.len())])
    }
}

pub fn active_rule(exe_path: &str) -> Option<Rule> {
    if !cfg::get_flag("app_rules_enabled", true) || exe_path.is_empty() {
        return None;
    }
    let text = std::fs::read_to_string(rules_path()).ok()?;
    let path_lower = exe_path.to_ascii_lowercase();
    parse_rules(&text)
        .into_iter()
        .find(|r| path_lower.contains(&r.exe_sub.to_ascii_lowercase()))
}

pub fn dict_constraints() -> String {
    if !cfg::get_flag("dict_enabled", true) {
        return String::new();
    }
    let Ok(text) = std::fs::read_to_string(dict_path()) else {
        return String::new();
    };
    text.lines()
        .filter_map(parse_dict_line)
        .collect::<Vec<_>>()
        .join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_rule_lines() {
        let text = "# comment\nchrome.exe=保持 Markdown 格式|enter\nnotepad=简洁输出\nbadline\n";
        let rules = parse_rules(text);
        assert_eq!(rules.len(), 2);
        assert_eq!(rules[0].exe_sub, "chrome.exe");
        assert_eq!(rules[0].prompt, "保持 Markdown 格式");
        assert_eq!(rules[0].post_insert_key, "enter");
        assert_eq!(rules[1].post_insert_key, "");
    }

    #[test]
    fn parse_dict_lines() {
        assert_eq!(parse_dict_line("  自然语言 ").as_deref(), Some("保留术语「自然语言」"));
        assert_eq!(parse_dict_line("# note"), None);
        assert_eq!(parse_dict_line("  文心=文心一言 ").as_deref(), Some("「文心」应写作「文心一言」"));
    }
}

// store.rs —— 历史 JSONL / 笔记 / 会议记录落盘。

use std::fs::{self, OpenOptions};
use std::io::Write as _;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::{cfg, llm};

/// 本地时间（CST，无时区依赖）的时间戳：YYYYMMDD-HHMMSS。
pub fn timestamp_now() -> String {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs() as i64
        + 8 * 3600;
    let days = secs.div_euclid(86_400);
    let sod = secs.rem_euclid(86_400);
    let (y, m, d) = civil_from_days(days);
    format!(
        "{:04}{:02}{:02}-{:02}{:02}{:02}",
        y,
        m,
        d,
        sod / 3600,
        (sod / 60) % 60,
        sod % 60
    )
}

fn date_stamp() -> String {
    timestamp_now()[..8].to_string()
}

/// Howard Hinnant 的 days->civil 算法（UTC epoch 起算）。
fn civil_from_days(z: i64) -> (i64, u32, u32) {
    let z = z + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (y + if m <= 2 { 1 } else { 0 }, m as u32, d as u32)
}

fn dir_from_cfg(key: &str, default_name: &str) -> PathBuf {
    let raw = cfg::get(key).unwrap_or_default();
    if raw.trim().is_empty() {
        cfg::rime_dir().join(default_name)
    } else {
        PathBuf::from(raw.trim())
    }
}

pub fn history_dir() -> PathBuf {
    dir_from_cfg("history_dir", "voice-history")
}
pub fn notes_dir() -> PathBuf {
    dir_from_cfg("notes_dir", "voice-notes")
}
pub fn meeting_dir() -> PathBuf {
    dir_from_cfg("meeting_dir", "voice-meetings")
}

fn jsonl_escape(s: &str) -> String {
    llm::json_string(s)
}

pub struct HistoryEntry<'a> {
    pub timestamp: &'a str,
    pub action: &'a str,
    pub backend: &'a str,
    pub app: &'a str,
    pub raw: &'a str,
    pub final_text: &'a str,
    pub error: &'a str,
    pub retry_of: &'a str,
    pub audio_kept: bool,
}

pub struct HistoryRecord {
    pub timestamp: String,
    pub action: String,
    pub backend: String,
    pub app: String,
    pub raw: String,
    pub final_text: String,
    pub error: String,
    pub retry_of: String,
    pub audio_kept: bool,
}

fn history_line(e: &HistoryEntry<'_>) -> String {
    format!(
        "{{\"timestamp\":{},\"action\":{},\"backend\":{},\"app\":{},\"raw\":{},\"final\":{},\"error\":{},\"retry_of\":{},\"audio_kept\":{}}}\n",
        jsonl_escape(e.timestamp),
        jsonl_escape(e.action),
        jsonl_escape(e.backend),
        jsonl_escape(e.app),
        jsonl_escape(e.raw),
        jsonl_escape(e.final_text),
        jsonl_escape(e.error),
        jsonl_escape(e.retry_of),
        if e.audio_kept { "true" } else { "false" }
    )
}

fn append_history_at(dir: &PathBuf, e: &HistoryEntry<'_>) -> Result<(), String> {
    fs::create_dir_all(dir).map_err(|err| format!("history dir: {}", err))?;
    let mut f = OpenOptions::new()
        .create(true)
        .append(true)
        .open(dir.join("voice-history.jsonl"))
        .map_err(|err| format!("history file: {}", err))?;
    f.write_all(history_line(e).as_bytes())
        .map_err(|err| format!("history write: {}", err))
}

pub fn append_history(e: &HistoryEntry<'_>) -> Result<(), String> {
    append_history_at(&history_dir(), e)
}

/// 读最后一条非空历史（--retry-last 用）。
pub fn read_last() -> Result<Option<HistoryRecord>, String> {
    let path = history_dir().join("voice-history.jsonl");
    let text = match fs::read_to_string(&path) {
        Ok(v) => v,
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(err) => return Err(format!("history read: {}", err)),
    };
    let Some(line) = text.lines().rev().find(|l| !l.trim().is_empty()) else {
        return Ok(None);
    };
    let get = |key: &str| llm::json_string_field(line, key).unwrap_or_default();
    Ok(Some(HistoryRecord {
        timestamp: get("timestamp"),
        action: get("action"),
        backend: get("backend"),
        app: get("app"),
        raw: get("raw"),
        final_text: get("final"),
        error: get("error"),
        retry_of: get("retry_of"),
        audio_kept: line.contains("\"audio_kept\":true"),
    }))
}

/// 需要保留音频时写一份 wav（失败只记 false，不影响主链路）。
pub fn maybe_keep_audio(wav: &[u8]) -> bool {
    if !cfg::get_flag("history_keep_audio", false) || wav.is_empty() {
        return false;
    }
    let dir = history_dir().join("audio");
    if fs::create_dir_all(&dir).is_err() {
        return false;
    }
    let path = dir.join(format!("voice-audio-{}.wav", timestamp_now()));
    fs::write(path, wav).is_ok()
}

fn append_daily(dir: PathBuf, filename: String, body: &str) -> Result<(), String> {
    fs::create_dir_all(&dir).map_err(|err| format!("record dir: {}", err))?;
    let mut f = OpenOptions::new()
        .create(true)
        .append(true)
        .open(dir.join(filename))
        .map_err(|err| format!("record file: {}", err))?;
    writeln!(f, "## {}", timestamp_now()).map_err(|err| format!("record write: {}", err))?;
    writeln!(f, "{}", body.trim()).map_err(|err| format!("record write: {}", err))
}

pub fn append_note(body: &str) -> Result<(), String> {
    if !cfg::get_flag("notes_enabled", false) {
        return Ok(());
    }
    append_daily(
        notes_dir(),
        format!("voice-notes-{}.md", date_stamp()),
        body,
    )
}

pub fn append_meeting(body: &str) -> Result<(), String> {
    if !cfg::get_flag("meeting_enabled", false) {
        return Ok(());
    }
    append_daily(
        meeting_dir(),
        format!("meeting-{}.md", date_stamp()),
        body,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn jsonl_escapes_newline_and_quotes() {
        let line = history_line(&HistoryEntry {
            timestamp: "20260101-000000",
            action: "rewrite",
            backend: "llm",
            app: "C:\\a\\b.exe",
            raw: "第一行\n\"引用\"",
            final_text: "第二行",
            error: "",
            retry_of: "",
            audio_kept: true,
        });
        assert!(line.contains("\\n"));
        assert!(line.contains("\\\""));
        assert!(line.contains("\\\\"));
        assert!(line.ends_with("\"audio_kept\":true}\n"));
    }

    #[test]
    fn parse_history_record_fields() {
        let line = r#"{"timestamp":"20260101-000000","action":"note","raw":"a\nb","final":"ok","error":"","retry_of":"","audio_kept":false}"#;
        assert_eq!(llm::json_string_field(line, "action").as_deref(), Some("note"));
        assert_eq!(llm::json_string_field(line, "raw").as_deref(), Some("a\nb"));
    }
}

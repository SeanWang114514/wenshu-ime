// llm.rs —— OpenAI 兼容 Chat Completions 最小客户端（复用 http::send，不引入依赖）。
// 只处理非流式 JSON 响应；API Key 只进请求头，绝不写日志。

use crate::{cfg, http};

/// JSON 字符串转义（手写，不用 serde）。
pub fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 8);
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{08}' => out.push_str("\\b"),
            '\u{0c}' => out.push_str("\\f"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out
}

/// JSON 字符串字面量（含两侧引号）。
pub fn json_string(s: &str) -> String {
    format!("\"{}\"", json_escape(s))
}

fn utf8_len(b: u8) -> usize {
    match b {
        0x00..=0x7f => 1,
        0xc0..=0xdf => 2,
        0xe0..=0xef => 3,
        0xf0..=0xf7 => 4,
        _ => 1,
    }
}

fn hex4(bytes: &[u8], at: usize) -> Option<u16> {
    if at + 4 > bytes.len() {
        return None;
    }
    let mut v = 0u16;
    for &b in &bytes[at..at + 4] {
        let d = match b {
            b'0'..=b'9' => (b - b'0') as u16,
            b'a'..=b'f' => (b - b'a' + 10) as u16,
            b'A'..=b'F' => (b - b'A' + 10) as u16,
            _ => return None,
        };
        v = (v << 4) | d;
    }
    Some(v)
}

/// 从 bytes[start] 的引号开始解析 JSON 字符串，返回 (内容, 结束位置)。
fn parse_json_string(bytes: &[u8], start: usize) -> Result<(String, usize), String> {
    if bytes.get(start) != Some(&b'"') {
        return Err("JSON string expected".to_string());
    }
    let mut i = start + 1;
    let mut out = String::new();
    while i < bytes.len() {
        let c = bytes[i];
        if c == b'"' {
            return Ok((out, i + 1));
        }
        if c == b'\\' {
            i += 1;
            let e = *bytes.get(i).ok_or("truncated JSON escape")?;
            match e {
                b'"' => out.push('"'),
                b'\\' => out.push('\\'),
                b'/' => out.push('/'),
                b'b' => out.push('\u{08}'),
                b'f' => out.push('\u{0c}'),
                b'n' => out.push('\n'),
                b'r' => out.push('\r'),
                b't' => out.push('\t'),
                b'u' => {
                    let hi = hex4(bytes, i + 1).ok_or("bad \\u escape")?;
                    i += 4;
                    if (0xd800..=0xdbff).contains(&hi)
                        && bytes.get(i + 1) == Some(&b'\\')
                        && bytes.get(i + 2) == Some(&b'u')
                    {
                        let lo = hex4(bytes, i + 3).ok_or("bad surrogate escape")?;
                        if (0xdc00..=0xdfff).contains(&lo) {
                            let cp = 0x10000u32
                                + (((hi as u32) - 0xd800) << 10)
                                + ((lo as u32) - 0xdc00);
                            out.push(char::from_u32(cp).unwrap_or('\u{fffd}'));
                            i += 6;
                        } else {
                            out.push('\u{fffd}');
                        }
                    } else {
                        out.push(char::from_u32(hi as u32).unwrap_or('\u{fffd}'));
                    }
                }
                _ => return Err(format!("unsupported JSON escape: {}", e as char)),
            }
            i += 1;
            continue;
        }
        if c < 0x20 {
            return Err("control character in JSON string".to_string());
        }
        let n = utf8_len(c);
        if i + n > bytes.len() {
            return Err("truncated UTF-8 in JSON string".to_string());
        }
        let s = std::str::from_utf8(&bytes[i..i + n]).map_err(|_| "invalid UTF-8")?;
        out.push_str(s);
        i += n;
    }
    Err("unterminated JSON string".to_string())
}

/// 找到 "key": 后面的位置（返回紧跟冒号之后的下标）。
fn key_after(s: &str, key: &str) -> Option<usize> {
    let needle = format!("\"{}\"", key);
    let mut from = 0usize;
    while let Some(pos) = s.get(from..)?.find(&needle) {
        let at = from + pos + needle.len();
        let rest = s.get(at..)?;
        let colon = rest.find(':')?;
        let after = at + colon + 1;
        if s.get(after..)?.trim_start().starts_with('"') {
            return Some(after);
        }
        from = at;
    }
    None
}

fn key_after_any(s: &str, key: &str) -> Option<usize> {
    let needle = format!("\"{}\"", key);
    let mut from = 0usize;
    while let Some(pos) = s.get(from..)?.find(&needle) {
        let at = from + pos + needle.len();
        let rest = s.get(at..)?;
        let colon = rest.find(':')?;
        return Some(at + colon + 1);
    }
    None
}

/// 取对象里第一个同名字符串字段。
pub fn json_string_field(s: &str, key: &str) -> Option<String> {
    let at = key_after(s, key)?;
    let q = s.get(at..)?.find('"')? + at;
    parse_json_string(s.as_bytes(), q).ok().map(|(v, _)| v)
}

/// 最小 content 解析：choices[0].message.content。
pub fn extract_content(body: &str) -> Result<String, String> {
    let choices = key_after_any(body, "choices").ok_or("no choices in LLM response")?;
    let arr = body.get(choices..).and_then(|s| s.find('[')).ok_or("no choices array")? + choices;
    let tail = body.get(arr..).ok_or("bad choices array")?;
    let message = key_after_any(tail, "message").ok_or("no message in choice")? + arr;
    let tail2 = body.get(message..).ok_or("bad message")?;
    let content = key_after(tail2, "content").ok_or("no content in message")? + message;
    let q = body.get(content..).and_then(|s| s.find('"')).ok_or("content not a string")? + content;
    parse_json_string(body.as_bytes(), q).map(|(v, _)| v)
}

/// 调一次 OpenAI 兼容 Chat Completions；成功返回 content 文本。
pub fn complete(prompt: &str, text: &str) -> Result<String, String> {
    let base = cfg::get("llm_base_url").unwrap_or_default();
    let base = base.trim().trim_end_matches('/');
    if base.is_empty() {
        return Err("llm_base_url 未配置".to_string());
    }
    let model = cfg::get("llm_model").unwrap_or_default();
    let model = model.trim();
    if model.is_empty() {
        return Err("llm_model 未配置".to_string());
    }
    // 密钥读不出来（密文损坏/换了账户）就干脆不发请求，而不是悄悄用空密钥 401。
    let key = cfg::api_key("llm_api_key")
        .map_err(|e| format!("LLM 密钥不可用（{}），已取消请求", e))?
        .unwrap_or_default();
    let timeout = cfg::get_int("llm_timeout_secs").unwrap_or(20).max(1) as f64;
    let body = format!(
        "{{\"model\":{},\"messages\":[{{\"role\":\"system\",\"content\":{}}},{{\"role\":\"user\",\"content\":{}}}],\"temperature\":0}}",
        json_string(model),
        json_string(prompt),
        json_string(text)
    );
    let mut headers = vec![("Content-Type".to_string(), "application/json".to_string())];
    if !key.trim().is_empty() {
        headers.push(("Authorization".to_string(), format!("Bearer {}", key.trim())));
    }
    let resp = http::send(&http::Request {
        method: "POST",
        url: format!("{}/chat/completions", base),
        headers,
        body: body.into_bytes(),
        timeout_secs: timeout,
    })?;
    if !(200..300).contains(&resp.status) {
        let mut msg = String::from_utf8_lossy(&resp.body).chars().take(240).collect::<String>();
        if !key.is_empty() {
            msg = msg.replace(key.trim(), "[redacted]");
        }
        return Err(format!("LLM HTTP {}: {}", resp.status, msg));
    }
    let body = String::from_utf8_lossy(&resp.body);
    extract_content(&body)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn json_escape_covers_controls_and_quotes() {
        assert_eq!(json_escape("a\"b\\c\nd\te"), "a\\\"b\\\\c\\nd\\te");
        assert_eq!(json_escape("\u{01}"), "\\u0001");
        assert_eq!(json_string("中文"), "\"中文\"");
        assert_eq!(json_string("a\"b"), "\"a\\\"b\"");
    }

    #[test]
    fn parse_content_escapes_and_unicode() {
        let body = r#"{"choices":[{"message":{"content":"第一行\n\"引号\" \\ 斜杠 \u4e2d\u6587"}}]}"#;
        assert_eq!(extract_content(body).unwrap(), "第一行\n\"引号\" \\ 斜杠 中文");
    }

    #[test]
    fn parse_surrogate_pair() {
        let body = r#"{"choices":[{"message":{"content":"\ud83d\ude00"}}]}"#;
        assert_eq!(extract_content(body).unwrap(), "😀");
    }

    #[test]
    fn json_string_field_reads_history_value() {
        let line = r#"{"timestamp":"20260101-000000","action":"note"}"#;
        assert_eq!(json_string_field(line, "action").as_deref(), Some("note"));
        assert_eq!(json_string_field(line, "missing"), None);
    }
}

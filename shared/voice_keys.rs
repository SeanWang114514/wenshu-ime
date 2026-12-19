//! Shared by the settings editor and the overlay. Only the editor writes keys.
//! Use a different field name so legacy clients never send ciphertext as a token.
use std::io;
use windows::Win32::Foundation::{LocalFree, HLOCAL};
use windows::Win32::Security::Cryptography::{
    CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
};

fn invalid() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, "语音密钥损坏或与当前 Windows 账户不匹配")
}

fn blob(bytes: &[u8]) -> io::Result<CRYPT_INTEGER_BLOB> {
    Ok(CRYPT_INTEGER_BLOB {
        cbData: bytes.len().try_into().map_err(|_| invalid())?,
        pbData: bytes.as_ptr().cast_mut(),
    })
}

fn dpapi(key: &str, data: &[u8], protect: bool) -> io::Result<Vec<u8>> {
    let input = blob(data)?;
    // Binding the field name prevents swapping ASR and LLM keys. No machine scope.
    let entropy = blob(key.as_bytes())?;
    let mut out = CRYPT_INTEGER_BLOB::default();
    let flags = CRYPTPROTECT_UI_FORBIDDEN;
    // SAFETY: input slices live through the call. DPAPI owns the returned buffer;
    // copy its bytes before wiping and freeing it with LocalFree.
    unsafe {
        if protect {
            CryptProtectData(&input, None, Some(&entropy), None, None, flags, &mut out)
        } else {
            CryptUnprotectData(&input, None, Some(&entropy), None, None, flags, &mut out)
        }
        .map_err(|_| invalid())?;
        if out.pbData.is_null() {
            return Err(invalid());
        }
        let bytes = std::slice::from_raw_parts_mut(out.pbData, out.cbData as usize);
        let result = bytes.to_vec();
        for byte in bytes {
            std::ptr::write_volatile(byte, 0);
        }
        let _ = LocalFree(Some(HLOCAL(out.pbData.cast())));
        Ok(result)
    }
}

pub fn read(text: &str, key: &str) -> io::Result<Option<String>> {
    if !matches!(key, "asr_api_key" | "llm_api_key") {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    let field = format!("dpapi_{key}");
    let mut plain = None;
    let mut encrypted = None;
    for line in text.trim_start_matches('\u{feff}').lines() {
        let line = line.trim();
        if let Some(rest) = line.strip_prefix(&field) {
            let value = rest.trim_start().strip_prefix('=').ok_or_else(invalid)?;
            if encrypted.replace(value.trim()).is_some() {
                return Err(invalid());
            }
        } else if let Some((name, value)) = line.split_once('=') {
            if name.trim() == key && plain.is_none() {
                plain = Some(value.trim());
            }
        }
    }
    let Some(value) = encrypted else {
        return Ok(plain.map(str::to_owned));
    };
    // Never try a legacy field when a protected field is present but unreadable.
    let hex = value.strip_prefix("v1:").ok_or_else(invalid)?;
    if hex.is_empty() || hex.len() % 2 != 0 || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(invalid());
    }
    let bytes = (0..hex.len()).step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).map_err(|_| invalid()))
        .collect::<io::Result<Vec<_>>>()?;
    let value = String::from_utf8(dpapi(key, &bytes, false)?).map_err(|_| invalid())?;
    if value.is_empty() || value.chars().any(char::is_control) {
        return Err(invalid());
    }
    Ok(Some(value))
}

#[allow(dead_code)] // The overlay is read-only except for tests.
pub fn setting(key: &str, value: &str) -> io::Result<String> {
    use std::fmt::Write;
    let value = value.trim();
    if value.is_empty() {
        return Ok(format!("{key}="));
    }
    if value.chars().any(char::is_control) {
        return Err(invalid());
    }
    let mut line = format!("dpapi_{key}=v1:");
    for byte in dpapi(key, value.as_bytes(), true)? {
        write!(line, "{byte:02x}").unwrap();
    }
    Ok(line)
}

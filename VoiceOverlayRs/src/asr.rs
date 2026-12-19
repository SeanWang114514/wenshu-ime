// asr.rs —— llama-server 常驻后端 + 转写 + 结果清洗。签名见 docs/api-contract.md。
//
// 每轮录音固定路由和模型目录；云端密钥只在显式 cloud 请求前由 cfg 解密。
// 本地只连接回环地址，启动及切换模型时与录音预览、最终识别互斥。

use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use crate::http;

// 预热、预览和最终识别可能并发；错误只交给本次调用所在的线程。
thread_local! {
    static LAST_ERR: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) };
}

fn note_err(msg: impl Into<String>) {
    LAST_ERR.set(msg.into());
}

pub fn take_err() -> String {
    LAST_ERR.take()
}

/// 从错误响应体里挖一句人话：MiMo/OpenAI 风格的 {"error":{"message":…}}，
/// 挖不到就退回响应体前 60 个字（太长会被胶囊按宽度截断）。
fn body_hint(raw: &[u8]) -> String {
    let s = String::from_utf8_lossy(raw).to_string();
    if let Some(v) = parse_json(&s) {
        for key in ["error", "message", "detail"] {
            if let Some(J::Str(t)) = v.get(key) {
                return trunc_chars(t, 60);
            }
        }
        if let Some(J::Str(t)) = v.get("error").and_then(|e| e.get("message")) {
            return trunc_chars(t, 60);
        }
    }
    trunc_chars(s.trim(), 60)
}

// ---- 常量（与 voice-overlay.py 734-758 / 405 / 416 / 610-663 对齐）----
const SAMPLE_RATE: u32 = 16000;
const ASR_HOST_DEFAULT: &str = "127.0.0.1";
const ASR_PORT_DEFAULT: u16 = 3966;
const ASR_TIMEOUT: f64 = 90.0;
const ASR_BOOT_TIMEOUT: f64 = 90.0;
const ASR_CLOUD_TIMEOUT: f64 = 60.0;
const ASR_THREADS_DEFAULT: i64 = 4;
const ASR_BACKEND_DEFAULT: &str = "local";
const ASR_BASE_URL_DEFAULT: &str = "https://api.xiaomimimo.com/v1";
const ASR_LANGUAGE_DEFAULT: &str = "zh";
const ASR_DEVICE_DEFAULT: &str = "auto";
const LOCAL_MODEL_NAME: &str = "Qwen3-ASR-0.6B-Q8_0.gguf";
const LARGE_MODEL_NAME: &str = "Qwen3-ASR-1.7B-Q8_0.gguf";
#[cfg(test)]
const LOCAL_MMPROJ_NAME: &str = "mmproj-Qwen3-ASR-0.6B-Q8_0.gguf";
const CREATE_NO_WINDOW: u32 = 0x0800_0000;
/// 无清晰语音时模型可能把 server 的 ASR 提示词原样吐出来，必须过滤。
const PROMPT_ECHOES: [&str; 4] = [
    "transcribe audio to text",
    "perform asr",
    "transcribe audio",
    "audio to text",
];

// ---------------------------------------------------------------- 配置

#[derive(Clone)]
pub struct AsrCfg {
    /// "local" / "cloud"（拼错或缺失一律 local：宁可离线，也不能把语音发上网）
    pub backend: String,
    pub local_model: String,
    pub local_mmproj: String,
    pub llama_server: String,
    pub host: String,
    pub port: u16,
    /// 配置里**请求**的设备值：auto / cpu / gpu；实际生效的取值在 ensure_local
    /// 里按 Python asr_device() 的规则解析（auto → 探测，gpu 无卡回落 cpu）。
    pub device: String,
    pub threads: i64,
    pub cloud_url: String,
    /// 为旧调用方保留字段；不缓存、不复用明文。
    pub cloud_key: String,
    pub cloud_model: String,
}

/// 读 voice-settings.txt 的一个原始值（已 trim）；没有该字段返回 None。
fn setting(key: &str) -> Option<String> {
    crate::cfg::get(key).map(|v| v.trim().to_string())
}

fn exe_dir() -> PathBuf {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
        .unwrap_or_else(|| PathBuf::from("."))
}

/// 不在下载目录查找可执行文件，只使用显式运行时目录或随包运行时。
fn find_llama_server() -> String {
    std::env::var_os("RIME_LLAMA_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .into_iter()
        .chain([exe_dir().join("llama.cpp")])
        .map(|p| p.join("llama-server.exe"))
        .find(|p| p.is_file())
        .and_then(|p| std::path::absolute(p).ok())
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// 安装器每个目录放一对 GGUF。明确选了目录就不再搜索旧位置，也不跨目录拼接。
fn local_pair(selected: &str, legacy: &[PathBuf]) -> Option<(PathBuf, PathBuf)> {
    let pair = |dir: &Path, name: &str| {
        let model = dir.join(name);
        let projector = dir.join(format!("mmproj-{name}"));
        (model.is_file() && projector.is_file()).then_some((model, projector))
    };
    if selected.trim().is_empty() {
        return legacy.iter().find_map(|dir| pair(dir, LOCAL_MODEL_NAME));
    }
    let dir = crate::cfg::rime_dir().join(selected.trim());
    let mut pairs = [LOCAL_MODEL_NAME, LARGE_MODEL_NAME]
        .into_iter()
        .filter_map(|name| pair(&dir, name));
    let first = pairs.next()?;
    pairs.next().is_none().then_some(first)
}

/// 物理核数：无 psutil 时按逻辑核数一半估（等价 Python max(1, cpu_count // 2)）。
fn phys_cores() -> usize {
    let logical = std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(4);
    if logical <= 1 {
        1
    } else {
        logical / 2
    }
}

/// 等价 asr_threads：配置存在且 1 <= n <= PHYS_CORES 才采用，否则回默认 4。
fn resolve_threads(fallback: i64) -> i64 {
    let phys = phys_cores() as i64;
    match setting("asr_threads") {
        Some(v) => {
            if let Ok(n) = v.parse::<i64>() {
                if n >= 1 && n <= phys {
                    return n;
                }
            }
            ASR_THREADS_DEFAULT
        }
        None => {
            if fallback >= 1 && fallback <= phys {
                fallback
            } else {
                ASR_THREADS_DEFAULT
            }
        }
    }
}

fn win_dir() -> PathBuf {
    std::env::var("WINDIR")
        .map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from("C:\\Windows"))
}

/// 等价 _find_cuda_dll：llama.cpp 目录里 CUDA 后端要的四个 dll 是否齐全。
fn find_cuda_dll(llama_dir: &str) -> bool {
    if llama_dir.is_empty() {
        return false;
    }
    for n in [
        "ggml-cuda.dll",
        "cublas64_13.dll",
        "cublasLt64_13.dll",
        "cudart64_13.dll",
    ] {
        if !Path::new(llama_dir).join(n).is_file() {
            return false;
        }
    }
    true
}

/// 跑 powershell 拿 NVIDIA 显卡名（超时 15s，失败返回 Err）。
fn probe_gpu_name() -> Result<String, String> {
    let ps = "Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'NVIDIA' } | Select-Object -First 1 -ExpandProperty Name";
    let mut cmd = Command::new("powershell");
    cmd.args(["-NoProfile", "-NonInteractive", "-Command", ps])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    let mut child = cmd.spawn().map_err(|e| format!("{}", e))?;
    let stdout = child.stdout.take();
    let deadline = Instant::now() + Duration::from_secs(15);
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) => {
                if Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err("subprocess.TimeoutExpired: 15".to_string());
                }
                std::thread::sleep(Duration::from_millis(100));
            }
            Err(e) => return Err(format!("{}", e)),
        }
    }
    let mut buf = Vec::new();
    if let Some(mut s) = stdout {
        let _ = s.read_to_end(&mut buf);
    }
    Ok(String::from_utf8_lossy(&buf).trim().to_string())
}

/// 等价 gpu_available：有 N 卡名 + 系统 nvcuda.dll + llama.cpp 目录里 CUDA dll 齐。
/// 结果进程内缓存（Python _GPU_CACHE），命中缓存不再打日志。
fn gpu_available(llama_dir: &str) -> bool {
    static CACHE: OnceLock<bool> = OnceLock::new();
    *CACHE.get_or_init(|| {
        let mut ok = false;
        let mut name = String::new();
        match probe_gpu_name() {
            Ok(n) => {
                name = n;
                if !name.is_empty() {
                    let nvcuda = win_dir().join("System32").join("nvcuda.dll");
                    ok = nvcuda.is_file() && find_cuda_dll(llama_dir);
                }
            }
            Err(e) => {
                crate::log!("gpu probe error: {}", py_repr(&e));
                ok = false;
                name.clear();
            }
        }
        crate::log!(
            "gpu probe: available={} name={} cuda_dlls={}",
            py_bool(ok),
            py_repr(&name),
            py_bool(find_cuda_dll(llama_dir))
        );
        ok
    })
}

fn llama_dir_of(cfg: &AsrCfg) -> String {
    Path::new(&cfg.llama_server)
        .parent()
        .map(|p| p.to_string_lossy().to_string())
        .unwrap_or_default()
}

/// 等价 asr_device：把配置值解析成实际要用的 "cpu" / "gpu"。
fn resolve_device(cfg: &AsrCfg) -> String {
    let raw = cfg.device.trim().to_lowercase();
    let val = if raw == "auto" || raw == "cpu" || raw == "gpu" {
        raw
    } else {
        ASR_DEVICE_DEFAULT.to_string()
    };
    if val == "cpu" {
        return "cpu".to_string();
    }
    let ok = gpu_available(&llama_dir_of(cfg));
    if val == "gpu" && !ok {
        crate::log!("asr_device=gpu requested but no usable GPU -> falling back to CPU");
        return "cpu".to_string();
    }
    if ok {
        "gpu".to_string()
    } else {
        "cpu".to_string()
    }
}

pub fn load_cfg() -> AsrCfg {
    let settings = crate::cfg::read_raw();
    let value = |k: &str| settings.get(k).map(String::as_str).unwrap_or_default();
    let cloud = value("asr_backend").eq_ignore_ascii_case("cloud");
    let (local_model, local_mmproj, llama_server) = if cloud {
        Default::default()
    } else {
        let legacy: Vec<_> = std::env::var_os("RIME_VOICE_DIR")
            .filter(|v| !v.is_empty())
            .and_then(|v| std::path::absolute(v).ok())
            .into_iter()
            .chain([exe_dir(), crate::cfg::rime_dir()])
            .collect();
        let (model, projector) = local_pair(value("model_dir"), &legacy).unwrap_or_default();
        (
            model.to_string_lossy().into_owned(),
            projector.to_string_lossy().into_owned(),
            find_llama_server(),
        )
    };
    AsrCfg {
        backend: if cloud { "cloud" } else { ASR_BACKEND_DEFAULT }.into(),
        local_model,
        local_mmproj,
        llama_server,
        host: ASR_HOST_DEFAULT.to_string(),
        port: ASR_PORT_DEFAULT,
        device: value("asr_device").to_ascii_lowercase(),
        threads: resolve_threads(ASR_THREADS_DEFAULT),
        cloud_url: base_url_now_from(value("asr_base_url")),
        cloud_key: String::new(),
        cloud_model: value("asr_model").to_owned(),
    }
}

fn is_cloud_backend(cfg: &AsrCfg) -> bool {
    cfg.backend.trim().eq_ignore_ascii_case("cloud")
}

pub fn is_cloud(cfg: &AsrCfg) -> bool {
    // 契约：backend=="cloud" 且 url/model 非空（「真的能走云端」才算云端）
    is_cloud_backend(cfg)
        && !base_url_now(cfg).trim().is_empty()
        && !model_now(cfg).trim().is_empty()
}

fn base_url_now_from(raw: &str) -> String {
    let v = raw.trim();
    if v.is_empty() {
        ASR_BASE_URL_DEFAULT.to_string()
    } else {
        v.trim_end_matches('/').to_string()
    }
}

fn base_url_now(cfg: &AsrCfg) -> String {
    base_url_now_from(&cfg.cloud_url)
}

fn model_now(cfg: &AsrCfg) -> String {
    cfg.cloud_model.trim().to_owned()
}

fn language_now() -> String {
    let v = setting("asr_language").unwrap_or_default();
    if v.is_empty() {
        ASR_LANGUAGE_DEFAULT.to_string()
    } else {
        v
    }
}

pub fn backend_label(cfg: &AsrCfg) -> String {
    if is_cloud_backend(cfg) {
        let model = model_now(cfg);
        let model = if model.is_empty() {
            "(empty)".to_string()
        } else {
            model
        };
        format!("cloud url={} model={}", base_url_now(cfg), model)
    } else {
        "local".to_string()
    }
}

/// 启动时打一行「当前用哪个 ASR 后端」；key 永远不进日志。
pub fn log_backend(cfg: &AsrCfg) {
    crate::log!("asr backend={}", backend_label(cfg));
}

// ---------------------------------------------------------------- 本地后端

fn alive_at(host: &str, port: u16, timeout: f64) -> bool {
    let req = http::Request {
        method: "GET",
        url: format!("http://{}:{}/health", host, port),
        headers: Vec::new(),
        body: Vec::new(),
        timeout_secs: timeout,
    };
    match http::send(&req) {
        // >=400（模型加载中 llama-server 回 503）算未就绪
        Ok(r) => r.status == 200,
        Err(_) => false,
    }
}

pub fn local_alive(timeout: f64) -> bool {
    alive_at(ASR_HOST_DEFAULT, ASR_PORT_DEFAULT, timeout)
}

// llama-server 使用 -np 1；预热、预览、最终转写持有同一把锁直到请求结束，
// 避免双启动或另一轮录音在本轮 POST 前切换模型。退出不必等网络超时。
static LOCAL_REQUEST: Mutex<()> = Mutex::new(());
static SERVER: Mutex<Option<(std::process::Child, AsrCfg)>> = Mutex::new(None);
static EXITING: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

fn stop_owned() {
    if let Some((mut child, _)) = SERVER.lock().unwrap_or_else(|e| e.into_inner()).take() {
        let _ = child.kill();
        let _ = child.wait();
    }
}

pub fn shutdown_local() {
    EXITING.store(true, std::sync::atomic::Ordering::Release);
    stop_owned();
}

// 对非本进程启动的服务，不能仅凭 3966 端口的 /health 把音频交出去。
fn server_matches(cfg: &AsrCfg) -> bool {
    let req = http::Request {
        method: "GET",
        url: format!("http://{}:{}/props", cfg.host, cfg.port),
        headers: Vec::new(),
        body: Vec::new(),
        timeout_secs: 2.0,
    };
    let Ok(resp) = http::send(&req) else {
        return false;
    };
    if resp.status != 200 {
        return false;
    }
    let data = parse_json(&String::from_utf8_lossy(&resp.body));
    matches!(data.as_ref().and_then(|v| v.get("model_path")), Some(J::Str(path)) if Path::new(path) == Path::new(&cfg.local_model))
}

fn valid_gguf(path: &str) -> bool {
    let mut magic = [0; 4];
    std::fs::File::open(path)
        .and_then(|mut file| file.read_exact(&mut magic))
        .is_ok()
        && magic == *b"GGUF"
}

fn start_server(cfg: &AsrCfg, wait: f64) -> bool {
    if cfg.host != ASR_HOST_DEFAULT || EXITING.load(std::sync::atomic::Ordering::Acquire) {
        note_err("本地识别服务不可用");
        return false;
    }
    if !valid_gguf(&cfg.local_model) || !valid_gguf(&cfg.local_mmproj) {
        note_err("请在模型目录保留一对有效的 Qwen3-ASR GGUF 和 mmproj");
        return false;
    }
    let same = SERVER
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .as_mut()
        .is_some_and(|(child, old)| {
            old.local_model == cfg.local_model
                && old.local_mmproj == cfg.local_mmproj
                && old.port == cfg.port
                && old.device == cfg.device
                && old.threads == cfg.threads
                && old.llama_server == cfg.llama_server
                && matches!(child.try_wait(), Ok(None))
        });
    if same && alive_at(&cfg.host, cfg.port, 1.0) {
        return true;
    }
    stop_owned();
    if alive_at(&cfg.host, cfg.port, 0.5) {
        if server_matches(cfg) {
            return true;
        }
        note_err("本地端口已被其他服务或模型占用");
        return false;
    }
    if !Path::new(&cfg.llama_server).is_file() {
        note_err("缺少本地运行时 llama.cpp\\llama-server.exe");
        return false;
    }
    let device = resolve_device(cfg);
    let port_s = cfg.port.to_string();
    let mut args: Vec<String> = vec![
        "-m".to_string(),
        cfg.local_model.clone(),
        "--mmproj".to_string(),
        cfg.local_mmproj.clone(),
        "--host".to_string(),
        cfg.host.clone(),
        "--port".to_string(),
        port_s,
        "--ctx-size".to_string(),
        "4096".to_string(),
        "-np".to_string(),
        "1".to_string(),
    ];
    if device == "gpu" {
        // 全部层放显存；GPU 推理时 CPU 只做前后处理，线程开小一点更省
        args.push("-ngl".to_string());
        args.push("99".to_string());
        args.push("-t".to_string());
        args.push(std::cmp::min(4usize, phys_cores()).to_string());
    } else {
        args.extend(["-ngl".into(), "0".into(), "--no-mmproj-offload".into()]);
        let t = cfg.threads.to_string();
        args.push("-t".to_string());
        args.push(t.clone());
        args.push("-tb".to_string());
        args.push(t);
    }
    args.push("--offline".to_string());
    args.push("--no-webui".to_string());
    args.push("--no-warmup".to_string());
    crate::log!("asr device={}", device);

    let mut cmd = Command::new(&cfg.llama_server);
    cmd.args(&args)
        .current_dir(
            Path::new(&cfg.llama_server)
                .parent()
                .unwrap_or(Path::new(".")),
        )
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    {
        let mut server = SERVER.lock().unwrap_or_else(|e| e.into_inner());
        if EXITING.load(std::sync::atomic::Ordering::Acquire) {
            return false;
        }
        match cmd.spawn() {
            Ok(child) => *server = Some((child, cfg.clone())),
            Err(e) => {
                crate::log!("asr spawn failed: {}", e);
                note_err("识别服务启动失败，请检查 llama.cpp 运行时");
                return false;
            }
        }
    }
    let t0 = Instant::now();
    while t0.elapsed().as_secs_f64() < wait {
        let ready = alive_at(&cfg.host, cfg.port, 2.0);
        let running = SERVER
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_mut()
            .is_some_and(|(child, _)| matches!(child.try_wait(), Ok(None)));
        if !running {
            stop_owned();
            note_err("本地识别服务已退出，请检查 llama.cpp 版本和模型");
            return false;
        }
        if ready {
            if !server_matches(cfg) {
                stop_owned();
                note_err("本地服务未加载所选模型，请检查端口和运行时版本");
                return false;
            }
            crate::log!("asr server ready in {:.1}s", t0.elapsed().as_secs_f64());
            return true;
        }
        std::thread::sleep(Duration::from_millis(500));
    }
    stop_owned();
    note_err("本地识别服务启动超时");
    false
}

pub fn ensure_local(cfg: &AsrCfg) -> bool {
    if is_cloud_backend(cfg) {
        return true;
    }
    let _request = LOCAL_REQUEST.lock().unwrap_or_else(|e| e.into_inner());
    start_server(cfg, ASR_BOOT_TIMEOUT)
}

// ---------------------------------------------------------------- wav

/// int16 单声道 16k 采样 -> 44 字节 RIFF 头 + PCM（等价 wave 模块输出）。
pub fn wav_bytes(samples: &[i16]) -> Vec<u8> {
    let data_len = (samples.len() * 2) as u32;
    let mut out = Vec::with_capacity(44 + data_len as usize);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&(36 + data_len).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&16u32.to_le_bytes()); // fmt 块大小
    out.extend_from_slice(&1u16.to_le_bytes()); // PCM
    out.extend_from_slice(&1u16.to_le_bytes()); // 单声道
    out.extend_from_slice(&SAMPLE_RATE.to_le_bytes());
    out.extend_from_slice(&(SAMPLE_RATE * 2).to_le_bytes()); // 字节率
    out.extend_from_slice(&2u16.to_le_bytes()); // 块对齐
    out.extend_from_slice(&16u16.to_le_bytes()); // 位深
    out.extend_from_slice(b"data");
    out.extend_from_slice(&data_len.to_le_bytes());
    for s in samples {
        out.extend_from_slice(&s.to_le_bytes());
    }
    out
}

// ---------------------------------------------------------------- 清洗

/// 标点判定：近似 Python unicodedata.category(ch).startswith("P")。
/// 不引入 unicode 依赖，用区间表覆盖 ASR 输出实际会出现的标点
/// （ASCII / 拉丁补充 / 通用标点 / CJK / 全角）。
fn is_punct(c: char) -> bool {
    let u = c as u32;
    matches!(
        u,
        // ASCII：排除 $ + < = > ^ 反引号 | ~（Unicode 里是 Sc/Sm/Sk，不是 P 类）
        0x21..=0x23
            | 0x25..=0x2F
            | 0x3A..=0x3B
            | 0x3F..=0x40
            | 0x5B..=0x5D
            | 0x5F
            | 0x7B
            | 0x7D
            // Latin-1 补充：¡ § « ¶ · » ¿
            | 0xA1
            | 0xA7
            | 0xAB
            | 0xB6
            | 0xB7
            | 0xBB
            | 0xBF
            // 通用标点 U+2010..U+2027 / U+2030..U+205E
            | 0x2010..=0x2027
            | 0x2030..=0x2043
            | 0x2045..=0x2051
            | 0x2053..=0x205E
            // 补充标点 U+2E00..U+2E7F
            | 0x2E00..=0x2E7F
            // CJK 符号与标点
            | 0x3001..=0x3003
            | 0x3008..=0x3011
            | 0x3014..=0x301F
            | 0x3030
            | 0x303D
            | 0x30FB
            | 0xFE10..=0xFE19
            | 0xFE30..=0xFE52
            | 0xFE54..=0xFE61
            | 0xFE63
            | 0xFE68
            | 0xFE6A..=0xFE6B
            // 全角 ASCII 标点（排除全角 ＄＋＜＝＞＾｀｜～）
            | 0xFF01..=0xFF03
            | 0xFF05..=0xFF0A
            | 0xFF0C..=0xFF0F
            | 0xFF1A..=0xFF1B
            | 0xFF1F..=0xFF20
            | 0xFF3B
            | 0xFF3D
            | 0xFF5B
            | 0xFF5D
            | 0xFF5F..=0xFF65
    )
}

fn punct_space_enabled() -> bool {
    match setting("punct_to_space") {
        Some(v) => {
            let l = v.to_lowercase();
            l == "1" || l == "true" || l == "on" || l == "yes"
        }
        None => true,
    }
}

/// 标点转空格；数字之间的 . 和 , 保留（3.14 / 1,000）。
fn punct_to_space(text: &str) -> String {
    if text.is_empty() {
        return String::new();
    }
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::with_capacity(text.len());
    for (i, &ch) in chars.iter().enumerate() {
        if is_punct(ch) {
            if (ch == '.' || ch == ',')
                && i > 0
                && i + 1 < chars.len()
                && chars[i - 1].is_numeric()
                && chars[i + 1].is_numeric()
            {
                out.push(ch);
                continue;
            }
            out.push(' ');
        } else {
            out.push(ch);
        }
    }
    // 连续空格合并（只合并 ASCII 空格），再 strip
    let mut merged = String::with_capacity(out.len());
    let mut prev_space = false;
    for c in out.chars() {
        if c == ' ' {
            if prev_space {
                continue;
            }
            prev_space = true;
        } else {
            prev_space = false;
        }
        merged.push(c);
    }
    merged.trim().to_string()
}

/// 等价 _asr_clean：剥 <asr_text> 前导、删结束标签、过滤提示词回声、标点转空格。
pub fn clean(s: &str) -> String {
    let mut text = match s.find("<asr_text>") {
        Some(i) => s[i + "<asr_text>".len()..].to_string(),
        None => s.to_string(),
    };
    text = text.replace("</asr_text>", "");
    text = text.trim().to_string();
    let low = text.to_lowercase();
    for echo in PROMPT_ECHOES {
        if low.contains(echo) {
            crate::log!(
                "asr prompt echo filtered: {}",
                py_repr(&trunc_chars(&text, 60))
            );
            return String::new();
        }
    }
    if punct_space_enabled() {
        punct_to_space(&text)
    } else {
        text
    }
}

// ---------------------------------------------------------------- 本地转写

/// 等价 _asr_post：multipart(file/model/language) → {"text": ...}；
/// HTTP 或 JSON 失败返回 None（空串是合法结果）。
fn post_multipart(
    url: &str,
    wav: &[u8],
    model: &str,
    language: &str,
    timeout: f64,
    headers: &[(String, String)],
    tag: &str,
) -> Option<String> {
    let fields = vec![
        ("model".to_string(), model.to_string()),
        ("language".to_string(), language.to_string()),
    ];
    let (ctype, body) = http::multipart(&fields, Some(("file", "speech.wav", "audio/wav", wav)));
    let mut hdrs: Vec<(String, String)> = vec![("Content-Type".to_string(), ctype)];
    hdrs.extend_from_slice(headers);
    let req = http::Request {
        method: "POST",
        url: url.to_string(),
        headers: hdrs,
        body,
        timeout_secs: timeout,
    };
    let resp = match http::send(&req) {
        Ok(r) => r,
        Err(e) => {
            crate::log!("{} http error: {}", tag, py_repr(&e));
            note_err("连不上识别服务");
            return None;
        }
    };
    if !(200..300).contains(&resp.status) {
        crate::log!("{} http error: {}", tag, resp.status);
        note_err(format!(
            "识别服务返回 HTTP {}：{}",
            resp.status,
            body_hint(&resp.body)
        ));
        return None;
    }
    let data = parse_json(&String::from_utf8_lossy(&resp.body));
    match data.as_ref().and_then(|v| v.get("text")) {
        Some(J::Str(text)) => Some(text.clone()),
        _ => {
            note_err("识别服务返回异常（缺少 text 字段）");
            None
        }
    }
}

fn recognize_local(cfg: &AsrCfg, wav: &[u8]) -> Option<String> {
    let _request = LOCAL_REQUEST.lock().unwrap_or_else(|e| e.into_inner());
    if !start_server(cfg, ASR_BOOT_TIMEOUT) {
        return None;
    }
    let url = format!("http://{}:{}/v1/audio/transcriptions", cfg.host, cfg.port);
    post_multipart(&url, wav, "qwen3-asr", "zh", ASR_TIMEOUT, &[], "asr").map(|t| clean(&t))
}

// ---------------------------------------------------------------- 云端转写

fn is_mimo(base_url: &str, model: &str) -> bool {
    base_url.to_lowercase().contains("xiaomimimo") || model.to_lowercase().starts_with("mimo-")
}

/// 等价 _asr_mimo_content：字符串直接用；内容块列表按 text 字段拼接。
fn mimo_content(v: Option<&J>) -> String {
    match v {
        Some(J::Str(s)) => s.clone(),
        Some(J::Arr(items)) => items
            .iter()
            .filter(|it| matches!(it, J::Obj(_)))
            .map(|it| match it.get("text") {
                Some(J::Str(s)) => s.clone(),
                _ => String::new(),
            })
            .collect::<Vec<_>>()
            .join(""),
        Some(J::Null) | None => String::new(),
        Some(other) => py_str(other),
    }
}

fn b64(data: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity((data.len() + 2) / 3 * 4);
    for chunk in data.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = *chunk.get(1).unwrap_or(&0) as u32;
        let b2 = *chunk.get(2).unwrap_or(&0) as u32;
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(T[((n >> 18) & 63) as usize] as char);
        out.push(T[((n >> 12) & 63) as usize] as char);
        if chunk.len() > 1 {
            out.push(T[((n >> 6) & 63) as usize] as char);
        } else {
            out.push('=');
        }
        if chunk.len() > 2 {
            out.push(T[(n & 63) as usize] as char);
        } else {
            out.push('=');
        }
    }
    out
}

fn jstr(s: &str) -> String {
    let mut o = String::with_capacity(s.len() + 2);
    o.push('"');
    for c in s.chars() {
        match c {
            '"' => o.push_str("\\\""),
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            '\t' => o.push_str("\\t"),
            c if (c as u32) < 0x20 => o.push_str(&format!("\\u{:04x}", c as u32)),
            c => o.push(c),
        }
    }
    o.push('"');
    o
}

/// MiMo ASR 请求体：input_audio(base64 wav) + max_tokens:100（只有一个 audio 块）。
fn mimo_payload(model: &str, wav: &[u8], stream: bool) -> Vec<u8> {
    let data = b64(wav);
    let mut s = String::with_capacity(data.len() + 256);
    s.push_str("{\"model\":");
    s.push_str(&jstr(model));
    s.push_str(",\"messages\":[{\"role\":\"user\",\"content\":[{\"type\":\"input_audio\",\"input_audio\":{\"data\":");
    s.push_str(&jstr(&data));
    s.push_str(",\"format\":\"wav\"}}]}]");
    s.push_str(",\"max_tokens\":100");
    if stream {
        s.push_str(",\"stream\":true");
    }
    s.push('}');
    s.into_bytes()
}

fn keep_chars(acc: &[String]) -> usize {
    acc.iter().map(|s| s.chars().count()).sum()
}

fn stream_error_log(tag: &str, kind: &str, acc: &[String]) {
    crate::log!(
        "{} stream error ({}); keeping {} received chars",
        tag,
        kind,
        keep_chars(acc)
    );
}

/// 处理一个 SSE 事件；返回 true = 继续读，false = 已终止（结果写入 final_text）。
fn handle_sse_event(
    event: &str,
    acc: &mut Vec<String>,
    final_text: &mut Option<String>,
    tag: &str,
    consumer: &mut dyn FnMut(&str) -> bool,
) -> bool {
    if event.trim() == "[DONE]" {
        *final_text = Some(acc.join("").trim().to_string());
        return false;
    }
    let data = match parse_json(event) {
        Some(d) => d,
        None => {
            stream_error_log(tag, "JSONDecodeError", acc);
            *final_text = if acc.is_empty() {
                None
            } else {
                Some(acc.join("").trim().to_string())
            };
            return false;
        }
    };
    if data.get("error").map(|v| v.truthy()).unwrap_or(false) {
        stream_error_log(tag, "ValueError", acc);
        *final_text = if acc.is_empty() {
            None
        } else {
            Some(acc.join("").trim().to_string())
        };
        return false;
    }
    let choices: &[J] = match data.get("choices") {
        Some(J::Arr(a)) => a.as_slice(),
        _ => &[],
    };
    if choices.is_empty() {
        return true; // usage / 心跳不含文字
    }
    let choice = &choices[0];
    let delta = mimo_content(choice.get("delta").and_then(|d| d.get("content")));
    if !delta.is_empty() {
        acc.push(delta);
        let joined = acc.join("");
        if !consumer(&joined) {
            crate::log!("{} stream stopped by consumer", tag);
            *final_text = Some(joined.trim().to_string());
            return false;
        }
    }
    if choice
        .get("finish_reason")
        .map(|v| !matches!(v, J::Null))
        .unwrap_or(false)
    {
        *final_text = Some(acc.join("").trim().to_string());
        return false;
    }
    true
}

/// 读 MiMo 的 SSE 流：逐事件累积，回调给消费方；断流时保留已收到的文字。
fn read_mimo_stream(
    req: &http::Request,
    tag: &str,
    consumer: &mut dyn FnMut(&str) -> bool,
) -> Option<String> {
    let mut acc: Vec<String> = Vec::new();
    let mut data_lines: Vec<String> = Vec::new();
    let mut final_text: Option<Option<String>> = None;
    let mut finished = false;
    // 下面 match 的 Ok 分支一定会赋值、Err 分支一定提前 return，
    // 所以这里不做无意义初始化（否则 rustc 会报 unused_assignments）。
    let was_sse: bool;
    let raw_out: Vec<u8>;
    let status_out: u16;

    {
        let mut on_line = |line: &str| -> bool {
            if line.is_empty() {
                if !data_lines.is_empty() {
                    let event = data_lines.join("\n");
                    data_lines.clear();
                    let mut fin = None;
                    let cont = handle_sse_event(&event, &mut acc, &mut fin, tag, consumer);
                    if !cont {
                        final_text = Some(fin);
                        finished = true;
                        return false;
                    }
                }
                return true;
            }
            if let Some(rest) = line.strip_prefix("data:") {
                let value = rest.strip_prefix(' ').unwrap_or(rest);
                data_lines.push(value.to_string());
            }
            true
        };
        match http::send_auto(req, &mut on_line) {
            Ok((status, ctype, raw)) => {
                status_out = status;
                was_sse = ctype.to_ascii_lowercase().contains("text/event-stream");
                raw_out = raw;
            }
            Err(e) => {
                if acc.is_empty() && data_lines.is_empty() {
                    crate::log!("{} http error: {}", tag, py_repr(&e));
                    note_err("连不上云端识别服务");
                    return None;
                }
                // 流已经读到一半才断：Python 在 _asr_read_mimo_stream 内部把它记成 stream error
                stream_error_log(tag, "OSError", &acc);
                return Some(acc.join("").trim().to_string());
            }
        }
    }
    if status_out >= 400 {
        crate::log!(
            "{} http error: {}",
            tag,
            py_repr(&format!("HTTP Error {}", status_out))
        );
        note_err(format!(
            "云端识别返回 HTTP {}：{}",
            status_out,
            body_hint(&raw_out)
        ));
        return None;
    }
    if !finished && was_sse {
        // EOF 前最后一个事件没有结尾空行，也要处理
        if !data_lines.is_empty() {
            let event = data_lines.join("\n");
            data_lines.clear();
            let mut fin = None;
            let mut c2 = consumer;
            if !handle_sse_event(&event, &mut acc, &mut fin, tag, &mut c2) {
                final_text = Some(fin);
                finished = true;
            }
        }
    }
    if !finished {
        if was_sse {
            // 没有 [DONE] / finish_reason 流就结束了
            stream_error_log(tag, "ValueError", &acc);
            if acc.is_empty() {
                note_err("云端流式返回中断，没拿到文字");
            }
            return if acc.is_empty() {
                None
            } else {
                Some(acc.join("").trim().to_string())
            };
        }
        // 网关忽略了 stream=true，退回完整 JSON 解析
        return parse_mimo_body(&raw_out, tag);
    }
    final_text.unwrap_or(None)
}

/// 完整（非流式）响应体 -> content；解析失败按 bad response / unexpected body 记日志。
fn parse_mimo_body(raw: &[u8], tag: &str) -> Option<String> {
    let raw_str = String::from_utf8_lossy(raw).to_string();
    let data = match parse_json(&raw_str) {
        Some(d) => d,
        None => {
            crate::log!("{} bad response: {}", tag, trunc_chars(&raw_str, 200));
            note_err("云端识别返回异常（不是 JSON）");
            return None;
        }
    };
    let msg = data
        .get("choices")
        .and_then(|c| c.index(0))
        .and_then(|c| c.get("message"));
    match msg {
        Some(m) if matches!(m, J::Obj(_)) => {
            Some(mimo_content(m.get("content")).trim().to_string())
        }
        _ => {
            crate::log!("{} unexpected body: {}", tag, trunc_chars(&raw_str, 200));
            note_err("云端返回里没有识别结果");
            None
        }
    }
}

fn post_mimo(
    url: &str,
    wav: &[u8],
    model: &str,
    timeout: f64,
    headers: &[(String, String)],
    on_partial: Option<&mut dyn FnMut(&str) -> bool>,
) -> Option<String> {
    let tag = "asr mimo";
    let streaming = on_partial.is_some();
    let mut hdrs: Vec<(String, String)> =
        vec![("Content-Type".to_string(), "application/json".to_string())];
    if streaming {
        hdrs.push(("Accept".to_string(), "text/event-stream".to_string()));
    }
    hdrs.extend_from_slice(headers);
    let req = http::Request {
        method: "POST",
        url: url.to_string(),
        headers: hdrs,
        body: mimo_payload(model, wav, streaming),
        timeout_secs: timeout,
    };
    match on_partial {
        Some(consumer) => read_mimo_stream(&req, tag, consumer),
        None => match http::send(&req) {
            Ok(resp) => {
                if resp.status >= 400 {
                    crate::log!(
                        "{} http error: {}",
                        tag,
                        py_repr(&format!("HTTP Error {}", resp.status))
                    );
                    note_err(format!(
                        "云端识别返回 HTTP {}：{}",
                        resp.status,
                        body_hint(&resp.body)
                    ));
                    return None;
                }
                parse_mimo_body(&resp.body, tag)
            }
            Err(e) => {
                crate::log!("{} http error: {}", tag, py_repr(&e));
                note_err("连不上云端识别服务");
                None
            }
        },
    }
}

fn recognize_cloud(
    cfg: &AsrCfg,
    wav: &[u8],
    on_partial: Option<&mut dyn FnMut(&str) -> bool>,
) -> Option<String> {
    let model = model_now(cfg);
    if model.is_empty() {
        crate::log!("asr cloud: asr_model empty -> skip (fill it in settings)");
        note_err("未配置云端模型（设置里填 asr_model）");
        return None;
    }
    let base = base_url_now(cfg);
    let key = match crate::cfg::api_key("asr_api_key") {
        Ok(v) => v.unwrap_or_default(),
        Err(_) => {
            note_err("无法读取云端识别密钥，请在设置中重新保存");
            return None;
        }
    };
    // 云端录音期间若切换了服务，不能把新密钥和录音发到旧地址。
    let current = crate::cfg::read_raw();
    let current_url = current
        .get("asr_base_url")
        .map(String::as_str)
        .unwrap_or_default();
    if !current
        .get("asr_backend")
        .is_some_and(|s| s.eq_ignore_ascii_case("cloud"))
        || base_url_now_from(current_url) != base
        || current.get("asr_model") != Some(&model)
    {
        note_err("云端识别设置已更改，请重新录音");
        return None;
    }
    let mut headers: Vec<(String, String)> = Vec::new();
    if key.is_empty() {
        crate::log!("asr cloud: asr_api_key empty, request without Authorization");
    } else {
        headers.push(("Authorization".to_string(), format!("Bearer {}", key)));
    }
    let text = if is_mimo(&base, &model) {
        let url = format!("{}/chat/completions", base);
        match on_partial {
            Some(consumer) => {
                // 提示词尚未到齐时先缓冲，避免把 "Tran" 一类半截回声上屏
                let mut partial = |raw: &str| -> bool {
                    let low = raw.trim().to_lowercase();
                    if PROMPT_ECHOES.iter().any(|echo| echo.starts_with(&low)) {
                        return true;
                    }
                    consumer(&clean(raw))
                };
                post_mimo(
                    &url,
                    wav,
                    &model,
                    ASR_CLOUD_TIMEOUT,
                    &headers,
                    Some(&mut partial),
                )
            }
            None => post_mimo(&url, wav, &model, ASR_CLOUD_TIMEOUT, &headers, None),
        }
    } else {
        let url = format!("{}/audio/transcriptions", base);
        post_multipart(
            &url,
            wav,
            &model,
            &language_now(),
            ASR_CLOUD_TIMEOUT,
            &headers,
            "asr cloud",
        )
    };
    text.map(|t| clean(&t))
}

// ---------------------------------------------------------------- 公共入口

pub fn transcribe(cfg: &AsrCfg, wav: &[u8]) -> Option<String> {
    let _ = take_err(); // 清掉上一轮的失败原因，别串到这一轮
    if is_cloud_backend(cfg) {
        recognize_cloud(cfg, wav, None)
    } else {
        recognize_local(cfg, wav)
    }
}

pub fn transcribe_stream(
    cfg: &AsrCfg,
    wav: &[u8],
    on_partial: &mut dyn FnMut(&str) -> bool,
) -> Option<String> {
    let _ = take_err();
    if is_cloud_backend(cfg) {
        recognize_cloud(cfg, wav, Some(on_partial))
    } else {
        // 本地 llama-server 不做流式，忽略回调（与 Python 一致）
        recognize_local(cfg, wav)
    }
}

// ---------------------------------------------------------------- 极简 JSON

/// 极简 JSON 值（不引 serde）：对象保留键序与重复键，取值时取**最后**一个
/// 同名键，与 Python dict 的覆盖行为一致。
#[derive(Debug, Clone)]
enum J {
    Null,
    Bool(bool),
    Num(f64),
    Str(String),
    Arr(Vec<J>),
    Obj(Vec<(String, J)>),
}

impl J {
    fn get(&self, key: &str) -> Option<&J> {
        match self {
            J::Obj(kv) => kv.iter().rev().find(|(k, _)| k == key).map(|(_, v)| v),
            _ => None,
        }
    }
    fn index(&self, i: usize) -> Option<&J> {
        match self {
            J::Arr(a) => a.get(i),
            _ => None,
        }
    }
    /// Python 风格真值判定
    fn truthy(&self) -> bool {
        match self {
            J::Null => false,
            J::Bool(b) => *b,
            J::Num(n) => *n != 0.0,
            J::Str(s) => !s.is_empty(),
            J::Arr(a) => !a.is_empty(),
            J::Obj(o) => !o.is_empty(),
        }
    }
}

/// 非字符串值转成近似 Python str() 的文本（JSON 里 text/content 理论上都是字符串）。
fn py_str(v: &J) -> String {
    match v {
        J::Null => "None".to_string(),
        J::Bool(b) => py_bool(*b).to_string(),
        J::Num(n) => {
            if n.fract() == 0.0 && n.abs() < 1e16 {
                format!("{}", *n as i64)
            } else {
                format!("{}", n)
            }
        }
        J::Str(s) => s.clone(),
        J::Arr(_) | J::Obj(_) => String::new(),
    }
}

fn parse_json(s: &str) -> Option<J> {
    let b = s.as_bytes();
    let mut i = 0usize;
    let v = parse_value(b, &mut i)?;
    skip_ws(b, &mut i);
    if i != b.len() {
        return None;
    }
    Some(v)
}

fn skip_ws(b: &[u8], i: &mut usize) {
    while *i < b.len() && matches!(b[*i], b' ' | b'\t' | b'\n' | b'\r') {
        *i += 1;
    }
}

fn parse_value(b: &[u8], i: &mut usize) -> Option<J> {
    skip_ws(b, i);
    match *b.get(*i)? {
        b'{' => parse_obj(b, i),
        b'[' => parse_arr(b, i),
        b'"' => parse_string(b, i).map(J::Str),
        b't' => parse_lit(b, i, b"true", J::Bool(true)),
        b'f' => parse_lit(b, i, b"false", J::Bool(false)),
        b'n' => parse_lit(b, i, b"null", J::Null),
        _ => parse_number(b, i),
    }
}

fn parse_lit(b: &[u8], i: &mut usize, lit: &[u8], v: J) -> Option<J> {
    if b.len() >= *i + lit.len() && &b[*i..*i + lit.len()] == lit {
        *i += lit.len();
        Some(v)
    } else {
        None
    }
}

fn parse_number(b: &[u8], i: &mut usize) -> Option<J> {
    let start = *i;
    if *i < b.len() && (b[*i] == b'-' || b[*i] == b'+') {
        *i += 1;
    }
    while *i < b.len()
        && (b[*i].is_ascii_digit() || matches!(b[*i], b'.' | b'e' | b'E' | b'+' | b'-'))
    {
        *i += 1;
    }
    if start == *i {
        return None;
    }
    std::str::from_utf8(&b[start..*i])
        .ok()?
        .parse::<f64>()
        .ok()
        .map(J::Num)
}

fn parse_string(b: &[u8], i: &mut usize) -> Option<String> {
    if *b.get(*i)? != b'"' {
        return None;
    }
    *i += 1;
    let mut out = String::new();
    loop {
        let c = *b.get(*i)?;
        *i += 1;
        match c {
            b'"' => return Some(out),
            b'\\' => {
                let e = *b.get(*i)?;
                *i += 1;
                match e {
                    b'"' => out.push('"'),
                    b'\\' => out.push('\\'),
                    b'/' => out.push('/'),
                    b'b' => out.push('\u{8}'),
                    b'f' => out.push('\u{c}'),
                    b'n' => out.push('\n'),
                    b'r' => out.push('\r'),
                    b't' => out.push('\t'),
                    b'u' => {
                        let cp = parse_hex4(b, i)?;
                        if (0xD800..0xDC00).contains(&cp) {
                            // 高代理：尝试配对后面的低代理
                            let mut paired = false;
                            if b.get(*i) == Some(&b'\\') && b.get(*i + 1) == Some(&b'u') {
                                let save = *i;
                                *i += 2;
                                if let Some(lo) = parse_hex4(b, i) {
                                    if (0xDC00..0xE000).contains(&lo) {
                                        let ch = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                                        out.push(char::from_u32(ch).unwrap_or('\u{fffd}'));
                                        paired = true;
                                    }
                                }
                                if !paired {
                                    *i = save;
                                }
                            }
                            if !paired {
                                out.push('\u{fffd}');
                            }
                        } else if (0xDC00..0xE000).contains(&cp) {
                            out.push('\u{fffd}');
                        } else {
                            out.push(char::from_u32(cp).unwrap_or('\u{fffd}'));
                        }
                    }
                    _ => return None,
                }
            }
            _ => {
                // 逐字节拼回 UTF-8：把首字节连同后续续字节一起解码
                let start = *i - 1;
                let mut end = *i;
                while end < b.len() && (b[end] & 0xC0) == 0x80 {
                    end += 1;
                }
                let end = end.max(start + 1);
                out.push_str(&String::from_utf8_lossy(&b[start..end]));
                *i = end;
            }
        }
    }
}

fn parse_hex4(b: &[u8], i: &mut usize) -> Option<u32> {
    if *i + 4 > b.len() {
        return None;
    }
    let s = std::str::from_utf8(&b[*i..*i + 4]).ok()?;
    let v = u32::from_str_radix(s, 16).ok()?;
    *i += 4;
    Some(v)
}

fn parse_arr(b: &[u8], i: &mut usize) -> Option<J> {
    *i += 1; // '['
    let mut out = Vec::new();
    skip_ws(b, i);
    if b.get(*i) == Some(&b']') {
        *i += 1;
        return Some(J::Arr(out));
    }
    loop {
        out.push(parse_value(b, i)?);
        skip_ws(b, i);
        match *b.get(*i)? {
            b',' => *i += 1,
            b']' => {
                *i += 1;
                return Some(J::Arr(out));
            }
            _ => return None,
        }
    }
}

fn parse_obj(b: &[u8], i: &mut usize) -> Option<J> {
    *i += 1; // '{'
    let mut out: Vec<(String, J)> = Vec::new();
    skip_ws(b, i);
    if b.get(*i) == Some(&b'}') {
        *i += 1;
        return Some(J::Obj(out));
    }
    loop {
        skip_ws(b, i);
        let k = parse_string(b, i)?;
        skip_ws(b, i);
        if *b.get(*i)? != b':' {
            return None;
        }
        *i += 1;
        let v = parse_value(b, i)?;
        out.push((k, v));
        skip_ws(b, i);
        match *b.get(*i)? {
            b',' => *i += 1,
            b'}' => {
                *i += 1;
                return Some(J::Obj(out));
            }
            _ => return None,
        }
    }
}

// ---------------------------------------------------------------- 小工具

fn py_bool(v: bool) -> &'static str {
    if v {
        "True"
    } else {
        "False"
    }
}

fn trunc_chars(s: &str, n: usize) -> String {
    s.chars().take(n).collect()
}

/// 近似 Python repr(str)：优先单引号，含单引号且不含双引号时用双引号。
/// 仅用于日志里的 %r 位置（错误文本永远是近似的，无法与 Python 逐字相同）。
fn py_repr(s: &str) -> String {
    let has_single = s.contains('\'');
    let has_double = s.contains('"');
    let quote = if has_single && !has_double { '"' } else { '\'' };
    let mut o = String::with_capacity(s.len() + 2);
    o.push(quote);
    for c in s.chars() {
        if c == '\\' {
            o.push_str("\\\\");
        } else if c == '\n' {
            o.push_str("\\n");
        } else if c == '\r' {
            o.push_str("\\r");
        } else if c == '\t' {
            o.push_str("\\t");
        } else if c == quote {
            o.push('\\');
            o.push(c);
        } else if (c as u32) < 0x20 || c as u32 == 0x7f {
            o.push_str(&format!("\\x{:02x}", c as u32));
        } else {
            o.push(c);
        }
    }
    o.push(quote);
    o
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::net::TcpListener;

    #[test]
    fn explicit_directory_never_mixes_models_or_uses_legacy_files() {
        let dir = std::env::temp_dir().join(format!("文枢 ASR {}", std::process::id()));
        fs::create_dir(&dir).unwrap();
        let model = dir.join("Qwen3-ASR-1.7B-Q8_0.gguf");
        let projector = dir.join("mmproj-Qwen3-ASR-1.7B-Q8_0.gguf");
        let legacy = dir.join("legacy");
        fs::create_dir(&legacy).unwrap();
        for name in [LOCAL_MODEL_NAME, LOCAL_MMPROJ_NAME] {
            fs::write(legacy.join(name), b"GGUF").unwrap();
        }
        let resolve = |d| local_pair(d, std::slice::from_ref(&legacy));
        assert_eq!(resolve("").unwrap().0, legacy.join(LOCAL_MODEL_NAME));
        let selected = dir.to_str().unwrap();
        assert!(resolve(selected).is_none());
        fs::write(&model, b"GGUF").unwrap();
        fs::write(dir.join(LOCAL_MMPROJ_NAME), b"GGUF").unwrap();
        assert!(resolve(selected).is_none());
        fs::write(&projector, b"GGUF").unwrap();
        assert_eq!(resolve(selected), Some((model, projector)));
        fs::write(dir.join(LOCAL_MODEL_NAME), b"GGUF").unwrap();
        assert!(
            resolve(selected).is_none(),
            "two complete pairs are ambiguous"
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn verify_server_model_before_sending_wav() {
        use std::io::{BufRead, BufReader, Write};
        let dir = std::env::temp_dir().join(format!("文枢 服务 {}", std::process::id()));
        fs::create_dir(&dir).unwrap();
        let mut cfg = load_cfg();
        cfg.backend = "local".into();
        cfg.llama_server.clear();
        cfg.local_model = dir.join(LOCAL_MODEL_NAME).to_string_lossy().into_owned();
        cfg.local_mmproj = dir.join(LOCAL_MMPROJ_NAME).to_string_lossy().into_owned();
        fs::write(&cfg.local_model, b"GGUF").unwrap();
        fs::write(&cfg.local_mmproj, b"GGUF").unwrap();
        let listener = TcpListener::bind((ASR_HOST_DEFAULT, 0)).unwrap();
        cfg.port = listener.local_addr().unwrap().port();
        let props = format!(r#"{{"model_path":{}}}"#, jstr(&cfg.local_model));
        let mock = std::thread::spawn(move || {
            for (path, response) in [
                ("GET /health", "{}"),
                ("GET /props", r#"{"model_path":"other.gguf"}"#),
                ("GET /health", "{}"),
                ("GET /props", &props),
                (
                    "POST /v1/audio/transcriptions",
                    r#"{"text":"language Chinese<asr_text>本地测试"}"#,
                ),
            ] {
                let (mut peer, _) = listener.accept().unwrap();
                peer.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
                let mut reader = BufReader::new(&peer);
                let mut lines = reader.by_ref().lines().map(Result::unwrap);
                assert!(lines.next().unwrap().starts_with(path));
                let headers = lines
                    .take_while(|s| !s.is_empty())
                    .collect::<Vec<_>>()
                    .join(
                        "
",
                    )
                    .to_ascii_lowercase();
                assert!(!headers.contains("authorization:"));
                if path.starts_with("POST") {
                    let size = headers
                        .lines()
                        .find_map(|s| s.strip_prefix("content-length: "))
                        .unwrap()
                        .parse()
                        .unwrap();
                    let mut bytes = vec![0; size];
                    reader.read_exact(&mut bytes).unwrap();
                    let form = String::from_utf8_lossy(&bytes);
                    assert!(form.contains("qwen3-asr") && form.contains("RIFF"));
                }
                write!(
                    peer,
                    "HTTP/1.1 200 OK
Content-Type: application/json
Content-Length: {}
Connection: close

{}",
                    response.len(),
                    response
                )
                .unwrap();
            }
        });
        let wav = wav_bytes(&[0; 10]);
        assert!(transcribe(&cfg, &wav).is_none());
        assert!(take_err().contains("占用"));
        assert_eq!(transcribe(&cfg, &wav).as_deref(), Some("本地测试"));
        mock.join().unwrap();
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn local_failures_never_send_to_cloud_or_invoke_stream_callback() {
        let cloud = TcpListener::bind((ASR_HOST_DEFAULT, 0)).unwrap();
        cloud.set_nonblocking(true).unwrap();
        let mut cfg = load_cfg();
        cfg.backend = "local".into();
        cfg.cloud_url = format!("http://{}/v1", cloud.local_addr().unwrap());
        cfg.cloud_model = "mimo-test".into();
        cfg.local_model.clear();
        cfg.local_mmproj.clear();
        assert!(transcribe(&cfg, b"speech").is_none());
        assert!(take_err().contains("GGUF"));
        cfg.backend = "typo".into();
        assert!(transcribe_stream(&cfg, b"speech", &mut |_| panic!()).is_none());
        assert!(take_err().contains("GGUF"));
        cfg.backend = "cloud".into();
        assert!(transcribe(&cfg, b"speech").is_none());
        assert!(!take_err().is_empty());
        assert!(cloud.accept().is_err());
    }
}

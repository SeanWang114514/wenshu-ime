// nova.rs —— Nova 调试页：GPT-2 改写标记 / 候选可能性开关 + 运行状况日志
//
// 三件事：
//   1) 开关「nova 标记」与「候选可能性百分比」——写 %APPDATA%\Wenshu\nova-debug.txt，
//      lua/nova_badge.lua 每个新输入重读一次，所以**不用重新部署**就生效。
//   2) 运行状况：读 nova_lm/status.log（nova_badge.lua 每键一行），
//      显示按键数 / 平均 LM 耗时 / 换块率 / nova 标记数 + 最近 30 条明细。
#![allow(dead_code)]
use crate::gdi::{make_font, rect, Draw};
use crate::pages::{data, ui, Ctx, Page};
use crate::theme::*;
use crate::Fonts;
use std::path::{Path, PathBuf};
use windows::Win32::Foundation::{HWND, RECT};
use windows::Win32::Graphics::Gdi::{InvalidateRect, HFONT};
use windows::Win32::UI::WindowsAndMessaging::GetClientRect;

const ID_BADGE: u32 = 500;
const ID_LOG: u32 = 501;
const ID_REFRESH: u32 = 502;
const ID_CLEAR: u32 = 503;
const ID_FOLDER: u32 = 504;
const ID_PROB: u32 = 505;

const T_TITLE_A: &str = "GPT-2 调试";
const T_BADGE: &str = "在 GPT-2 改写过的候选后显示「nova」标记";
const T_LOG: &str = "记录运行状况日志（nova_lm/status.log，每个按键一行）";
const T_PROB: &str = "在候选词后显示可能性百分比（nova_badge.lua 的 prob 开关）";
const T_NOTE: &str = "标记与百分比都只加在候选的注释位（词后面那一小段），上屏文字不变；改完立刻生效，无需重新部署。\n\
百分比是按 Rime 排序权重换算的相对可能性，不是校准过的 LM 概率。";
const T_TITLE_B: &str = "运行状况";
const T_TITLE_C: &str = "最近日志（nova_badge.lua 每键一行）";
const T_REFRESH: &str = "刷新";
const T_CLEAR: &str = "清空";
const T_FOLDER: &str = "打开目录";

const LOG_ROWS: usize = 40;

#[derive(Clone, Default)]
struct Stats {
    keys: usize,
    lm_n: usize,
    lm_sum: f64,
    swaps: usize,
    marked: usize,
    last_time: String,
    last_input: String,
    last_cand: String,
    last_lm: String,
    lines: usize,
}

pub struct NovaPage {
    pub hwnd: HWND,
    pub dpi: i32,
    pub rime: PathBuf,
    pub fonts: Option<Fonts>,
    mono: Option<HFONT>,
    vp: RECT,
    badge: bool,
    log: bool,
    prob: bool,
    st: Stats,
    rows: Vec<Vec<String>>,
    list: ui::ListView,
    model: String,
    hover: u32,
    down: u32,
}

impl NovaPage {
    pub fn new(rime: &Path) -> Self {
        let mut p = Self {
            hwnd: HWND::default(),
            dpi: 96,
            rime: rime.to_path_buf(),
            fonts: None,
            mono: None,
            vp: RECT::default(),
            badge: false,
            log: true,
            prob: true,
            st: Stats::default(),
            rows: Vec::new(),
            list: ui::ListView::new(
                &["时间", "输入", "首候选", "LM ms", "换块", "nova"],
                &[13, 16, 30, 10, 8, 9],
                true,
                22,
            ),
            model: String::new(),
            hover: 0,
            down: 0,
        };
        p.reload();
        p
    }

    fn sc(&self, v: i32) -> i32 {
        ui::sc(v, self.dpi)
    }
    fn inv(&self) {
        unsafe {
            let _ = InvalidateRect(Some(self.hwnd), None, false);
        }
    }
    fn paths(&self) -> data::Paths {
        data::Paths::new(&self.rime)
    }
    fn status_log(&self) -> PathBuf {
        self.rime.join("nova_lm").join("status.log")
    }

    fn reload(&mut self) {
        let p = self.paths();
        let n = data::NovaDebug::load(&p);
        self.badge = n.badge;
        self.log = n.log;
        self.prob = n.prob;
        let (st, rows) = parse_status(&self.status_log());
        self.st = st;
        self.rows = rows;
        self.list.rows = self.rows.clone();
        self.model = model_line(&self.rime);
    }

    fn save_cfg(&mut self, ctx: &mut Ctx, msg: &str) {
        let p = self.paths();
        data::NovaDebug { badge: self.badge, log: self.log, prob: self.prob }.save(&p);
        ctx.set_status(msg, true);
        self.inv();
    }

    /// 页面矩形（物理像素）：直接用主程序算好的视口，别用 GetClientRect —— 那是整窗客户区，
    /// 会把标签栏和状态条也包进来，而且在 144dpi 下和逻辑坐标混用会双重缩放。
    /// 页面矩形（物理像素）：直接用主程序算好的视口。
    /// 注意：几何一律用**逻辑像素**（96dpi 基准）算，最后由 rr()/s() 乘 dpi 缩放；
    /// 千万别把 GetClientRect 的物理宽度再乘一次缩放（会双重缩放，右侧元素跑出窗口）。
    fn page(&self) -> RECT {
        rect(self.vp.left, self.vp.top, self.vp.right.max(1), self.vp.bottom)
    }
    /// 换算：物理 → 逻辑
    fn lg(&self, px: i32) -> i32 {
        (px * 96 / self.dpi.max(1)).max(0)
    }
    /// 可用宽度（逻辑像素，已去掉左右各 16 的边距）
    fn cw(&self) -> i32 {
        (self.lg(self.vp.right - self.vp.left) - 32).max(240)
    }
    /// 卡片内容坐标 → 客户区绝对坐标（原点 = 卡片 A 左上 = 客户区 (16, vp.top+16)，单位逻辑像素）
    fn rr(&self, x: i32, y: i32, w: i32, h: i32) -> RECT {
        let dpi = self.dpi;
        let top = self.vp.top + ui::sc(16, dpi);
        let l = ui::sc(16 + x, dpi);
        rect(l, top + ui::sc(y, dpi), l + ui::sc(w, dpi), top + ui::sc(y + h, dpi))
    }

    /// 卡片 C 的高度（逻辑像素）
    fn card_c_h(&self) -> i32 {
        let page_h = self.lg(self.vp.bottom - self.vp.top);
        (page_h - 340 - 16).max(150)
    }

    fn geo(&self) -> [RECT; 3] {
        let cw = self.cw();
        [
            self.rr(0, 0, cw, 196),
            self.rr(0, 208, cw, 128),
            self.rr(0, 348, cw, self.card_c_h()),
        ]
    }

    fn btn(r: RECT, label: &str, kind: u8, id: u32) -> ui::Btn {
        ui::Btn::new(label, kind, r.left, r.top, r.right - r.left, r.bottom - r.top, id)
    }

    /// 4 个指标格（逻辑像素坐标）
    fn tiles(&self) -> [RECT; 4] {
        let cw = self.cw();
        let gap = 10;
        let w = (cw - 32 - gap * 3) / 4;
        let mut out = [RECT::default(); 4];
        for i in 0..4 {
            let x = 16 + (w + gap) * i as i32;
            out[i] = self.rr(x, 250, w, 50); // 卡片 B（y=208）+ 42
        }
        out
    }

    /// 卡片 C 右上三个按钮（逻辑像素坐标）
    fn btns(&self) -> [RECT; 3] {
        let cw = self.cw();
        let h = 26;
        let w = 74;
        let y = 360; // 卡片 C（y=348）+ 12
        [
            self.rr(cw - 16 - w, y, w, h),            // 刷新
            self.rr(cw - 16 - w * 2 - 8, y, w, h),    // 清空
            self.rr(cw - 16 - w * 3 - 16, y, 88, h),  // 打开目录
        ]
    }

    fn list_area(&self) -> RECT {
        let cw = self.cw();
        let h = (self.card_c_h() - 58).max(80);
        self.rr(16, 394, cw - 32, h) // 卡片 C（y=348）+ 46
    }
}

impl Page for NovaPage {
    fn build(&mut self, hwnd: HWND, dpi: i32, rime: &Path, fonts: &Fonts) {
        self.hwnd = hwnd;
        self.dpi = dpi;
        self.rime = rime.to_path_buf();
        self.fonts = Some(*fonts);
        self.mono = Some(make_font(self.sc(11), false, "Consolas"));
        self.reload();
    }
    fn set_viewport(&mut self, vp: RECT) {
        self.vp = vp;
    }
    fn layout(&mut self, vp: RECT) {
        self.vp = vp;
    }
    fn on_show(&mut self, _ctx: &mut Ctx) {
        self.reload();
    }
    fn on_timer(&mut self, _ctx: &mut Ctx) -> bool {
        let before = (self.st.lines, self.st.last_time.clone(), self.st.keys);
        self.reload();
        (self.st.lines, self.st.last_time.clone(), self.st.keys) != before
    }

    fn paint(&mut self, d: &Draw, _vp: RECT) {
        let fonts = self.fonts.unwrap_or_else(|| Fonts::new(self.dpi));
        let mono = self.mono.unwrap_or(fonts.hint);
        let dpi = self.dpi;
        let s = |v: i32| ui::sc(v, dpi);
        let pg = self.page();
        let g = self.geo();
        let cw = self.cw();
        let tiles = self.tiles();
        let btns = self.btns();

        d.push_clip(pg);
        d.fill(pg, BG);

        // ---- 卡片 A：开关 ----
        ui::card_titled(d, g[0], T_TITLE_A, TEXT, &fonts, self.dpi);
        // 勾选 1：nova 标记
        let r1 = rect(g[0].left + s(16), g[0].top + s(44), g[0].right - s(16), g[0].top + s(66));
        let cb1 = rect(r1.left, r1.top + s(3), r1.left + s(16), r1.top + s(19));
        ui::paint_check(d, cb1, self.badge, self.hover == ID_BADGE, &fonts);
        d.text_left(
            rect(cb1.right + s(8), r1.top, r1.right, r1.bottom),
            T_BADGE,
            fonts.ui,
            if self.badge { TEXT } else { SUB },
        );
        // 勾选 2：日志
        let r2 = rect(g[0].left + s(16), g[0].top + s(74), g[0].right - s(16), g[0].top + s(96));
        let cb2 = rect(r2.left, r2.top + s(3), r2.left + s(16), r2.top + s(19));
        ui::paint_check(d, cb2, self.log, self.hover == ID_LOG, &fonts);
        d.text_left(
            rect(cb2.right + s(8), r2.top, r2.right, r2.bottom),
            T_LOG,
            fonts.ui,
            if self.log { TEXT } else { SUB },
        );
        // 勾选 3：可能性百分比
        let r3 = rect(g[0].left + s(16), g[0].top + s(104), g[0].right - s(16), g[0].top + s(126));
        let cb3 = rect(r3.left, r3.top + s(3), r3.left + s(16), r3.top + s(19));
        ui::paint_check(d, cb3, self.prob, self.hover == ID_PROB, &fonts);
        d.text_left(
            rect(cb3.right + s(8), r3.top, r3.right, r3.bottom),
            T_PROB,
            fonts.ui,
            if self.prob { TEXT } else { SUB },
        );
        // 说明
        let note = rect(g[0].left + s(16), g[0].top + s(134), g[0].right - s(16), g[0].top + s(188));
        d.text_wrap(note, T_NOTE, fonts.hint, SUB);

        // ---- 卡片 B：运行状况 ----
        ui::card_titled(d, g[1], T_TITLE_B, TEXT, &fonts, self.dpi);
        let avg = if self.st.lm_n > 0 { self.st.lm_sum / self.st.lm_n as f64 } else { 0.0 };
        let rate = if self.st.keys > 0 {
            self.st.swaps as f64 * 100.0 / self.st.keys as f64
        } else {
            0.0
        };
        let vals = [
            format!("{}", self.st.keys),
            format!("{:.1} ms", avg),
            format!("{:.0}%", rate),
            format!("{}", self.st.marked),
        ];
        let labels = ["本次会话按键", "平均 GPT-2 耗时", "换块率（GPT-2 改动）", "带 nova 标记"];
        for i in 0..4 {
            let t = tiles[i];
            d.round_rect(t, s(8), BTN_HOVER, Some(STROKE));
            d.text_left(
                rect(t.left + s(10), t.top + s(5), t.right - s(6), t.top + s(23)),
                labels[i],
                fonts.hint,
                TERT,
            );
            d.text_left(
                rect(t.left + s(10), t.top + s(23), t.right - s(6), t.top + s(46)),
                &vals[i],
                fonts.card,
                if i == 3 && self.st.marked > 0 { ACCENT } else { TEXT },
            );
        }
        // 模型行
        let ml = rect(g[1].left + s(16), g[1].bottom - s(28), g[1].right - s(16), g[1].bottom - s(6));
        d.text_left(ml, &self.model, fonts.hint, SUB);

        // ---- 卡片 C：日志 ----
        ui::card_titled(d, g[2], T_TITLE_C, TEXT, &fonts, self.dpi);
        let b = Self::btn(btns[0], T_REFRESH, ui::BTN_PLAIN, ID_REFRESH);
        ui::paint_btn(d, &b, &fonts, self.dpi, self.hover == ID_REFRESH, self.down == ID_REFRESH);
        let b = Self::btn(btns[1], T_CLEAR, ui::BTN_PLAIN, ID_CLEAR);
        ui::paint_btn(d, &b, &fonts, self.dpi, self.hover == ID_CLEAR, self.down == ID_CLEAR);
        let b = Self::btn(btns[2], T_FOLDER, ui::BTN_PLAIN, ID_FOLDER);
        ui::paint_btn(d, &b, &fonts, self.dpi, self.hover == ID_FOLDER, self.down == ID_FOLDER);

        let area = self.list_area();
        self.list.area = area;
        if self.rows.is_empty() {
            d.round_rect(area, s(8), (255, 255, 255), Some(STROKE));
            d.text_center(
                rect(area.left, area.top, area.right, area.top + s(80)),
                if self.log {
                    "还没有数据：打开「记录运行状况日志」，然后在任意程序里打几个字。"
                } else {
                    "日志已关闭：勾上「记录运行状况日志」后打字就会出现在这里。"
                },
                fonts.ui,
                TERT,
            );
        } else {
            self.list.paint(d, &fonts, self.dpi);
        }
        // 底部一行原始日志（等宽，看得见真实字段）
        let _ = (mono, cw);
        d.pop_clip();
    }

    fn on_mouse_move(&mut self, x: i32, y: i32, _ctx: &mut Ctx) {
        let g = self.geo();
        let mut hov = 0u32;
        let r1 = rect(g[0].left + self.sc(16), g[0].top + self.sc(44), g[0].right - self.sc(16), g[0].top + self.sc(66));
        let r2 = rect(g[0].left + self.sc(16), g[0].top + self.sc(74), g[0].right - self.sc(16), g[0].top + self.sc(96));
        let r3 = rect(g[0].left + self.sc(16), g[0].top + self.sc(104), g[0].right - self.sc(16), g[0].top + self.sc(126));
        let btns = self.btns();
        if ui::hit(r1, x, y) {
            hov = ID_BADGE;
        } else if ui::hit(r2, x, y) {
            hov = ID_LOG;
        } else if ui::hit(r3, x, y) {
            hov = ID_PROB;
        } else if ui::hit(btns[0], x, y) {
            hov = ID_REFRESH;
        } else if ui::hit(btns[1], x, y) {
            hov = ID_CLEAR;
        } else if ui::hit(btns[2], x, y) {
            hov = ID_FOLDER;
        }
        if hov != self.hover {
            self.hover = hov;
            self.inv();
        }
    }

    fn on_lbutton_down(&mut self, x: i32, y: i32, ctx: &mut Ctx) -> bool {
        let g = self.geo();
        let r1 = rect(g[0].left + self.sc(16), g[0].top + self.sc(44), g[0].right - self.sc(16), g[0].top + self.sc(66));
        let r2 = rect(g[0].left + self.sc(16), g[0].top + self.sc(74), g[0].right - self.sc(16), g[0].top + self.sc(96));
        let r3 = rect(g[0].left + self.sc(16), g[0].top + self.sc(104), g[0].right - self.sc(16), g[0].top + self.sc(126));
        let btns = self.btns();
        if ui::hit(r1, x, y) {
            self.badge = !self.badge;
            self.down = ID_BADGE;
            let msg = if self.badge {
                "已打开 nova 标记：被 GPT-2 改写的候选后面会显示 nova"
            } else {
                "已关闭 nova 标记"
            };
            self.save_cfg(ctx, msg);
            return true;
        }
        if ui::hit(r2, x, y) {
            self.log = !self.log;
            self.down = ID_LOG;
            let msg = if self.log {
                "已打开运行状况日志"
            } else {
                "已关闭运行状况日志"
            };
            self.save_cfg(ctx, msg);
            return true;
        }
        if ui::hit(r3, x, y) {
            self.prob = !self.prob;
            self.down = ID_PROB;
            let msg = if self.prob {
                "已打开候选可能性百分比"
            } else {
                "已关闭候选可能性百分比"
            };
            self.save_cfg(ctx, msg);
            return true;
        }
        if ui::hit(btns[0], x, y) {
            self.down = ID_REFRESH;
            self.reload();
            ctx.set_status(format!("已刷新：{} 条记录", self.st.lines), true);
            self.inv();
            return true;
        }
        if ui::hit(btns[1], x, y) {
            self.down = ID_CLEAR;
            let _ = std::fs::create_dir_all(self.rime.join("nova_lm"));
            let _ = std::fs::write(
                self.status_log(),
                "# time\tinput\tcand1\tlm_ms\tswaps\tmarks\tbadge\n",
            );
            self.reload();
            ctx.set_status("运行状况日志已清空", true);
            self.inv();
            return true;
        }
        if ui::hit(btns[2], x, y) {
            self.down = ID_FOLDER;
            let dir = self.rime.join("nova_lm");
            let _ = std::fs::create_dir_all(&dir);
            let _ = std::process::Command::new("explorer.exe").arg(&dir).spawn();
            ctx.set_status(format!("已打开 {}", dir.display()), true);
            self.inv();
            return true;
        }
        // 点列表区域：不要关窗
        if ui::hit(self.list_area(), x, y) {
            return true;
        }
        false
    }

    fn on_lbutton_up(&mut self, _x: i32, _y: i32, _ctx: &mut Ctx) {
        if self.down != 0 {
            self.down = 0;
            self.inv();
        }
    }

    fn scrollable(&self) -> bool {
        false
    }
}

// =========================================================================
// 读 status.log
// =========================================================================

/// 只读文件尾（status.log 会被 lua 自动重置到 512KB，这里再兜一层）
fn read_tail(path: &Path, cap: usize) -> String {
    use std::io::{Read, Seek, SeekFrom};
    let mut f = match std::fs::File::open(path) {
        Ok(f) => f,
        Err(_) => return String::new(),
    };
    let len = f.metadata().map(|m| m.len()).unwrap_or(0);
    let from = len.saturating_sub(cap as u64);
    if f.seek(SeekFrom::Start(from)).is_err() {
        return String::new();
    }
    let mut buf = Vec::new();
    let _ = f.read_to_end(&mut buf);
    let txt = String::from_utf8_lossy(&buf).into_owned();
    // 从中间截断时丢掉半个首行
    match txt.find('\n') {
        Some(i) if from > 0 => txt[i + 1..].to_string(),
        _ => txt,
    }
}

fn parse_status(path: &Path) -> (Stats, Vec<Vec<String>>) {
    let mut st = Stats::default();
    let txt = read_tail(path, 256 * 1024);
    let mut rows: Vec<Vec<String>> = Vec::new();
    for line in txt.split('\n') {
        let line = line.trim_end_matches('\r');
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let f: Vec<&str> = line.split('\t').collect();
        if f.len() < 7 {
            continue;
        }
        st.lines += 1;
        let input = f[1];
        if input.is_empty() || input.len() == 1 && !input.chars().next().unwrap().is_alphanumeric() {
            continue; // 翻页键 / 符号键不算一次输入
        }
        st.keys += 1;
        let lm: f64 = f[3].parse().unwrap_or(0.0);
        if lm > 0.0 {
            st.lm_n += 1;
            st.lm_sum += lm;
        }
        let sw: i32 = f[4].parse().unwrap_or(0);
        if sw > 0 {
            st.swaps += 1;
        }
        let marked = f[6].trim() == "1";
        if marked {
            st.marked += 1;
        }
        st.last_time = f[0].to_string();
        st.last_input = input.to_string();
        st.last_cand = f[2].to_string();
        st.last_lm = f[3].to_string();
        rows.push(vec![
            f[0].to_string(),
            input.to_string(),
            f[2].to_string(),
            if f[3].is_empty() { "-".into() } else { format!("{:.0}", lm) },
            if sw > 0 { format!("{}", sw) } else { "-".into() },
            if marked { "nova".into() } else { String::new() },
        ]);
    }
    // 新的在上面
    rows.reverse();
    rows.truncate(LOG_ROWS);
    (st, rows)
}

fn model_line(rime: &Path) -> String {
    let g = rime.join("nova_lm").join("gpt2.gguf");
    let c = rime.join("nova_lm").join("charmap.tsv");
    let size = std::fs::metadata(&g).map(|m| m.len()).unwrap_or(0);
    let has_c = c.exists();
    if size == 0 {
        return format!("模型：{} 不存在 —— GPT-2 不会参与排序（检查 nova_lm/model 配置）", g.display());
    }
    format!(
        "模型 gpt2.gguf {:.1} MB · charmap {} · 引擎 nova_lm_filter（{}）",
        size as f64 / 1048576.0,
        if has_c { "已就位" } else { "缺失" },
        if size > 0 { "已加载" } else { "未加载" }
    )
}

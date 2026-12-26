// clipboard 页 —— 剪贴板历史缓存（对应 C# PagesClipFav.cs 的剪贴板页 28-239 行与 LayoutClip 385-408 行）
// 结构：顶部说明行 + 一张无标题白卡（内左上自绘表头 + 2 列多选列表），卡片右侧竖排 5 个按钮，按钮下方多行提示。
use crate::gdi::{rect, Draw};
use crate::pages::{data, dlg, ui, Ctx, Page};
use crate::theme::*;
use crate::Fonts;
use std::path::{Path, PathBuf};
use windows::Win32::Foundation::{HWND, RECT};
use windows::Win32::System::Threading::Sleep;
use windows::Win32::UI::Input::KeyboardAndMouse::{GetKeyState, VK_CONTROL};
use windows::Win32::Graphics::Gdi::InvalidateRect;

const ID_COPY: u32 = 1;
const ID_DEL: u32 = 2;
const ID_CLEAR: u32 = 3;
const ID_RELOAD: u32 = 4;
const ID_TOP: u32 = 5;

/// 按钮下方四段说明（C# clipHint.Text，段间空行）
const HINT: &str = "输入法里按 v → 2 可以快速取用。\n\n双击某一条可以直接编辑。\n\n超过 50 条时自动丢弃最旧的。\n\n多行内容会被压平成一行。";

// Cargo 里没打开 Win32_System_DataExchange，这里用 raw-dylib 直接声明剪贴板与全局内存 API
const CF_UNICODETEXT: u32 = 13;
const GMEM_MOVEABLE: u32 = 0x0002;

#[link(name = "user32", kind = "raw-dylib")]
extern "system" {
    fn OpenClipboard(hwnd: isize) -> i32;
    fn EmptyClipboard() -> i32;
    fn SetClipboardData(fmt: u32, mem: isize) -> isize;
    fn CloseClipboard() -> i32;
}

#[link(name = "kernel32", kind = "raw-dylib")]
extern "system" {
    fn GlobalAlloc(flags: u32, bytes: usize) -> isize;
    fn GlobalLock(mem: isize) -> *mut u16;
    fn GlobalUnlock(mem: isize) -> i32;
    fn GlobalFree(mem: isize) -> isize;
}

/// 写 CF_UNICODETEXT 到剪贴板（对应 C# Clipboard.SetText；占用时重试几次再放弃）
fn set_clip_text(owner: HWND, s: &str) -> bool {
    let mut opened = false;
    for _ in 0..5 {
        unsafe {
            if OpenClipboard(owner.0 as isize) != 0 {
                opened = true;
                break;
            }
            Sleep(20);
        }
    }
    if !opened {
        return false;
    }
    let mut ok = false;
    unsafe {
        if EmptyClipboard() != 0 {
            let wide: Vec<u16> = s.encode_utf16().chain(std::iter::once(0)).collect();
            let mem = GlobalAlloc(GMEM_MOVEABLE, wide.len() * 2);
            if mem != 0 {
                let p = GlobalLock(mem);
                if !p.is_null() {
                    std::ptr::copy_nonoverlapping(wide.as_ptr(), p, wide.len());
                    GlobalUnlock(mem);
                    if SetClipboardData(CF_UNICODETEXT, mem) != 0 {
                        ok = true; // 成功时内存块归系统所有，不能再 GlobalFree
                    }
                }
                if !ok {
                    GlobalFree(mem);
                }
            }
        }
        CloseClipboard();
    }
    ok
}

fn ctrl_down() -> bool {
    unsafe { GetKeyState(VK_CONTROL.0 as i32) < 0 }
}

/// 旧选中项按文本映射到刷新后的列表；已消失的项丢弃，不保留旧下标。
fn remap_selection_by_text(old: &[String], selected: &[usize], new: &[String]) -> Vec<usize> {
    let mut out = Vec::new();
    for &i in selected {
        let Some(text) = old.get(i) else { continue };
        if let Some(j) = (0..new.len()).find(|&j| new[j] == *text && !out.contains(&j)) {
            out.push(j);
        }
    }
    out
}

/// 按文本逐个删除，保留重复项的数量语义；返回实际删除条数。
fn remove_texts(items: &mut Vec<String>, texts: &[String]) -> usize {
    let before = items.len();
    for text in texts {
        if let Some(i) = items.iter().position(|t| t == text) {
            items.remove(i);
        }
    }
    before - items.len()
}

pub struct ClipboardPage {
    pub hwnd: HWND,
    pub dpi: i32,
    pub rime: PathBuf,
    pub fonts: Option<Fonts>,
    vp: RECT,
    info_r: RECT,
    card: RECT,
    hint_r: RECT,
    btns: Vec<ui::Btn>,
    list: ui::ListView,
    clip: Vec<String>,
    info: String,
    /// clipboard-cache.txt 当前的 (字节数, mtime_ns)，用来做自动刷新判断
    sig: (u64, u64),
    hover: u32,
    pressed: u32,
    /// 模态对话框打开期间跳过定时刷新（嵌套消息循环仍会派发 WM_TIMER）
    modal: bool,
}

impl ClipboardPage {
    pub fn new(rime: &Path) -> Self {
        Self {
            hwnd: HWND::default(),
            dpi: 96,
            rime: rime.to_path_buf(),
            fonts: None,
            vp: RECT::default(),
            info_r: RECT::default(),
            card: RECT::default(),
            hint_r: RECT::default(),
            btns: Vec::new(),
            list: ui::ListView::new(&["序", "剪贴板内容（最新在最上面）"], &[52, 720], false, 21),
            clip: Vec::new(),
            info: String::new(),
            sig: (0, 0),
            hover: 0,
            pressed: 0,
            modal: false,
        }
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

    /// 剪贴板缓存的变更指纹（文件长度 + 修改时间）
    fn sig_now(&self) -> (u64, u64) {
        let p = self.paths();
        match std::fs::metadata(&p.clip) {
            Ok(m) => {
                let ns = m
                    .modified()
                    .ok()
                    .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                    .map(|d| d.as_nanos() as u64)
                    .unwrap_or(0);
                (m.len(), ns)
            }
            Err(_) => (0, 0),
        }
    }

    /// 重新读文件并重建列表（C# RefreshClipboard）
    fn refresh(&mut self) {
        self.sig = self.sig_now();
        let p = self.paths();
        self.clip = data::load_clipboard(&p);
        let set = data::Settings::load(&p);
        self.info = format!(
            "当前缓存 {} 条（上限 {} 条）。输入法剪贴板列表默认显示 {} 条，按 m 键每次 +{} 条，最多 {} 条。",
            self.clip.len(),
            data::MAX_CLIP,
            set.page_size,
            data::STEP,
            data::MAX_PAGE
        );
        self.rebuild_rows();
    }

    /// 自动刷新用：重读文件，但尽量保留用户的选中行与滚动位置
    fn refresh_keep(&mut self) -> usize {
        let before = self.clip.len();
        let old = self.clip.clone();
        let sel = self.list.sel.clone();
        let scroll = self.list.scroll;
        self.refresh();
        self.list.sel = remap_selection_by_text(&old, &sel, &self.clip);
        self.list.scroll = scroll.min(self.list.max_scroll(self.dpi).max(0));
        self.clip.len().saturating_sub(before)
    }

    fn rebuild_rows(&mut self) {
        self.list.rows = self
            .clip
            .iter()
            .enumerate()
            .map(|(i, t)| {
                // C# 只截显示文本（超过 160 字加 " …"），存档保持完整
                let show = if t.chars().count() > 160 {
                    let mut s: String = t.chars().take(160).collect();
                    s.push_str(" …");
                    s
                } else {
                    t.clone()
                };
                vec![(i + 1).to_string(), show]
            })
            .collect();
        self.list.sel.clear();
        let ms = self.list.max_scroll(self.dpi).max(0);
        self.list.scroll = self.list.scroll.min(ms);
    }

    fn save(&mut self) -> std::io::Result<()> {
        let p = self.paths();
        data::save_clipboard(&p, &self.clip)
    }

    /// 保存后总是重新读盘：成功读新内容，失败读回旧内容，避免界面显示未落盘状态。
    fn save_and_refresh(&mut self) -> std::io::Result<()> {
        let r = self.save();
        self.refresh();
        r
    }

    fn show_modal(
        &mut self,
        title: &str,
        message: &str,
        fields: &[dlg::FieldSpec],
        ok_text: &str,
        with_cancel: bool,
    ) -> Option<Vec<String>> {
        self.modal = true;
        let r = dlg::show(self.hwnd, self.dpi, title, message, fields, ok_text, with_cancel);
        self.modal = false;
        r
    }

    /// 计算所有控件坐标（全部是客户区绝对坐标）
    fn relayout(&mut self) {
        let dpi = self.dpi;
        let vp = self.vp;
        let sc = |v: i32| ui::sc(v, dpi);
        let w = vp.right - vp.left;
        let h = vp.bottom - vp.top;
        // 顶部说明行：C# InfoH = 48
        let info_h = sc(48);
        self.info_r = rect(vp.left, vp.top, vp.right, vp.top + info_h);
        // 卡片：左右各留 12，顶部说明行 40（C# ApplePage 顶部内边距），底部留 12
        let cw = w - sc(24);
        let chh = (h - sc(40) - sc(12)).max(sc(200));
        self.card = rect(vp.left + sc(12), vp.top + sc(40), vp.left + sc(12) + cw, vp.top + sc(40) + chh);
        // 右侧按钮列：x = cw - 164，150x32，y 依次 14/54/94/134/186（C# LayoutClip）
        let btn_x = self.card.left + cw - sc(164);
        let ys = [14, 54, 94, 134, 186];
        let defs: [(&str, u8, u32); 5] = [
            ("复制到剪贴板", ui::BTN_PLAIN, ID_COPY),
            ("删除选中", ui::BTN_DANGER_OUTLINE, ID_DEL),
            ("清空全部", ui::BTN_DANGER, ID_CLEAR),
            ("刷新列表", ui::BTN_PLAIN, ID_RELOAD),
            ("把选中项置顶", ui::BTN_PLAIN, ID_TOP),
        ];
        self.btns.clear();
        for (i, (lab, kind, id)) in defs.iter().enumerate() {
            self.btns.push(ui::Btn::new(lab, *kind, btn_x, self.card.top + sc(ys[i]), sc(150), sc(32), *id));
        }
        // 列表：卡片内 (14,14) 起，宽 = btnX-26，高到底部留 14（表头 22 画在区域顶部）
        let list_w = (btn_x - self.card.left - sc(26)).max(sc(200));
        self.list.area = rect(
            self.card.left + sc(14),
            self.card.top + sc(14),
            self.card.left + sc(14) + list_w,
            self.card.bottom - sc(14),
        );
        // 列宽按 96dpi 逻辑值给权重：第 1 列 52，第 2 列吃余宽（C# FitClipColumns）
        let list_w_log = (list_w * 96 / dpi.max(1)).max(1);
        self.list.cols = vec![52, (list_w_log - 52).max(160)];
        // 卡片右侧多行提示：y=232，高 max(60, chh-246)
        let hint_h = (chh - sc(246)).max(sc(60));
        self.hint_r = rect(btn_x, self.card.top + sc(232), btn_x + sc(150), self.card.top + sc(232) + hint_h);
    }

    fn act_copy(&mut self, ctx: &mut Ctx) {
        if let Some(i) = self.list.first_sel() {
            let s = self.clip[i].clone();
            if set_clip_text(self.hwnd, &s) {
                ctx.set_status(format!("已复制第 {} 条到剪贴板", i + 1), true);
            } else {
                ctx.set_status("剪贴板被占用，复制失败，请重试", false);
            }
        }
    }

    fn act_del(&mut self, ctx: &mut Ctx) {
        let mut idx = self.list.sel.clone();
        idx.sort_unstable();
        idx.dedup();
        let targets: Vec<String> = idx
            .iter()
            .filter_map(|&i| self.clip.get(i).cloned())
            .collect();
        if targets.is_empty() {
            ctx.set_status("请先选中要删除的条目", false);
            return;
        }
        let n = targets.len();
        let msg = format!("确定删除选中的 {} 条剪贴板记录？此操作不可恢复。", n);
        if self.show_modal("删除剪贴板记录", &msg, &[], "确定", true).is_none() {
            return;
        }
        // 对话框期间磁盘可能已变化；按确认前的原文重新定位，不能沿用旧下标。
        self.refresh();
        let removed = remove_texts(&mut self.clip, &targets);
        if removed == 0 {
            ctx.set_status("选中的剪贴板记录已不存在，未删除", false);
            return;
        }
        match self.save_and_refresh() {
            Ok(()) => ctx.set_status(format!("已删除 {} 条剪贴板记录", removed), true),
            Err(e) => ctx.set_status(format!("保存剪贴板缓存失败：{e}"), false),
        }
    }

    fn act_clear(&mut self, ctx: &mut Ctx) {
        if self.clip.is_empty() {
            ctx.set_status("剪贴板缓存已经是空的", false);
            return;
        }
        // 只清掉确认前看到的这些文本；对话框期间新复制进来的条目保留。
        let snapshot = self.clip.clone();
        let msg = format!("确定清空全部 {} 条剪贴板历史？此操作不可恢复。", snapshot.len());
        if self.show_modal("清空剪贴板缓存", &msg, &[], "确定", true).is_none() {
            return;
        }
        self.refresh();
        let removed = remove_texts(&mut self.clip, &snapshot);
        if removed == 0 {
            ctx.set_status("确认前的剪贴板记录已不存在，未写入更改", false);
            return;
        }
        match self.save_and_refresh() {
            Ok(()) => {
                let left = self.clip.len();
                if left == 0 {
                    ctx.set_status("剪贴板缓存已清空", true);
                } else {
                    ctx.set_status(format!("已清空确认前的 {} 条，保留新增 {} 条", removed, left), true);
                }
            }
            Err(e) => ctx.set_status(format!("保存剪贴板缓存失败：{e}"), false),
        }
    }

    fn act_reload(&mut self, ctx: &mut Ctx) {
        self.refresh();
        ctx.set_status(format!("已刷新，当前 {} 条", self.clip.len()), true);
    }

    fn act_top(&mut self, ctx: &mut Ctx) {
        let i = match self.list.first_sel() {
            Some(i) => i,
            None => return,
        };
        if i == 0 || i >= self.clip.len() {
            return;
        }
        let text = self.clip[i].clone();
        // 置顶同样先重读磁盘、按原文定位，避免覆盖定时器尚未刷新的新复制项。
        self.refresh();
        let Some(pos) = self.clip.iter().position(|t| t == &text) else {
            ctx.set_status("选中的剪贴板记录已不存在，未置顶", false);
            return;
        };
        if pos == 0 {
            return;
        }
        let item = self.clip.remove(pos);
        self.clip.insert(0, item);
        match self.save_and_refresh() {
            Ok(()) => ctx.set_status("已置顶", true),
            Err(e) => ctx.set_status(format!("保存剪贴板缓存失败：{e}"), false),
        }
    }

    /// C# EditClipboard：单字段多行编辑，保存时把换行压平成空格
    fn edit(&mut self, i: usize, ctx: &mut Ctx) {
        let original = match self.clip.get(i) {
            Some(t) => t.clone(),
            None => return,
        };
        let title = format!("编辑第 {} 条", i + 1);
        let fields = [dlg::FieldSpec::new("", &original).multiline()];
        let r = self.show_modal(
            &title,
            "内容（保存后立即生效，输入法里按 v → 2 就能取用）",
            &fields,
            "保存",
            true,
        );
        let vals = match r {
            Some(v) => v,
            None => return,
        };
        let raw = vals.first().cloned().unwrap_or_default();
        let v = raw.replace("\r\n", " ").replace('\n', " ").replace('\r', " ").trim().to_string();
        if v.is_empty() {
            // C# Info("内容不能为空。","提示")
            self.show_modal("提示", "内容不能为空。", &[], "知道了", false);
            return;
        }
        // 确认期间可能已有新复制项插到前面；重读磁盘后按原文定位。
        self.refresh();
        let Some(pos) = self.clip.iter().position(|t| t == &original) else {
            ctx.set_status("原剪贴板记录已不存在，未修改", false);
            return;
        };
        self.clip[pos] = v;
        match self.save_and_refresh() {
            Ok(()) => ctx.set_status(format!("已修改第 {} 条", pos + 1), true),
            Err(e) => ctx.set_status(format!("保存剪贴板缓存失败：{e}"), false),
        }
    }
}

impl Page for ClipboardPage {
    fn build(&mut self, hwnd: HWND, dpi: i32, rime: &Path, fonts: &Fonts) {
        self.hwnd = hwnd;
        self.dpi = dpi;
        self.rime = rime.to_path_buf();
        self.fonts = Some(*fonts);
        self.refresh();
    }

    fn set_viewport(&mut self, vp: RECT) {
        self.vp = vp;
        self.relayout();
    }

    fn layout(&mut self, vp: RECT) {
        self.vp = vp;
        self.relayout();
    }

    fn paint(&mut self, d: &Draw, _vp: RECT) {
        let fonts = match self.fonts {
            Some(f) => f,
            None => return,
        };
        // 注意：框架 paint() 传进来的是整个客户区（main.rs L470-472 传 a.viewport），
        // 真正的页面区域只经由 set_viewport()/layout() 下发，所以这里一律用 self.vp。
        if self.card.right <= self.card.left {
            self.relayout();
        }
        let pad = self.sc(16);
        // 顶部说明行（C# Padding 16,13，9pt，Sub）
        d.text_left(
            rect(self.info_r.left + pad, self.info_r.top, self.info_r.right - pad, self.info_r.top + self.sc(44)),
            &self.info,
            fonts.ui,
            SUB,
        );
        ui::card(d, self.card, self.dpi);
        // 列表（表头 + 隔行底色 + 选中高亮）
        self.list.paint(d, &fonts, self.dpi);
        // C# 空列表就是一片白，去掉工具箱的「（空）」占位
        if self.list.rows.is_empty() {
            let a = self.list.area;
            d.fill(rect(a.left, a.top + self.list.header_h(self.dpi), a.right, a.bottom), (255, 255, 255));
        }
        for b in self.btns.iter() {
            let hov = b.id == self.hover;
            let dn = hov && b.id == self.pressed;
            ui::paint_btn(d, b, &fonts, self.dpi, hov, dn);
        }
        d.push_clip(self.hint_r);
        ui::text_para(d, self.hint_r, HINT, fonts.hint, SUB);
        d.pop_clip();
    }

    fn on_show(&mut self, _ctx: &mut Ctx) {
        self.refresh();
        self.list.scroll = 0;
        self.inv();
    }

    /// 本页在前台时每 1.5s 检查一次 clipboard-cache.txt：
    /// 输入法（VMenu.exe sync）复制到新内容会立刻写盘，这里跟上，不用手动点刷新。
    fn on_timer(&mut self, ctx: &mut Ctx) -> bool {
        if self.modal {
            return false;
        }
        let now = self.sig_now();
        if now == self.sig {
            return false;
        }
        let added = self.refresh_keep();
        if added > 0 {
            ctx.set_status(format!("剪贴板历史已更新：新增 {} 条，共 {} 条", added, self.clip.len()), true);
        }
        self.inv();
        true
    }

    fn on_mouse_move(&mut self, x: i32, y: i32, _ctx: &mut Ctx) {
        let h = self.btns.iter().find(|b| b.hit(x, y)).map(|b| b.id).unwrap_or(0);
        if h != self.hover {
            self.hover = h;
            self.inv();
        }
    }

    fn on_lbutton_down(&mut self, x: i32, y: i32, _ctx: &mut Ctx) -> bool {
        let hit_id = self.btns.iter().find(|b| b.hit(x, y)).map(|b| b.id);
        if let Some(id) = hit_id {
            self.pressed = id;
            self.inv();
            return true;
        }
        if ui::hit(self.list.area, x, y) {
            match self.list.row_at(x, y, self.dpi) {
                Some(i) => {
                    if ctrl_down() {
                        if let Some(p) = self.list.sel.iter().position(|&v| v == i) {
                            self.list.sel.remove(p);
                        } else {
                            self.list.sel.push(i);
                        }
                    } else {
                        self.list.sel = vec![i];
                    }
                    self.inv();
                }
                None => {
                    let top = self.list.area.top + self.list.header_h(self.dpi);
                    if y >= top && !self.list.sel.is_empty() {
                        self.list.sel.clear();
                        self.inv();
                    }
                }
            }
            return true;
        }
        false
    }

    fn on_lbutton_up(&mut self, x: i32, y: i32, ctx: &mut Ctx) {
        let id = self.pressed;
        self.pressed = 0;
        if id != 0 && self.btns.iter().any(|b| b.id == id && b.hit(x, y)) {
            match id {
                ID_COPY => self.act_copy(ctx),
                ID_DEL => self.act_del(ctx),
                ID_CLEAR => self.act_clear(ctx),
                ID_RELOAD => self.act_reload(ctx),
                ID_TOP => self.act_top(ctx),
                _ => {}
            }
        }
        self.inv();
    }

    fn on_dbl_click(&mut self, x: i32, y: i32, ctx: &mut Ctx) {
        if !ui::hit(self.list.area, x, y) {
            return;
        }
        if let Some(i) = self.list.row_at(x, y, self.dpi) {
            self.edit(i, ctx);
            self.inv();
        }
    }

    fn on_mouse_wheel(&mut self, x: i32, y: i32, delta: i32, _ctx: &mut Ctx) -> bool {
        if ui::hit(self.list.area, x, y) {
            if self.list.wheel(delta, self.dpi) {
                self.inv();
            }
            return true;
        }
        false
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn temp_rime(tag: &str) -> PathBuf {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        std::env::temp_dir().join(format!("wenshu-{}-{}-{}", tag, std::process::id(), nanos))
    }

    #[test]
    fn refresh_keep_remaps_selection_by_text() {
        let dir = temp_rime("clipboard-remap");
        let p = data::Paths::new(&dir);
        data::save_clipboard(&p, &["甲".to_string(), "乙".into(), "丙".into()]).unwrap();
        let mut page = ClipboardPage::new(&dir);
        page.refresh();
        page.list.sel = vec![1, 2];

        data::save_clipboard(&p, &["新".to_string(), "甲".into(), "乙".into(), "丙".into()]).unwrap();
        page.refresh_keep();
        assert_eq!(page.list.sel, vec![2, 3]);
        let selected: Vec<&str> = page.list.sel.iter().map(|&i| page.clip[i].as_str()).collect();
        assert_eq!(selected, vec!["乙", "丙"]);

        // “丙”已被别处删除：只保留仍在盘上的“乙”的新下标，不能错选同下标的新项。
        data::save_clipboard(&p, &["更新".to_string(), "新".into(), "甲".into(), "乙".into()]).unwrap();
        page.refresh_keep();
        assert_eq!(page.list.sel, vec![3]);
        assert_eq!(page.clip[page.list.sel[0]], "乙");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn confirmed_texts_only_remove_matching_entries() {
        let mut disk = vec!["刚复制".to_string(), "确认前甲".into(), "确认前乙".into()];
        let confirmed = vec!["确认前甲".to_string(), "确认前乙".into()];
        assert_eq!(remove_texts(&mut disk, &confirmed), 2);
        assert_eq!(disk, vec!["刚复制".to_string()]);
    }

    #[test]
    fn failed_save_is_returned_and_reloads_disk() {
        use std::os::windows::fs::OpenOptionsExt;
        let dir = temp_rime("clipboard-save-failure");
        let p = data::Paths::new(&dir);
        data::save_clipboard(&p, &["旧内容".to_string()]).unwrap();
        let mut page = ClipboardPage::new(&dir);
        page.refresh();

        let guard = std::fs::OpenOptions::new().read(true).share_mode(1).open(&p.clip).unwrap();
        page.clip = vec!["未落盘的新内容".to_string()];
        assert!(page.save_and_refresh().is_err());
        assert_eq!(page.clip, vec!["旧内容".to_string()]);
        drop(guard);
        let _ = std::fs::remove_dir_all(&dir);
    }
}

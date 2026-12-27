#![windows_subsystem = "windows"]
// 文枢独立托盘。输入、选词、词频仍由原生 Rime 模块负责。
use std::{path::{Path,PathBuf}, os::windows::ffi::OsStrExt, io::Write};
use windows::core::{w,PCWSTR};
use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM, HINSTANCE, POINT, ERROR_ALREADY_EXISTS, GetLastError};
use windows::Win32::System::{LibraryLoader::GetModuleHandleW, Threading::CreateMutexW, SystemInformation::GetTickCount64};
use windows::Win32::UI::Input::KeyboardAndMouse::{GetKeyState, VK_CAPITAL};
use windows::Win32::UI::{Shell::{NOTIFYICONDATAW, NIF_ICON, NIF_MESSAGE, NIF_TIP, NIM_ADD, NIM_DELETE, NIM_MODIFY, Shell_NotifyIconW, ShellExecuteW}, WindowsAndMessaging::{WNDCLASSW, MSG, CreateWindowExW, DefWindowProcW, DispatchMessageW, TranslateMessage, GetMessageW, RegisterClassW, UnregisterClassW, RegisterWindowMessageW, WS_EX_NOACTIVATE, GetCursorPos, SetForegroundWindow, TrackPopupMenu, PostMessageW, AppendMenuW, CreatePopupMenu, DestroyMenu, SetTimer, PostQuitMessage, DestroyWindow, GetWindowLongPtrW, SetWindowLongPtrW, LoadImageW, DestroyIcon, MF_STRING, MF_SEPARATOR, WM_DESTROY, WM_COMMAND, WM_RBUTTONUP, WM_LBUTTONUP, WM_CONTEXTMENU, TPM_RETURNCMD, TPM_RIGHTBUTTON, WM_TIMER, GWLP_USERDATA, IMAGE_ICON, LR_LOADFROMFILE, SW_SHOWNORMAL}};

static TASKBAR_MESSAGE: std::sync::OnceLock<u32>=std::sync::OnceLock::new();
const SETTINGS_MUTEX: &str = "WenshuVMenuSettingsGui";
const TRAY: u32 = 0x8001;
const ZH: u32=101;
const EN: u32=102;
const SETTINGS: u32=100;
const EXIT: u32=103;
fn userdir()->PathBuf { PathBuf::from(std::env::var_os("APPDATA").unwrap_or_default()).join("Wenshu") }
fn exedir()->PathBuf { std::env::current_exe().ok().and_then(|p|p.parent().map(Path::to_path_buf)).unwrap_or_else(||PathBuf::from(".")) }
fn wide(s:&std::ffi::OsStr)->Vec<u16> {s.encode_wide().chain(std::iter::once(0)).collect()}
fn settings_args(rime: &Path) -> String {
    format!("--rime \"{}\" --mutex {} --show", rime.display(), SETTINGS_MUTEX)
}
fn log(s:&str) {
    if let Ok(mut f)=std::fs::OpenOptions::new().create(true).append(true).open(userdir().join("wenshu-tray.log")) {
        let _=writeln!(f,"{s}");
    }
}
fn caps_lock_on()->bool {
    unsafe {(GetKeyState(VK_CAPITAL.0 as i32)&0x0001)!=0}
}
#[derive(Clone,Copy,Debug,PartialEq,Eq)]
enum State { Zh, En, Brand }
fn icon_name(state:State,caps_on:bool)->&'static str {
    if caps_on && state!=State::Brand {"caps"} else {match state {State::Zh=>"zh",State::En=>"en",State::Brand=>"brand"}}
}
fn tray_label(state:State,caps_on:bool)->&'static str {
    if caps_on && state!=State::Brand {"文枢 · 大写锁定"} else {match state {State::Zh=>"文枢 · 中文",State::En=>"文枢 · 英文",State::Brand=>"文枢 · Melt 英文方案"}}
}
fn decode(s:&str)->Option<State> {
    let value=s.trim_end_matches([char::from(0),char::from(10),char::from(13)]).trim();
    match value {
        // Legacy state files remain readable during an in-place upgrade.
        "0:zh"|"0:t9" => return Some(State::Zh),
        "1:rime_ice"|"1:t9"|"1:melt_eng"|"1:eng"|"1:other" => return Some(State::En),
        "0:melt_eng"|"0:eng"|"0:other" => return Some(State::Brand),
        _=>{},
    }
    let (schema, mode)=value.rsplit_once(':')?;
    match mode {
        "ascii"=>Some(State::En),
        "text" if schema=="rime_ice" || schema=="t9"=>Some(State::Zh),
        "text" if schema=="melt_eng" || schema=="eng"=>Some(State::En),
        _=>None,
    }
}
fn read_state()->Option<State> {
    use std::io::Read;
    let mut raw=[0u8;64];
    let count=std::fs::File::open(userdir().join("wenshu-input-state.txt")).ok()?.read(&mut raw).ok()?;
    std::str::from_utf8(&raw[..count]).ok().and_then(decode)
}
struct Tray { nid:NOTIFYICONDATAW, active:State, caps_on:bool, next_check:u64, registered:bool }
fn should_add(requested_add:bool,registered:bool)->bool { requested_add || !registered }
impl Tray {
    fn bitmap(&mut self,state:State,requested_add:bool,caps_on:bool)->bool {
        let add=should_add(requested_add,self.registered);
        if !add && state==self.active && caps_on==self.caps_on {return false;}
        let name=icon_name(state,caps_on);
        let path=exedir().join(format!("{name}.ico"));
        let icon=unsafe {LoadImageW(None,PCWSTR(wide(path.as_os_str()).as_ptr()),IMAGE_ICON,32,32,LR_LOADFROMFILE).map(|h|windows::Win32::UI::WindowsAndMessaging::HICON(h.0))};
        let Ok(icon)=icon else {log(&format!("图标读取失败: {}",path.display())); return false;};
        let mut next=self.nid;
        next.uFlags=NIF_ICON|NIF_MESSAGE|NIF_TIP;
        next.hIcon=icon;
        let label=tray_label(state,caps_on);
        next.szTip=[0;128];
        for (i,c) in label.encode_utf16().enumerate() { next.szTip[i]=c; }
        let ok=unsafe {Shell_NotifyIconW(if add {NIM_ADD}else{NIM_MODIFY},&next)}.as_bool();
        let _=unsafe {DestroyIcon(next.hIcon)};
        if ok {self.active=state; self.caps_on=caps_on; self.nid.szTip=next.szTip; self.registered=true;} ok
    }
    fn refresh(&mut self) {
        // 状态文件由输入法只在状态变化时写入；旧文件也代表最后已知状态，不能按 mtime 丢弃。
        let now=unsafe{GetTickCount64()};
        if self.next_check==0 || now>=self.next_check {
            let state=read_state().unwrap_or(self.active);
            let caps=caps_lock_on();
            let _=self.bitmap(state,false,caps);
            self.next_check=now+65;
        }
    }
}
unsafe fn open_settings(hwnd:HWND) {
    let p=exedir().join("VMenuSettings.exe");
    if !p.is_file(){log("设置程序缺失");return;}
    let w=wide(p.as_os_str());
    let args=settings_args(&userdir());
    let a=wide(std::ffi::OsStr::new(&args));
    let _=unsafe {ShellExecuteW(Some(hwnd),w!("open"),PCWSTR(w.as_ptr()),PCWSTR(a.as_ptr()),PCWSTR::null(),SW_SHOWNORMAL)};
}
unsafe fn switch(en:bool) {
    let exe=PathBuf::from(std::env::var_os("ProgramFiles").unwrap_or_default()).join("Wenshu/WenshuServer.exe");
    if !exe.is_file(){return;}
    use std::os::windows::process::CommandExt;
    let _=std::process::Command::new(exe).arg(if en{"/ascii"}else{"/nascii"}).creation_flags(0x08000000).status();
}
unsafe fn popup_menu(hwnd:HWND, state:State) {
    let Ok(menu)=(unsafe {CreatePopupMenu()}) else{return;};
    for (title,id,flag) in [("打开文枢设置",SETTINGS,1),(if state==State::Zh {"● 中文"} else {"　中文"},ZH,0),(if state==State::En {"● 英文"} else {"　英文"},EN,0),("退出托盘图标",EXIT,0)] {
        let w=wide(std::ffi::OsStr::new(title));
        let _=unsafe {AppendMenuW(menu,MF_STRING,id as usize,PCWSTR(w.as_ptr()))};
        if flag!=0 {let _=unsafe {AppendMenuW(menu,MF_SEPARATOR,0,PCWSTR::null())};}
    }
    let mut pos=POINT::default();
    let _=unsafe {GetCursorPos(&mut pos)};
    let _=unsafe {SetForegroundWindow(hwnd)};
    let command=unsafe {TrackPopupMenu(menu,TPM_RIGHTBUTTON|TPM_RETURNCMD,pos.x,pos.y,Some(0),hwnd,None)};
    if command.0!=0 {let _=unsafe {PostMessageW(Some(hwnd),WM_COMMAND,WPARAM(command.0 as usize),LPARAM(0))};}
    let _=unsafe {DestroyMenu(menu)};
}
unsafe extern "system" fn wndproc(hwnd:HWND,msg:u32,w:WPARAM,l:LPARAM)->LRESULT {
    let ptr=(unsafe {GetWindowLongPtrW(hwnd,GWLP_USERDATA)}) as *mut Tray;
    let taskbar_message=*TASKBAR_MESSAGE.get_or_init(||unsafe {RegisterWindowMessageW(w!("TaskbarCreated"))});
    if taskbar_message!=0 && msg==taskbar_message && !ptr.is_null() {
        unsafe {(*ptr).registered=false;}
        let state=read_state().unwrap_or(unsafe {(*ptr).active});
        let caps=caps_lock_on();
        let _=unsafe {(*ptr).bitmap(state,true,caps)};
        return LRESULT(0);
    }
    match msg {
        TRAY => {
            let ev=l.0 as u32&0xffff;
            if ev==WM_LBUTTONUP {unsafe {open_settings(hwnd)}}
            if ev==WM_RBUTTONUP || ev==WM_CONTEXTMENU {unsafe {popup_menu(hwnd,if ptr.is_null(){State::Brand}else{(*ptr).active})}}
            LRESULT(0)
        }
        WM_TIMER=>{if !ptr.is_null(){unsafe{(*ptr).refresh()}} LRESULT(0)}
        WM_COMMAND=>{
            if w.0==SETTINGS as usize {unsafe {open_settings(hwnd)}}
            else if w.0==ZH as usize {unsafe {switch(false)}}
            else if w.0==EN as usize {unsafe {switch(true)}}
            else if w.0==EXIT as usize {let _=unsafe {DestroyWindow(hwnd)};}
            LRESULT(0)
        }
        WM_DESTROY=>{if !ptr.is_null() && unsafe {(*ptr).registered}{let _=unsafe {Shell_NotifyIconW(NIM_DELETE,&(*ptr).nid)}; (*ptr).nid.uFlags=Default::default();} unsafe {PostQuitMessage(0)} LRESULT(0)}
        _=>unsafe {DefWindowProcW(hwnd,msg,w,l)},
    }
}
fn main(){
    let Ok(_mutex)=(unsafe {CreateMutexW(None,true,w!(r"Local\WenshuBrandStatus_SingleInstance"))}) else{return;};
    if unsafe {GetLastError()}==ERROR_ALREADY_EXISTS{return;}
    let Ok(module)=(unsafe {GetModuleHandleW(None)}) else{return;};
    let inst=HINSTANCE(module.0);
    let class=w!("WenshuBrandStatusTray");
    let wc=WNDCLASSW{lpfnWndProc:Some(wndproc),hInstance:inst,lpszClassName:class,..Default::default()};
    if unsafe {RegisterClassW(&wc)}==0 {return;}
    let Ok(hwnd)=(unsafe {CreateWindowExW(WS_EX_NOACTIVATE,class,w!(""),Default::default(),0,0,0,0,None,None,Some(inst),None)}) else{return;};
    let initial_state=read_state().unwrap_or(State::Brand);
    let initial_caps=caps_lock_on();
    let mut tray=Box::new(Tray{nid:NOTIFYICONDATAW{cbSize:std::mem::size_of::<NOTIFYICONDATAW>() as u32,hWnd:hwnd,uID:1,uCallbackMessage:TRAY,..Default::default()},active:initial_state,caps_on:initial_caps,next_check:0,registered:false});
    tray.nid.uFlags=NIF_ICON|NIF_MESSAGE|NIF_TIP;
    let label=wide(std::ffi::OsStr::new("文枢输入法"));
    for (i,c) in label.iter().enumerate(){tray.nid.szTip[i]=*c;}
    if !tray.bitmap(initial_state,true,initial_caps) {log("托盘注册失败");let _=unsafe {DestroyWindow(hwnd)};return;}
    let ptr=Box::into_raw(tray);
    unsafe {SetWindowLongPtrW(hwnd,GWLP_USERDATA,ptr as isize); (*ptr).refresh(); SetTimer(Some(hwnd),0,200,None);}
    let mut msg=MSG::default();
    while unsafe {GetMessageW(&mut msg,None,0,0)}.0>0 {unsafe {let _=TranslateMessage(&msg);DispatchMessageW(&msg);}}
    unsafe {drop(Box::from_raw(ptr));}
    let _=unsafe {UnregisterClassW(class,Some(inst))};
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn settings_launch_uses_same_instance_and_quotes_paths(){
        assert_eq!(settings_args(Path::new("C:/App Data/文 枢")), "--rime \"C:/App Data/文 枢\" --mutex WenshuVMenuSettingsGui --show");
    }
    #[test] fn failed_registration_is_retried(){
        assert!(should_add(true,true));
        assert!(should_add(false,false));
        assert!(!should_add(false,true));
    }
    #[test] fn strict_status(){
        assert_eq!(decode("0:zh\n"),Some(State::Zh));
        assert_eq!(decode("1:eng"),Some(State::En));
        assert_eq!(decode("0:melt_eng"),Some(State::Brand));
        assert_eq!(decode("rime_ice:text"),Some(State::Zh));
        assert_eq!(decode("rime_ice:ascii"),Some(State::En));
        assert_eq!(decode("melt_eng:text"),Some(State::En));
        assert_eq!(decode("rime_ice:unknown"),None);
        assert_eq!(decode("1:garbage"),None);
    }
    #[test] fn caps_lock_prefers_a_icon(){
        assert_eq!(icon_name(State::Zh,false),"zh");
        assert_eq!(icon_name(State::En,false),"en");
        assert_eq!(icon_name(State::En,true),"caps");
        assert_eq!(icon_name(State::Zh,true),"caps");
        assert_eq!(icon_name(State::Brand,true),"brand");
        assert_eq!(tray_label(State::En,true),"文枢 · 大写锁定");
    }
}

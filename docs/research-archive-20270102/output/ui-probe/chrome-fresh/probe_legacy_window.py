import ctypes as c, time, json, sys
from pathlib import Path
from ctypes import wintypes as w
out=Path(sys.argv[1]); u=c.windll.user32; k=c.windll.kernel32; u.SetProcessDPIAware()
u.GetWindowLongPtrW.argtypes=[w.HWND,c.c_int]; u.GetWindowLongPtrW.restype=c.c_ssize_t
u.GetWindowTextLengthW.argtypes=[w.HWND]; u.GetWindowTextW.argtypes=[w.HWND,w.LPWSTR,c.c_int]; u.GetClassNameW.argtypes=[w.HWND,w.LPWSTR,c.c_int]
u.GetWindowThreadProcessId.argtypes=[w.HWND,c.POINTER(w.DWORD)]
u.GetWindow.argtypes=[w.HWND,w.UINT]; u.GetWindow.restype=w.HWND
u.IsWindowVisible.argtypes=[w.HWND]; u.GetWindowRect.argtypes=[w.HWND,c.POINTER(w.RECT)]; u.GetWindowRect.restype=w.BOOL
u.GetPropW.argtypes=[w.HWND,w.LPCWSTR]; u.GetPropW.restype=w.HANDLE
u.GetParent.argtypes=[w.HWND]; u.GetParent.restype=w.HWND
u.GetForegroundWindow.restype=w.HWND
u.GetWindowModuleFileNameW.argtypes=[w.HWND,w.LPWSTR,w.UINT]; u.GetWindowModuleFileNameW.restype=w.UINT
k.OpenProcess.argtypes=[w.DWORD,w.BOOL,w.DWORD]; k.OpenProcess.restype=w.HANDLE
k.QueryFullProcessImageNameW.argtypes=[w.HANDLE,w.DWORD,w.LPWSTR,c.POINTER(w.DWORD)]
CB=c.WINFUNCTYPE(w.BOOL,w.HWND,w.LPARAM)
def info(h):
    pid=w.DWORD(); u.GetWindowThreadProcessId(h,c.byref(pid)); cls=c.create_unicode_buffer(256); u.GetClassNameW(h,cls,256); title=c.create_unicode_buffer(512); u.GetWindowTextW(h,title,512); r=w.RECT(); u.GetWindowRect(h,c.byref(r))
    hproc=k.OpenProcess(0x1000,False,pid.value); path=c.create_unicode_buffer(1024); n=w.DWORD(1024)
    if hproc:
        k.QueryFullProcessImageNameW(hproc,0,path,c.byref(n)); k.CloseHandle(hproc)
    mod=c.create_unicode_buffer(1024); u.GetWindowModuleFileNameW(h,mod,1024)
    props={name:int(u.GetPropW(h,name) or 0) for name in ['Wenshu.StatusTipOwner','Wenshu.ModeTip','Weasel.StatusTip','Wenshu.Tip']}
    return dict(hwnd=int(h),pid=int(pid.value),exe=path.value,module=mod.value,cls=cls.value,title=title.value,rect=[r.left,r.top,r.right,r.bottom],visible=bool(u.IsWindowVisible(h)),style=hex(u.GetWindowLongPtrW(h,-16)&0xffffffffffffffff),ex=hex(u.GetWindowLongPtrW(h,-20)&0xffffffffffffffff),owner=int(u.GetWindow(h,4) or 0),parent=int(u.GetParent(h) or 0),props=props)
class KEYBDINPUT(c.Structure): _fields_=[('wVk',w.WORD),('wScan',w.WORD),('dwFlags',w.DWORD),('time',w.DWORD),('dwExtraInfo',c.c_size_t)]
class MOUSEINPUT(c.Structure): _fields_=[('dx',c.c_long),('dy',c.c_long),('mouseData',w.DWORD),('dwFlags',w.DWORD),('time',w.DWORD),('dwExtraInfo',c.c_size_t)]
class HARDWAREINPUT(c.Structure): _fields_=[('uMsg',w.DWORD),('wParamL',w.WORD),('wParamH',w.WORD)]
class INPUTUNION(c.Union): _fields_=[('mi',MOUSEINPUT),('ki',KEYBDINPUT),('hi',HARDWAREINPUT)]
class INPUT(c.Structure): _fields_=[('type',w.DWORD),('u',INPUTUNION)]
u.SendInput.argtypes=[w.UINT,c.POINTER(INPUT),c.c_int]; u.SendInput.restype=w.UINT
def key(vk,up=False):
    inp=INPUT(); inp.type=1; inp.u.ki=KEYBDINPUT(vk,0,2 if up else 0,0,0); return u.SendInput(1,c.byref(inp),c.sizeof(INPUT))
def hotkey(vks=(0x11,0x10,0x32)):
    for vk in vks: key(vk)
    time.sleep(.06)
    for vk in reversed(vks): key(vk,True)
def winrows():
    rows=[]
    @CB
    def visit(h,l):
        try:
            d=info(h)
            if d['cls'].startswith('ATL:') and d['pid'] in (5980,24604): rows.append(d)
        except Exception as e: pass
        return True
    u.EnumWindows(visit,0); return rows
statefile=Path(r'C:\Users\SeanWang\AppData\Roaming\Wenshu\wenshu-input-state.txt')
def state(): return statefile.read_text(encoding='utf-8').strip() if statefile.exists() else ''
before=state(); print('state before',before,flush=True)
if before.endswith('ascii'): print('already ascii, will toggle twice for capture')
fg=u.GetForegroundWindow(); print('fg before',fg,flush=True)
# locate Chrome top window
u.SetForegroundWindow(5980)

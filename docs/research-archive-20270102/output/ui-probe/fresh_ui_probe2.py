import ctypes as c, time, json, sys
from pathlib import Path
from ctypes import wintypes as w
from PIL import ImageGrab
import tkinter as tk
out=Path(sys.argv[1]); out.mkdir(parents=True,exist_ok=True)
u=c.windll.user32; u.SetProcessDPIAware()
u.GetWindowTextLengthW.argtypes=[w.HWND]; u.GetWindowTextW.argtypes=[w.HWND,w.LPWSTR,c.c_int]; u.GetClassNameW.argtypes=[w.HWND,w.LPWSTR,c.c_int]
u.GetWindowThreadProcessId.argtypes=[w.HWND,c.POINTER(w.DWORD)]
u.IsWindowVisible.argtypes=[w.HWND]; u.GetWindowRect.argtypes=[w.HWND,c.POINTER(w.RECT)]; u.GetWindowRect.restype=w.BOOL
CB=c.WINFUNCTYPE(w.BOOL,w.HWND,w.LPARAM)
def windows():
    rows=[]
    @CB
    def visit(h,l):
        pid=w.DWORD(); u.GetWindowThreadProcessId(h,c.byref(pid))
        cls=c.create_unicode_buffer(128); u.GetClassNameW(h,cls,128); title=c.create_unicode_buffer(256); u.GetWindowTextW(h,title,256); r=w.RECT()
        if u.GetWindowRect(h,c.byref(r)):
            vis=bool(u.IsWindowVisible(h))
            if vis or cls.value.startswith('ATL:'):
                rows.append(dict(hwnd=int(h),pid=int(pid.value),cls=cls.value,title=title.value,visible=vis,rect=[r.left,r.top,r.right,r.bottom]))
        return True
    u.EnumWindows(visit,0); return rows
class KEYBDINPUT(c.Structure):
    _fields_=[('wVk',w.WORD),('wScan',w.WORD),('dwFlags',w.DWORD),('time',w.DWORD),('dwExtraInfo',c.c_size_t)]
class MOUSEINPUT(c.Structure):
    _fields_=[('dx',c.c_long),('dy',c.c_long),('mouseData',w.DWORD),('dwFlags',w.DWORD),('time',w.DWORD),('dwExtraInfo',c.c_size_t)]
class HARDWAREINPUT(c.Structure):
    _fields_=[('uMsg',w.DWORD),('wParamL',w.WORD),('wParamH',w.WORD)]
class INPUTUNION(c.Union):
    _fields_=[('mi',MOUSEINPUT),('ki',KEYBDINPUT),('hi',HARDWAREINPUT)]
class INPUT(c.Structure):
    _fields_=[('type',w.DWORD),('u',INPUTUNION)]
u.SendInput.argtypes=[w.UINT,c.POINTER(INPUT),c.c_int]; u.SendInput.restype=w.UINT
def key(vk,up=False):
    inp=INPUT(); inp.type=1; inp.u.ki=KEYBDINPUT(vk,0,2 if up else 0,0,0); n=u.SendInput(1,c.byref(inp),c.sizeof(INPUT)); return n
def hotkey_ctrl_shift_2():
    for k in (0x11,0x10,0x32): key(k)
    time.sleep(.04)
    for k in (0x32,0x10,0x11): key(k,True)
def shift():
    key(0x10); time.sleep(.04); key(0x10,True)
statefile=Path(r'C:\Users\SeanWang\AppData\Roaming\Wenshu\wenshu-input-state.txt')
def state(): return statefile.read_text(encoding='utf-8').strip() if statefile.exists() else ''
root=tk.Tk(); root.title('wenshu fresh ui probe'); root.geometry('680x380+520+420'); root.attributes('-topmost',True)
txt=tk.Text(root,font=('Consolas',13)); txt.pack(fill='both',expand=True)
txt.insert('1.0','API Gateway\n\nnova输入\n'); txt.focus_set()
root.update(); root.after(300); root.update()
u.SetForegroundWindow(root.winfo_id()); root.lift(); txt.focus_force(); root.update(); time.sleep(.5)
hwnd=u.GetAncestor(root.winfo_id(),2)
rows=[]; shots=[]; t0=time.monotonic()
def capture(name):
    im=ImageGrab.grab(all_screens=True); p=out/name; im.save(p); shots.append(dict(name=name,t=round(time.monotonic()-t0,3),state=state()))
def sample(name):
    rows.append(dict(name=name,t=round(time.monotonic()-t0,3),state=state(),fg=int(u.GetForegroundWindow()),windows=[x for x in windows() if x['visible'] and (x['pid']==24604 or x['pid']==2792 or x['hwnd']==int(hwnd))]))
print('initial state',state(),'hwnd',hwnd,'fg',u.GetForegroundWindow(),flush=True)
try:
    time.sleep(.2); sample('before'); capture('before.png')
    hotkey_ctrl_shift_2()
    for delay,name in ((.08,'after-80ms'),(.2,'after-280ms'),(.35,'after-630ms'),(.5,'after-1130ms'),(.4,'after-1530ms')):
        time.sleep(delay); sample(name); capture(name+'.png')
    print('state after hotkey',state(),flush=True)
    hotkey_ctrl_shift_2(); time.sleep(.35); sample('restored'); capture('restored.png'); print('restored',state(),flush=True)
finally:
    (out/'events.json').write_text(json.dumps(dict(host_hwnd=int(hwnd),rows=rows,shots=shots),ensure_ascii=False,indent=2),encoding='utf-8')
    root.destroy()

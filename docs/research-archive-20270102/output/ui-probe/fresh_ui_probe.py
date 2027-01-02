import ctypes as c, time, json, sys
from pathlib import Path
from ctypes import wintypes as w
from PIL import ImageGrab
import tkinter as tk
from tkinter import scrolledtext
out=Path(sys.argv[1]); out.mkdir(parents=True,exist_ok=True)
u=c.windll.user32; u.SetProcessDPIAware()
u.GetWindowTextLengthW.argtypes=[w.HWND]; u.GetWindowTextW.argtypes=[w.HWND,w.LPWSTR,c.c_int]; u.GetClassNameW.argtypes=[w.HWND,w.LPWSTR,c.c_int]
u.GetWindowThreadProcessId.argtypes=[w.HWND,c.POINTER(w.DWORD)]
u.IsWindowVisible.argtypes=[w.HWND]; u.GetWindowRect.argtypes=[w.HWND,c.POINTER(w.RECT)]
CB=c.WINFUNCTYPE(w.BOOL,w.HWND,w.LPARAM)
class RECT(c.Structure): _fields_=[('left',c.c_long),('top',c.c_long),('right',c.c_long),('bottom',c.c_long)]
def windows():
    rows=[]
    @CB
    def visit(h,l):
        pid=w.DWORD(); u.GetWindowThreadProcessId(h,c.byref(pid))
        cls=c.create_unicode_buffer(128); u.GetClassNameW(h,cls,128); title=c.create_unicode_buffer(256); u.GetWindowTextW(h,title,256); r=RECT()
        if u.GetWindowRect(h,c.byref(r)):
            vis=bool(u.IsWindowVisible(h))
            if vis or cls.value.startswith('ATL:'):
                rows.append(dict(hwnd=int(h),pid=int(pid.value),cls=cls.value,title=title.value,visible=vis,rect=[r.left,r.top,r.right,r.bottom]))
        return True
    u.EnumWindows(visit,0); return rows
def key(vk,up=False): u.keybd_event(vk,0,2 if up else 0,c.c_size_t(0))
def hotkey_ctrl_shift_2():
    key(0x11); key(0x10); key(0x32); time.sleep(.05); key(0x32,True); key(0x10,True); key(0x11,True)
def shift():
    key(0x10); time.sleep(.05); key(0x10,True)
statefile=Path(r'C:\Users\SeanWang\AppData\Roaming\Wenshu\wenshu-input-state.txt')
def state(): return statefile.read_text(encoding='utf-8').strip() if statefile.exists() else ''
root=tk.Tk(); root.title('wenshu fresh ui probe'); root.geometry('680x380+520+420'); root.attributes('-topmost',True)
txt=tk.Text(root,font=('Consolas',13)); txt.pack(fill='both',expand=True)
txt.insert('1.0','API Gateway\n\nnova输入\n'); txt.focus_set()
root.update(); root.after(300); root.update()
u.SetForegroundWindow(root.winfo_id()); root.lift(); txt.focus_force(); root.update(); time.sleep(.5)
hwnd=u.GetAncestor(root.winfo_id(),2)
rows=[]; shots=[]
def capture(name):
    im=ImageGrab.grab(all_screens=True); p=out/name; im.save(p); shots.append(dict(name=name,t=round(time.monotonic()-t0,3),state=state()))
def sample(name):
    rows.append(dict(name=name,t=round(time.monotonic()-t0,3),state=state(),windows=[x for x in windows() if x['visible'] and (x['pid']==24604 or x['pid']==2792 or x['hwnd']==int(hwnd))]))
print('initial state',state(),'hwnd',hwnd,'fg',u.GetForegroundWindow(),flush=True)
t0=time.monotonic()
try:
    time.sleep(.2); sample('before'); capture('before.png')
    hotkey_ctrl_shift_2()
    time.sleep(.25); sample('after-ctrl-shift-2-250ms'); capture('after-ctrl-shift-2-250ms.png')
    time.sleep(.5); sample('after-650ms'); capture('after-650ms.png')
    time.sleep(.8); sample('after-1450ms'); capture('after-1450ms.png')
    print('state after hotkey',state(),flush=True)
    hotkey_ctrl_shift_2(); time.sleep(.35); sample('restored'); capture('restored.png'); print('restored',state(),flush=True)
finally:
    (out/'events.json').write_text(json.dumps(dict(host_hwnd=int(hwnd),rows=rows,shots=shots),ensure_ascii=False,indent=2),encoding='utf-8')
    root.destroy()

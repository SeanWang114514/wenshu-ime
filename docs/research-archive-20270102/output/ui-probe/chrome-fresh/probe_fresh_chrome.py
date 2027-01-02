import ctypes as c, time, json, sys, subprocess, shutil
from pathlib import Path
from ctypes import wintypes as w
from PIL import ImageGrab
out=Path(sys.argv[1]); prof=out/'profile'; 
if prof.exists(): shutil.rmtree(prof)
html=(out/'input.html').resolve().as_uri()
chrome=r'C:\Program Files\Google\Chrome\Application\chrome.exe'
u=c.windll.user32; u.SetProcessDPIAware()
u.GetWindowTextLengthW.argtypes=[w.HWND]; u.GetWindowTextW.argtypes=[w.HWND,w.LPWSTR,c.c_int]; u.GetClassNameW.argtypes=[w.HWND,w.LPWSTR,c.c_int]
u.GetWindowThreadProcessId.argtypes=[w.HWND,c.POINTER(w.DWORD)]
u.IsWindowVisible.argtypes=[w.HWND]; u.GetWindowRect.argtypes=[w.HWND,c.POINTER(w.RECT)]; u.GetWindowRect.restype=w.BOOL
u.GetForegroundWindow.restype=w.HWND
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
    inp=INPUT(); inp.type=1; inp.u.ki=KEYBDINPUT(vk,0,2 if up else 0,0,0); return u.SendInput(1,c.byref(inp),c.sizeof(INPUT))
def hotkey(vks=(0x11,0x10,0x32)):
    for k in vks: key(k)
    time.sleep(.05)
    for k in reversed(vks): key(k,True)
statefile=Path(r'C:\Users\SeanWang\AppData\Roaming\Wenshu\wenshu-input-state.txt')
def state(): return statefile.read_text(encoding='utf-8').strip() if statefile.exists() else ''
p=subprocess.Popen([chrome,'--user-data-dir='+str(prof),'--no-first-run','--no-default-browser-check','--disable-extensions','--disable-sync','--new-window',html])
print('launched pid',p.pid,flush=True)
hwnd=None
for _ in range(40):
    time.sleep(.35)
    ws=windows(); cand=[x for x in ws if x['title']=='Wenshu fresh Chrome probe' and x['visible']]
    if cand: hwnd=cand[0]['hwnd']; break
print('window',hwnd,'state',state(),flush=True)
if hwnd:
    u.ShowWindow(hwnd,9); time.sleep(.2); u.SetForegroundWindow(hwnd); time.sleep(.8)
    print('foreground',u.GetForegroundWindow(),'target',hwnd,flush=True)
rows=[]; shots=[]; t0=time.monotonic()
def capture(name):
    im=ImageGrab.grab(all_screens=True); p=out/name; im.save(p); shots.append(dict(name=name,t=round(time.monotonic()-t0,3),state=state()))
def sample(name):
    ws=windows(); fg=int(u.GetForegroundWindow())
    rows.append(dict(name=name,t=round(time.monotonic()-t0,3),state=state(),fg=fg,windows=[x for x in ws if (x['pid'] in (24604,2792) or x['hwnd']==fg or x['cls'].startswith('ATL:')) and (x['visible'] or x['cls'].startswith('ATL:'))]))
try:
    sample('before'); capture('before.png')
    hotkey((0x11,0x10,0x32))
    for delay,name in ((.08,'after-80ms'),(.2,'after-280ms'),(.35,'after-630ms'),(.5,'after-1130ms'),(.4,'after-1530ms')):
        time.sleep(delay); sample(name); capture(name+'.png')
    print('state after hotkey',state(),flush=True)
    hotkey((0x11,0x10,0x32)); time.sleep(.35); sample('restored'); capture('restored.png'); print('restored',state(),flush=True)
finally:
    (out/'events.json').write_text(json.dumps(dict(launcher_pid=p.pid,window=hwnd,rows=rows,shots=shots),ensure_ascii=False,indent=2),encoding='utf-8')
    try: subprocess.run(['taskkill','/PID',str(p.pid),'/T','/F'],capture_output=True,timeout=10)
    except Exception as e: print('kill err',e)

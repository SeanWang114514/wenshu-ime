import ctypes as c, json, sys
from pathlib import Path
from ctypes import wintypes as w
from PIL import ImageGrab
out=Path(sys.argv[1]); u=c.windll.user32; u.SetProcessDPIAware()
u.GetWindowTextLengthW.argtypes=[w.HWND]; u.GetWindowTextW.argtypes=[w.HWND,w.LPWSTR,c.c_int]; u.GetClassNameW.argtypes=[w.HWND,w.LPWSTR,c.c_int]
CB=c.WINFUNCTYPE(w.BOOL,w.HWND,w.LPARAM)
class RECT(c.Structure): _fields_=[('l',c.c_long),('t',c.c_long),('r',c.c_long),('b',c.c_long)]
rows=[]
@CB
def visit(h,l):
    pid=w.DWORD(); u.GetWindowThreadProcessId(h,c.byref(pid)); cls=c.create_unicode_buffer(128); u.GetClassNameW(h,cls,128); title=c.create_unicode_buffer(256); u.GetWindowTextW(h,title,256); r=RECT()
    if u.GetWindowRect(h,c.byref(r)):
        if u.IsWindowVisible(h) or cls.value.startswith('ATL:') or pid.value in (24604,2792):
            rows.append(dict(hwnd=int(h),pid=int(pid.value),cls=cls.value,title=title.value,visible=bool(u.IsWindowVisible(h)),rect=[r.l,r.t,r.r,r.b]))
    return True
u.EnumWindows(visit,0)
(out/'windows.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2),encoding='utf-8')
im=ImageGrab.grab(all_screens=True); im.save(out/'desktop.png')
for x in rows:
    if x['visible'] and (x['pid'] in (24604,2792) or x['cls'].startswith('ATL:') or x['title'] or x['cls'] in ('IME','MSCTFIME UI')): print(x)
print('screen', im.size)

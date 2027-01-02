import ctypes as c, sys, json
from ctypes import wintypes as w
u=c.windll.user32; k=c.windll.kernel32; u.SetProcessDPIAware()
u.GetWindowLongPtrW.argtypes=[w.HWND,c.c_int]; u.GetWindowLongPtrW.restype=c.c_ssize_t
u.GetWindowTextLengthW.argtypes=[w.HWND]; u.GetWindowTextW.argtypes=[w.HWND,w.LPWSTR,c.c_int]; u.GetClassNameW.argtypes=[w.HWND,w.LPWSTR,c.c_int]
u.GetWindowThreadProcessId.argtypes=[w.HWND,c.POINTER(w.DWORD)]
u.GetWindow.argtypes=[w.HWND,w.UINT]; u.GetWindow.restype=w.HWND
u.IsWindowVisible.argtypes=[w.HWND]; u.GetWindowRect.argtypes=[w.HWND,c.POINTER(w.RECT)]; u.GetWindowRect.restype=w.BOOL
u.GetPropW.argtypes=[w.HWND,w.LPCWSTR]; u.GetPropW.restype=w.HANDLE
u.GetParent.argtypes=[w.HWND]; u.GetParent.restype=w.HWND
k.OpenProcess.argtypes=[w.DWORD,w.BOOL,w.DWORD]; k.OpenProcess.restype=w.HANDLE
k.QueryFullProcessImageNameW.argtypes=[w.HANDLE,w.DWORD,w.LPWSTR,c.POINTER(w.DWORD)]
CB=c.WINFUNCTYPE(w.BOOL,w.HWND,w.LPARAM)
def info(h):
    pid=w.DWORD(); u.GetWindowThreadProcessId(h,c.byref(pid)); cls=c.create_unicode_buffer(256); u.GetClassNameW(h,cls,256); title=c.create_unicode_buffer(512); u.GetWindowTextW(h,title,512); r=w.RECT(); u.GetWindowRect(h,c.byref(r))
    hproc=k.OpenProcess(0x1000,False,pid.value); path=c.create_unicode_buffer(1024); n=w.DWORD(1024)
    if hproc:
        k.QueryFullProcessImageNameW(hproc,0,path,c.byref(n)); k.CloseHandle(hproc)
    props={}
    for name in ['Wenshu.StatusTipOwner','Wenshu.ModeTip','Weasel.StatusTip','Wenshu.Tip']:
        props[name]=int(u.GetPropW(h,name) or 0)
    return dict(hwnd=int(h),pid=int(pid.value),exe=path.value,cls=cls.value,title=title.value,rect=[r.left,r.top,r.right,r.bottom],visible=bool(u.IsWindowVisible(h)),style=hex(u.GetWindowLongPtrW(h,-16)&0xffffffffffffffff),ex=hex(u.GetWindowLongPtrW(h,-20)&0xffffffffffffffff),owner=int(u.GetWindow(h,4) or 0),parent=int(u.GetParent(h) or 0),props=props)
@CB
def visit(h,l):
    try:
        d=info(h)
        if d['pid'] in (5980,24604,2792,4636,1884) and (d['visible'] or d['cls'].startswith('ATL:')): print(json.dumps(d,ensure_ascii=False))
    except Exception as e: print('err',h,e)
    return True
u.EnumWindows(visit,0)

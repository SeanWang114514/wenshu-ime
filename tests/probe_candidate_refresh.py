"""Disposable engine probe for candidate ordering and per-key latency."""
import ctypes as c, os, shutil, tempfile, time, sys
sys.stdout.reconfigure(encoding="utf-8")
from pathlib import Path
from test_engine_context import Engine
live = Path(os.environ["APPDATA"]) / "Wenshu"
p = Path(tempfile.mkdtemp(prefix="wenshu_order_")) / "profile"
p.mkdir()
for name in ("build", "lua", "opencc", "cn_dicts", "en_dicts", "nova_lm"):
    if (live/name).is_dir(): shutil.copytree(live/name,p/name)
for pattern in ("*.yaml", "*.txt"):
    for f in live.glob(pattern):
        if any(x in f.name.lower() for x in ("voice", "key", "clipboard", "secret", "token", "log")): continue
        shutil.copy(f,p/f.name)
e=Engine("C:/Program Files/Wenshu/rime.dll",str(p)); e.open()
time.sleep(3)
key=e.fn("process_key",c.c_int,[c.c_uint64,c.c_int,c.c_int])
def tap(k):
    t=time.perf_counter(); key(e.sid,k,0); key(e.sid,k,1<<30)
    return round((time.perf_counter()-t)*1000,2)
try:
    for run in range(3):
        e.fn("clear_composition",None,[c.c_uint64])(e.sid)
        times=[tap(ord(ch)) for ch in "dazi"]
        initial=e.candidates()[:5]
        tap(ord("=")); forward=e.candidates()[:5]
        tap(ord("-")); back=e.candidates()[:5]
        print("run",run,"key_ms",times,"initial",initial,"next",forward,"back",back,"stable",initial==back)
finally: e.finish()
print("PROFILE",p)
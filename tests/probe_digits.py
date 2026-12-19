# -*- coding: utf-8 -*-
import ctypes as c, os, shutil, sys, tempfile, time
sys.stdout.reconfigure(encoding="utf-8")
from pathlib import Path
from test_engine_context import Engine, Context
live = Path(os.environ["APPDATA"]) / "Wenshu"
d = Path(tempfile.mkdtemp(prefix="wenshu_dig2_")) / "profile"; d.mkdir()
for n in ("build","lua","opencc","cn_dicts","en_dicts","nova_lm"):
    if (live/n).is_dir(): shutil.copytree(live/n, d/n)
for pat in ("*.yaml","*.txt"):
    for f in live.glob(pat):
        if any(x in f.name.lower() for x in ("voice","key","clipboard","secret","token","log")): continue
        shutil.copy(f, d/f.name)
e = Engine("C:/Program Files/Wenshu/rime.dll", str(d)); e.open(); time.sleep(2)
key = e.fn("process_key", c.c_int, [c.c_uint64, c.c_int, c.c_int])
def snap():
    x = Context(); x.data_size = c.sizeof(Context)-4
    ok = e.fn("get_context", c.c_int, [c.c_uint64, c.c_void_p])(e.sid, c.byref(x))
    out = {"ok":ok,"preedit":"","cands":[],"preview":""}
    if ok:
        out["preedit"] = x.composition.preedit.decode("utf-8","replace") if x.composition.preedit else ""
        out["preview"] = x.commit_text_preview.decode("utf-8","replace") if x.commit_text_preview else ""
        if x.menu.candidates:
            out["cands"] = [x.menu.candidates[i].text.decode("utf-8","replace") for i in range(x.menu.num_candidates)]
    e.fn("free_context", c.c_int, [c.c_void_p])(c.byref(x))
    return out
def tap(ch):
    key(e.sid, ord(ch), 0); key(e.sid, ord(ch), 1<<30); time.sleep(0.02)
for digits in ("131","258","1314"):
    e.fn("clear_composition", None, [c.c_uint64])(e.sid)
    print("== input", digits)
    for k in digits:
        tap(k); s = snap()
        print(f"  key {k}: commit={e.take_commit()!r} preedit={s['preedit']!r} cands={s['cands'][:4]} preview={s['preview']!r}")
    print("  idle: commit=", repr(e.take_commit()), "ctx=", snap())
    tap(" ")
    print("  after space: commit=", repr(e.take_commit()), "ctx=", snap())
e.finish()

# -*- coding: utf-8 -*-
"""逐文件定位耗时代价：backup lua + 单个新文件。"""
import ctypes as c, os, shutil, sys, tempfile, time
sys.stdout.reconfigure(encoding="utf-8")
from pathlib import Path
from test_engine_context import Engine
live = Path(os.environ["APPDATA"]) / "Wenshu"
backup = sorted(live.glob("lua-backup-*"))[-1]

def build(overlay):
    d = Path(tempfile.mkdtemp(prefix="wenshu_one_")) / "profile"; d.mkdir()
    for n in ("build", "opencc", "cn_dicts", "en_dicts", "nova_lm"):
        if (live / n).is_dir(): shutil.copytree(live / n, d / n)
    shutil.copytree(backup, d / "lua")
    for name in overlay:
        shutil.copy(live / "lua" / name, d / "lua" / name)
    for pat in ("*.yaml", "*.txt"):
        for f in live.glob(pat):
            if any(x in f.name.lower() for x in ("voice", "key", "clipboard", "secret", "token", "log")): continue
            shutil.copy(f, d / f.name)
    return d

def measure(overlay, label, rounds=3):
    d = build(overlay)
    e = Engine("C:/Program Files/Wenshu/rime.dll", str(d)); e.open(); time.sleep(2.5)
    key = e.fn("process_key", c.c_int, [c.c_uint64, c.c_int, c.c_int])
    rows = []
    try:
        for _ in range(rounds):
            e.fn("clear_composition", None, [c.c_uint64])(e.sid)
            times = []
            for ch in "dazi":
                t = time.perf_counter(); key(e.sid, ord(ch), 0); key(e.sid, ord(ch), 1 << 30)
                times.append(round((time.perf_counter() - t) * 1000, 1))
            rows.append(times)
    finally:
        e.finish()
    flat = [x for r in rows[1:] for x in r]
    print(label, rows, "avg(steady)", round(sum(flat) / len(flat), 1))
    return flat

measure([], "baseline(old)")
measure(["nova_bridge.lua"], "+bridge")
measure(["nova_weight.lua"], "+weight")
measure(["num_live_proc.lua"], "+numlive")

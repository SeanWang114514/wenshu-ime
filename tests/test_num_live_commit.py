# -*- coding: utf-8 -*-
"""数字串收尾回归：131 + 空格/回车不得补出收藏词余量。"""
import ctypes as c, os, shutil, sys, tempfile, time
sys.stdout.reconfigure(encoding="utf-8")
from pathlib import Path
from test_engine_context import Engine, Context

def profile():
    live = Path(os.environ["APPDATA"]) / "Wenshu"
    d = Path(tempfile.mkdtemp(prefix="wenshu_digit_test_")) / "profile"
    d.mkdir()
    def copy_file(src, dst):
        if Path(src).suffix.lower() == ".gguf":
            os.link(src, dst)  # Share model bytes; never create another model copy.
            return dst
        return shutil.copy2(src, dst)
    for n in ("build", "lua", "opencc", "cn_dicts", "en_dicts", "nova_lm"):
        if (live / n).is_dir():
            shutil.copytree(live / n, d / n, copy_function=copy_file)
    repo = Path(__file__).resolve().parent.parent / "rime-sandbox" / "lua"
    for f in repo.rglob("*.lua"):
        dst = d / "lua" / f.relative_to(repo)
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(f, dst)
    for pat in ("*.yaml", "*.txt"):
        for f in live.glob(pat):
            if any(x in f.name.lower() for x in ("voice", "key", "clipboard", "secret", "token", "log")):
                continue
            shutil.copy(f, d / f.name)
    return d

def run(keys, select=False, display=True):
    d = profile()
    e = Engine("C:/Program Files/Wenshu/rime.dll", str(d))
    e.open(); time.sleep(1.5)
    if display:
        e.fn("set_property", None, [c.c_uint64, c.c_char_p, c.c_char_p])(e.sid, b"wenshu_num_display_v1", b"1")
    pk = e.fn("process_key", c.c_int, [c.c_uint64, c.c_int, c.c_int])
    texts = []
    def tap(ch):
        pk(e.sid, ord(ch), 0); pk(e.sid, ord(ch), 1 << 30)
        got = e.take_commit()
        if got: texts.append(got)
    try:
        for ch in keys: tap(ch)
        ctx = Context(); ctx.data_size = c.sizeof(Context) - 4
        e.fn("get_context", c.c_int, [c.c_uint64, c.c_void_p])(e.sid, c.byref(ctx))
        cands = [ctx.menu.candidates[i].text.decode("utf-8", "replace") for i in range(ctx.menu.num_candidates)] if ctx.menu.candidates else []
        comments = [(ctx.menu.candidates[i].comment or b"").decode("utf-8", "replace") for i in range(ctx.menu.num_candidates)] if ctx.menu.candidates else []
        preedit = ctx.composition.preedit.decode("utf-8", "replace") if ctx.composition.preedit else ""
        e.fn("free_context", c.c_int, [c.c_void_p])(c.byref(ctx))
        if select:
            assert e.fn("select_candidate_on_current_page", c.c_int, [c.c_uint64, c.c_size_t])(e.sid, 0)
            texts.append(e.take_commit() or "")
        return "".join(texts), preedit, cands, comments
    finally:
        e.finish()
        shutil.rmtree(d.parent)

failures = []
for digits, tail in (("131", " "), ("131", "\r"), ("1314", " ")):
    typed, preedit, cands, comments = run(digits + tail)
    if typed != digits:
        failures.append("%s%s commits %r (expected %r) cands=%r" % (digits, repr(tail), typed, digits, cands))
    if preedit:
        failures.append("%s%s leaves preedit %r" % (digits, tail, preedit))

typed, preedit, cands, comments = run("131")
if typed != "131": failures.append("131 alone commits %r" % (typed,))
if cands != ["22500717"]: failures.append("131 engine commit text drift: %r" % (cands,))
if not comments or not comments[0].startswith("NL1:11:13122500717"): failures.append("complete display metadata missing: %r" % (comments,))
typed, _, _, _ = run("131", select=True)
if typed != "13122500717": failures.append("mouse selection duplicated digits: %r" % typed)

_, _, _, comments = run("131", display=False)
if any("NL1:" in value for value in comments): failures.append("old server leaked display metadata")

for f in failures: print("FAIL", f)
print("PASS: digits commit verbatim, space/enter never append a favourite remainder" if not failures else "FAILED")
sys.exit(1 if failures else 0)

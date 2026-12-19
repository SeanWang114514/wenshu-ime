"""Run only on a disposable, prebuilt profile with a 131 favorite."""
import ctypes as c, sys, os
from pathlib import Path
from test_engine_context import Engine
p = Path(sys.argv[2]).resolve()
assert p != (Path(os.environ["APPDATA"]) / "Wenshu").resolve() and (p / "build/rime_ice.schema.yaml").exists()
e = Engine(sys.argv[1], str(p))
e.open()
key = e.fn("process_key", c.c_int, [c.c_uint64,c.c_int,c.c_int])
def send(k, up=False):
    key(e.sid,k,int(up)<<30)
    commit, menu = e.take_commit(), e.candidates()
    raw = e.fn("get_input", c.c_char_p, [c.c_uint64])(e.sid)
    assert bool(raw) == bool(menu), "unexpected empty composition"
    return commit, menu
try:
    for seq in ("311", "1315", "777131", "131"):
        for i,ch in enumerate(seq):
            down = send(ord(ch))
            up = send(ord(ch), True)
            print(seq[:i+1], repr(down[0]),len(down[1]),repr(up[0]),len(up[1]))
            assert down == (ch, []), "commit must be separate from composition"
            assert not up[0] and bool(up[1]) == (seq[:i+1] == "131")
        if seq == "131":
            word = up[1][0]
            assert not word.startswith(seq) and len(word)>0
            assert send(0xff0d) == (word, [])
        send(0xff1b)
    for ch in "1315":
        assert send(ord(ch)) == (ch, [])
    for ch in "1315":
        assert send(ord(ch), True) == ("", [])
    print("PASS overlap and composition")
finally:
    e.finish()
"""Real engine state protocol on a fresh profile; no user data modification."""
import ctypes as c, os, shutil, sys, tempfile, time
from pathlib import Path
from test_engine_context import Engine
dll=Path(sys.argv[1]); assert dll.name.lower()=="rime.dll"
with tempfile.TemporaryDirectory(prefix="ws-state-") as td:
    root=Path(td); (root/"lua").mkdir(); (root/"build").mkdir(); (root/"cn_dicts").mkdir()
    src=Path(sys.argv[2]); assert root.resolve()!=src.resolve()
    for name in ("en_dicts","opencc"):
        p=src/name
        if p.exists(): shutil.copytree(p,root/name,ignore=shutil.ignore_patterns("LOCK","LOG","LOG.old"))
    lua=Path(__file__).resolve().parents[1]/"rime-sandbox/lua"

    for name in ("num_live_proc.lua","num_live_data.lua","num_live_trans.lua","wenshu_presentation.lua"):
        shutil.copyfile(lua/name,root/"lua"/name)
    for name in ("rime_ice.dict.yaml","melt_eng.dict.yaml","custom_phrase.txt"):
        p=src/name
        if p.exists(): shutil.copyfile(p,root/name)
    for p in (src/"build").iterdir():
        if p.is_file() and p.stat().st_size<50000010 and p.suffix != ".bin": shutil.copyfile(p,root/"build"/p.name)
    for p in (src/"cn_dicts").glob("*.dict.yaml"):
        shutil.copyfile(p,root/"cn_dicts"/p.name)
    base=Path(__file__).resolve().parent
    probe_file=base/"tray_state_filter.py"
    import importlib.util
    spec=importlib.util.spec_from_file_location("state_probe", probe_file) if False else None
    (root/"lua"/"wenshu_presentation.lua").write_bytes(probe_file.read_bytes())
    with open(root/"default.custom.yaml","w",encoding="utf-8") as f:
        f.write("patch:" + chr(10) + "  engine/filters/+:" + chr(10) + "    - lua_filter@*wenshu_presentation" + chr(10))
    for p in (src/"lua").glob("*.lua"):
        if not (root/"lua"/p.name).exists(): shutil.copyfile(p,root/"lua"/p.name)
    for p in src.glob("*reverse*"):
        if p.is_file(): shutil.move(str(root/"build"/p.name),root/("ignored-"+p.name))
    e=Engine(str(dll),str(root)); e.open()
    seq=e.fn("process_key",c.c_int,[c.c_uint64,c.c_int,c.c_int]); raw=e.fn("get_input",c.c_char_p,[c.c_uint64]); opt=e.fn("set_option",None,[c.c_uint64,c.c_char_p,c.c_bool]); schema=e.fn("select_schema",c.c_int,[c.c_uint64,c.c_char_p]); get=e.fn("get_property",c.c_int,[c.c_uint64,c.c_char_p,c.c_char_p,c.c_size_t])
    def state():
        b=c.create_string_buffer(128); ok=get(e.sid,b"wenshu_presentation",b,len(b)); return b.value.decode() if ok else None
    try:
        e.keys("a"); print("valid candidates",len(e.candidates()))
        assert len(e.candidates())>0
        print("loaded text",state()); e.keys(chr(27))
        assert schema(e.sid,b"melt_eng"); time.sleep(0.2); e.keys("a"); print("melt",state()); assert state()=="melt_eng:text"; e.keys(chr(13))
        assert schema(e.sid,b"rime_ice"); time.sleep(0.2); e.keys("a"); print("zh",state()); assert state()=="rime_ice:text"; e.keys(chr(27))
        opt(e.sid,b"ascii_mode",True); e.keys("a"); print("ascii",state()); assert state()=="rime_ice:ascii"; e.keys(chr(27))
        assert schema(e.sid,b"melt_eng"); time.sleep(0.2); opt(e.sid,b"ascii_mode",False); e.keys("a"); print("melt again",state()); assert state()=="melt_eng:text"
    finally:
        print("diagnostic",state(),(root/"new-probe.txt").read_text(encoding="utf-8") if (root/"new-probe.txt").exists() else None)
        e.finish()

import ctypes as c, os, pathlib, shutil, tempfile
root = pathlib.Path(os.environ["ProgramFiles"]) / "Wenshu"
original = pathlib.Path(os.environ["APPDATA"]) / "Wenshu"
class Traits(c.Structure):
    _fields_ = [('size', c.c_int), *[(x, c.c_char_p) for x in ('shared','user','name','code','version','app')]]
class Composition(c.Structure):
    _fields_ = [('length', c.c_int), ('cursor_pos', c.c_int), ('sel_start', c.c_int), ('sel_end', c.c_int), ('preedit', c.c_char_p)]
class Candidate(c.Structure):
    _fields_ = [('text', c.c_char_p), ('comment', c.c_char_p), ('reserved', c.c_void_p)]
class Menu(c.Structure):
    _fields_ = [('page_size', c.c_int), ('page_no', c.c_int), ('last', c.c_int), ('highlighted', c.c_int), ('num_candidates', c.c_int), ('candidates', c.POINTER(Candidate)), ('select_keys', c.c_char_p)]
class Context(c.Structure):
    _fields_ = [('size', c.c_int), ('composition', Composition), ('menu', Menu), ('preview', c.c_char_p), ('select_labels', c.POINTER(c.c_char_p))]
PATCH = (
    '  local _d = io.open(os.getenv("TEMP") .. "/nova_q.log", "a")\n'
    '  if _d then local _p = {} for _, _i in ipairs(idx) do _p[#_p + 1] = tostring(q[_i]) end\n'
    '    _d:write("N=" .. #idx .. " Q=" .. table.concat(_p, ",") .. "\\n") _d:close() end\n'
)
with os.add_dll_directory(str(root)), tempfile.TemporaryDirectory(prefix="wenshu-q-") as tmp:
    user = pathlib.Path(tmp)
    for name in ('build', 'lua', 'opencc', 'custom_phrase.txt', 'num_phrase.txt', 'vmenu-settings.txt'):
        p = original / name
        if p.is_dir(): shutil.copytree(p, user / name)
        elif p.is_file(): shutil.copy2(p, user / name)
    lua_file = user / "lua" / "nova_badge.lua"
    src = lua_file.read_text(encoding="utf-8")
    needle = "  if maxq <= 0 then return nil end"
    assert needle in src
    lua_file.write_text(src.replace(needle, PATCH + needle), encoding="utf-8")
    lib = c.CDLL(str(root / "rime.dll"))
    def bind(name, ret, *args):
        f = getattr(lib, "Rime" + name); f.argtypes = args; f.restype = ret; return f
    traits = Traits(c.sizeof(Traits) - 4, str(root / 'data').encode(), tmp.encode(), b'Wenshu Q', b'wenshu', b'1', b'rime.wenshu_q')
    for name in ('Setup', 'Initialize'): bind(name, None, c.POINTER(Traits))(c.byref(traits))
    sid = 0
    try:
        sid = bind("CreateSession", c.c_size_t)()
        assert bind('SelectSchema', c.c_int, c.c_size_t, c.c_char_p)(sid, b'rime_ice')
        bind('SetOption', None, c.c_size_t, c.c_char_p, c.c_int)(sid, b'ascii_mode', 0)
        key = bind("ProcessKey", c.c_int, c.c_size_t, c.c_int, c.c_int)
        for word in ("gei", "nihao", "shu", "jixu"):
            for ch in word:
                key(sid, ord(ch), 0)
                key(sid, ord(ch), 1 << 30)
            print("TYPED=" + word, flush=True)
            key(sid, 0xff1b, 0)
            key(sid, 0xff1b, 1 << 30)
    finally:
        if sid: bind("DestroySession", c.c_int, c.c_size_t)(sid)
        bind("Finalize", None)()

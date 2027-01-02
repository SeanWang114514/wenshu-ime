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
with os.add_dll_directory(str(root)), tempfile.TemporaryDirectory(prefix="wenshu-probe-") as tmp:
    user = pathlib.Path(tmp)
    for name in ('build', 'lua', 'opencc', 'custom_phrase.txt', 'num_phrase.txt', 'vmenu-settings.txt', 'nova-debug.txt', 'nova_lm'):
        p = original / name
        if p.is_dir(): shutil.copytree(p, user / name)
        elif p.is_file(): shutil.copy2(p, user / name)
    lib = c.CDLL(str(root / "rime.dll"))
    def bind(name, ret, *args):
        f = getattr(lib, "Rime" + name); f.argtypes = args; f.restype = ret; return f
    traits = Traits(c.sizeof(Traits) - 4, str(root / 'data').encode(), tmp.encode(), b'Wenshu Probe', b'wenshu', b'1', b'rime.wenshu_probe')
    for name in ('Setup', 'Initialize'): bind(name, None, c.POINTER(Traits))(c.byref(traits))
    sid = 0
    try:
        sid = bind("CreateSession", c.c_size_t)()
        assert sid
        assert bind('SelectSchema', c.c_int, c.c_size_t, c.c_char_p)(sid, b'rime_ice')
        bind('SetOption', None, c.c_size_t, c.c_char_p, c.c_int)(sid, b'ascii_mode', 0)
        key = bind("ProcessKey", c.c_int, c.c_size_t, c.c_int, c.c_int)
        get = bind("GetContext", c.c_int, c.c_size_t, c.POINTER(Context))
        free = bind("FreeContext", None, c.POINTER(Context))
        def tap(ch):
            key(sid, ord(ch), 0)
            key(sid, ord(ch), 1 << 30)
        def dump(tag):
            ctx = Context(); ctx.size = c.sizeof(Context) - 4
            assert get(sid, c.byref(ctx))
            try:
                pre = (ctx.composition.preedit or b'').decode('utf-8', 'replace')
                n = ctx.menu.num_candidates
                rows = []
                if ctx.menu.candidates:
                    for i in range(n):
                        cd = ctx.menu.candidates[i]
                        t = (cd.text or b'').decode('utf-8', 'replace')
                        cm = (cd.comment or b'').decode('utf-8', 'replace')
                        rows.append(t + "|" + cm)
                print(tag + ' PRE=' + repr(pre) + ' N=' + str(n) + ' C=' + repr(rows), flush=True)
            finally:
                free(c.byref(ctx))
        print('=== digit run: 7 x12 ===', flush=True)
        for i in range(12):
            tap('7')
            dump('D7-' + str(i + 1))
        tap(" ")
        dump('after-space')
        print('=== duo repetition ===', flush=True)
        for ch in "nihao":
            tap(ch)
        dump("after-nihao")
        tap(" ")
        dump("after-sel-nihao")
        for r in range(12):
            for ch in "duo":
                tap(ch)
            dump("duo-" + str(r + 1) + "-cands")
            tap(" ")
            dump("duo-" + str(r + 1) + "-committed")
    finally:
        if sid: bind("DestroySession", c.c_int, c.c_size_t)(sid)
        bind("Finalize", None)()
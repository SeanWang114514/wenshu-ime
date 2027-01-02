import ctypes as c, os, pathlib, shutil, sys, tempfile
root = pathlib.Path(os.environ['ProgramFiles']) / 'Wenshu'
original = pathlib.Path(os.environ['APPDATA']) / 'Wenshu'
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
seq = sys.argv[1] if len(sys.argv) > 1 else '13'
with os.add_dll_directory(str(root)), tempfile.TemporaryDirectory(prefix='wenshu-probe-') as tmp:
    user = pathlib.Path(tmp)
    for name in ('build', 'lua', 'opencc', 'cn_dicts', 'custom_phrase.txt', 'num_phrase.txt', 'vmenu-settings.txt', 'rime_ice.custom.yaml', 'user.yaml', 'default.custom.yaml', 'symbols_v.yaml'):
        p = original / name
        if p.is_dir(): shutil.copytree(p, user / name)
        elif p.is_file(): shutil.copy2(p, user / name)
    lib = c.CDLL(str(root / 'rime.dll'))
    def bind(name, ret, *args):
        f = getattr(lib, 'Rime' + name); f.argtypes = args; f.restype = ret; return f
    traits = Traits(c.sizeof(Traits) - 4, str(root / 'data').encode(), tmp.encode(), b'Wenshu Probe', b'wenshu', b'1', b'rime.wenshu_probe')
    for name in ('Setup', 'Initialize'): bind(name, None, c.POINTER(Traits))(c.byref(traits))
    sid = 0
    try:
        sid = bind('CreateSession', c.c_size_t)()
        assert sid
        print('SelectSchema=', bind('SelectSchema', c.c_int, c.c_size_t, c.c_char_p)(sid, b'rime_ice'))
        bind('SetOption', None, c.c_size_t, c.c_char_p, c.c_int)(sid, b'ascii_mode', 0)
        key = bind('ProcessKey', c.c_int, c.c_size_t, c.c_int, c.c_int)
        get = bind('GetContext', c.c_int, c.c_size_t, c.POINTER(Context))
        free = bind('FreeContext', None, c.POINTER(Context))
        class Commit(c.Structure):
            _fields_ = [('size', c.c_int), ('text', c.c_char_p)]
        getc = bind('GetCommit', c.c_int, c.c_size_t, c.POINTER(Commit))
        freec = bind('FreeCommit', c.c_int, c.POINTER(Commit))
        def zhex(s):
            return ' '.join('%04X' % ord(ch) for ch in s)
        def dump(tag):
            ctx = Context(); ctx.size = c.sizeof(Context) - 4
            assert get(sid, c.byref(ctx))
            try:
                pre = (ctx.composition.preedit or b'').decode('utf-8', 'replace')
                n = ctx.menu.num_candidates
                rows = []
                if ctx.menu.candidates:
                    for i in range(min(n, 8)):
                        cd = ctx.menu.candidates[i]
                        t = (cd.text or b'').decode('utf-8', 'replace')
                        cm = (cd.comment or b'').decode('utf-8', 'replace')
                        rows.append(t + '|' + cm)
                cm = Commit(); cm.size = c.sizeof(Commit) - 4
                cmt = ''
                if getc(sid, c.byref(cm)):
                    cmt = (cm.text or b'').decode('utf-8', 'replace')
                    freec(c.byref(cm))
                print(tag + ' PREEDIT=' + repr(pre) + ' HEX=' + zhex(pre) + ' N=' + str(n) + ' CANDS=' + repr(rows) + ' COMMIT=' + repr(cmt), flush=True)
            finally:
                free(c.byref(ctx))
        for ch in seq:
            code = ord(ch) if ch != '\n' else 0xff0d
            ok = key(sid, code, 0)
            key(sid, code, 1 << 30)
            dump('KEY=' + repr(ch) + ' consumed=' + str(ok))
    finally:
        if sid: bind('DestroySession', c.c_int, c.c_size_t)(sid)
        bind('Finalize', None)()
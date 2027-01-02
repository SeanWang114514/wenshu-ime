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
import sys, time, json, hashlib, re
mode = sys.argv[1]
if mode not in ("base", "off", "nova", "norepick", "both_off", "tau02"): raise ValueError(mode)
nova = mode == "nova"
dev = pathlib.Path(__file__).resolve().parent
(dev / "temp").mkdir(exist_ok=True)
if nova: root = dev / "temp" / "nova-1062"
def check(path, digest):
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest: raise ValueError(str(path))
check(root / "rime.dll", "0b97c9f9803154f5586914cc160b20fbc73ccfe3ce26c4c17a0880ffd220922e" if nova else "3dd45ebc78ef941dd2cd408c43d6291c514d1792b1e3fbe62102b18800163185")
words = "ji ge de shi zai zaiyi jixu nihao xiexie kaishi gongzuo shijian shijie youyi yiyi yinhang yinyue chongqing shurufa zhongguoren jintiantianqi mingtianka hui jiangshang yiyang yidian ziji zhongyao shenme women nihaoma woaini woyaoshuru woxiangqubeijing jintiantianqihenhao womenmingtianjian xianxiazai wenjian huifuxiaoxi qingdengyixia xianzaiqushangban shujuku gongzuojihua zheshiyige wenti keshi lianxi jianyi jieshi zhanghao shishi".split()
with os.add_dll_directory(str(root)), tempfile.TemporaryDirectory(prefix="ime-ab-") as tmp:
    user = pathlib.Path(tmp) / ("Nova" if nova else "Wenshu")
    user.mkdir()
    for k in ("APPDATA", "LOCALAPPDATA", "HOME", "USERPROFILE"): os.environ[k] = tmp
    if not tmp.isascii(): raise RuntimeError("Set TEMP and TMP to an ASCII-only path")
    def snapshot():
        h = hashlib.sha256()
        for path in sorted(user.rglob("*")):
            if path.is_file():
                h.update(path.relative_to(user).as_posix().encode()+b"\0")
                h.update(hashlib.sha256(path.read_bytes()).digest())
        return h.hexdigest()
    if nova:
        shutil.copytree(root / "data", user, dirs_exist_ok=True)
    else:
        for sub, patterns in [("build", ["*.yaml", "*.bin"]), ("lua", ["*.lua", "lunar.db"]), ("opencc", ["*.json", "*.ocd2", "emoji.txt", "others.txt"]), ("nova_lm", ["gpt2.gguf", "charmap.tsv", "nova_rare.txt"])]:
            for pat in patterns:
                for file in (original / sub).rglob(pat):
                    dest = user / file.relative_to(original)
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(file, dest)
        cfg = user / "build/rime_ice.schema.yaml"
        line = b'    - "lua_filter@*nova_weight"'
        data = cfg.read_bytes()
        if data.count(line) != 1: raise ValueError("unexpected schema")
        if mode in ("off", "both_off"): data = data.replace(line, b"")
        if mode in ("norepick", "both_off"):
            if data.count(b"  repick: true") != 1: raise ValueError("unexpected repick field")
            data = data.replace(b"  repick: true", b"  repick: false")
        if mode == "tau02":
            if data.count(b"  repick_tau: 1.01") != 1: raise ValueError("unexpected threshold")
            data = data.replace(b"  repick_tau: 1.01", b"  repick_tau: 0.2")
    fingerprint = snapshot()
    if not nova and mode != "base": cfg.write_bytes(data)
    model = user / "nova_lm"
    check(model / "gpt2.gguf", "b72e0c8728e05454677373c700aba7860c8595c589d73b39683e3de2671708e3")
    check(model / "charmap.tsv", "dd2acac0bbf15361653be94d6fe74736f38ed365702b1d7b799167b3366e77a6")
    lib = c.CDLL(str(root / "rime.dll"))
    def bind(name, ret, *args):
        f = getattr(lib, "Rime" + name); f.argtypes = args; f.restype = ret; return f
    traits = Traits(c.sizeof(Traits) - 4, str(user if nova else root / 'data').encode(), str(user).encode(), b'Wenshu Probe', b'wenshu', b'1', b'rime.wenshu_probe')
    for name in ('Setup', 'Initialize'): bind(name, None, c.POINTER(Traits))(c.byref(traits))
    sid_t = c.c_size_t
    begin = bind("CreateSession", sid_t)
    end = bind("DestroySession", c.c_int, sid_t)
    select = bind("SelectSchema", c.c_int, sid_t, c.c_char_p)
    option = bind("SetOption", None, sid_t, c.c_char_p, c.c_int)
    get_option = bind("GetOption", c.c_int, sid_t, c.c_char_p)
    key = bind("ProcessKey", c.c_int, sid_t, c.c_int, c.c_int)
    get = bind("GetContext", c.c_int, sid_t, c.POINTER(Context))
    free = bind("FreeContext", c.c_int, c.POINTER(Context))
    prop = bind("GetProperty", c.c_int, sid_t, c.c_char_p, c.c_char_p, c.c_size_t)
    def run(word):
        sid = begin()
        if not sid: raise RuntimeError("no session")
        try:
            if not select(sid, b"nova" if nova else b"rime_ice"): raise RuntimeError("schema")
            option(sid, b"ascii_mode", 0)
            if nova:
                option(sid, b"zrm", 0)
                option(sid, b"quanpin", 1)
                if not get_option(sid, b"quanpin"): raise RuntimeError("quanpin not set")
            if get_option(sid, b"ascii_mode"): raise RuntimeError("not in Chinese mode")
            for ch in word:
                if not key(sid, ord(ch), 0): raise RuntimeError("unhandled: " + word)
                key(sid, ord(ch), 1 << 30)
            ctx = Context(); ctx.size = c.sizeof(Context) - 4
            if not get(sid, c.byref(ctx)): raise RuntimeError(word)
            try:
                choices = [ctx.menu.candidates[i].text.decode() for i in range(min(5, ctx.menu.num_candidates))]
                def read_prop(name):
                    buf = c.create_string_buffer(4096)
                    if not prop(sid, name, buf, len(buf)): return None
                    return buf.value.decode("utf-8", "replace")
                preedit = (ctx.composition.preedit or b"").decode()
                if re.sub("[^a-z]", "", preedit) != word: raise RuntimeError((word, preedit))
                return dict(input=word, top=choices, preedit=preedit, ready=read_prop(b"nova_lm_ready"), before=read_prop(b"nova_bridge/top"), tree_size=len(read_prop(b"nova_tree") or ""), history=read_prop(b"nova_lm_history"))
            finally: free(c.byref(ctx))
        finally: end(sid)
    try:
        run("nihao")
        deadline = time.monotonic()+5
        while run("jintiantianqihenhao")["ready"] != "1" and time.monotonic()<deadline: time.sleep(0.1)
        if run("nihao")["ready"] != "1": raise RuntimeError("model readiness missing")
        rows = [run(w) for w in words]
        if not all(r["ready"] == "1" and r["top"] for r in rows): raise RuntimeError("invalid replay")
        dest = dev / "temp" / (mode+"-checked.json")
        dest.write_text(json.dumps(dict(mode=mode, snapshot=fingerprint, rows=rows), ensure_ascii=False, indent=2), encoding="utf-8")
        print(mode, len(rows), "validated", fingerprint[:12], flush=True)
    finally: bind("Finalize", None)()

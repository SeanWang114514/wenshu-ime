"""Context replay probe for the short-word re-pick protection investigation.

Usage (from the project root, PowerShell):
    python dev/context_replay.py <mode> <cases.json> <out-name>

Modes patch only the temporary copy of build/rime_ice.schema.yaml:
    asis         current deployed files, no change
    nopred       prediction/enabled: false
    legacy       prediction/enabled: false + nova_weight/guard_only: false
    legacy_pred  nova_weight/guard_only: false only
    norepick     nova_lm/repick: false only

Each case: {"id": str, "context": [[pinyin, want_or_null], ...], "input": str}
Context chunks are committed for real (candidate selection in the same Rime
session) before the target input is typed, so both the C++ history_ and Lua
ctx.commit_history carry the committed text.
"""
import ctypes as c, os, pathlib, shutil, sys, tempfile
import time, json, hashlib, re, datetime

root = pathlib.Path(os.environ["ProgramFiles"]) / "Wenshu"
original = pathlib.Path(os.environ["APPDATA"]) / "Wenshu"
dev = pathlib.Path(__file__).resolve().parent

mode = sys.argv[1]
spec_path = pathlib.Path(sys.argv[2])
out_name = sys.argv[3] if len(sys.argv) > 3 else ("ctx-" + mode + ".json")
cases = json.loads(spec_path.read_text(encoding="utf-8"))["cases"]

if mode not in ("asis", "nopred", "legacy", "legacy_pred", "norepick"):
    raise ValueError(mode)


class Traits(c.Structure):
    _fields_ = [('size', c.c_int), *[(x, c.c_char_p) for x in
                                     ('shared', 'user', 'name', 'code', 'version', 'app')]]


class Composition(c.Structure):
    _fields_ = [('length', c.c_int), ('cursor_pos', c.c_int), ('sel_start', c.c_int),
                ('sel_end', c.c_int), ('preedit', c.c_char_p)]


class Candidate(c.Structure):
    _fields_ = [('text', c.c_char_p), ('comment', c.c_char_p), ('reserved', c.c_void_p)]


class Menu(c.Structure):
    _fields_ = [('page_size', c.c_int), ('page_no', c.c_int), ('last', c.c_int),
                ('highlighted', c.c_int), ('num_candidates', c.c_int),
                ('candidates', c.POINTER(Candidate)), ('select_keys', c.c_char_p)]


class Context(c.Structure):
    _fields_ = [('size', c.c_int), ('composition', Composition), ('menu', Menu),
                ('preview', c.c_char_p), ('select_labels', c.POINTER(c.c_char_p))]


# RimeCommit layout in this rime.dll (confirmed by objdump of RimeGetCommit /
# RimeFreeCommit): int32 at +0 (cleared region size), char* text at +8.
class Commit(c.Structure):
    _fields_ = [('length', c.c_int), ('pad', c.c_int), ('text', c.c_void_p)]


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check(path, digest):
    if sha256(path) != digest:
        raise ValueError("hash mismatch: " + str(path))


def patch_schema(data):
    edits = []
    def swap(old, new, label):
        nonlocal data
        for o, n in ((old, new), (old.replace(b"\n", b"\r\n"), new.replace(b"\n", b"\r\n"))):
            if data.count(o) == 1:
                data = data.replace(o, n)
                edits.append(label)
                return
        raise ValueError("unexpected block: " + label)
    if mode in ("nopred", "legacy"):
        swap(b"prediction:\n  enabled: true\n", b"prediction:\n  enabled: false\n",
             "prediction.enabled=false")
    if mode in ("legacy", "legacy_pred"):
        swap(b"  guard_only: true\n", b"  guard_only: false\n",
             "nova_weight.guard_only=false")
    if mode == "norepick":
        swap(b"\n  repick: true\n", b"\n  repick: false\n", "nova_lm.repick=false")
    return data, edits


with os.add_dll_directory(str(root)), tempfile.TemporaryDirectory(prefix="ime-ctx-") as tmp:
    user = pathlib.Path(tmp) / "Wenshu"
    user.mkdir()
    for k in ("APPDATA", "LOCALAPPDATA", "HOME", "USERPROFILE"):
        os.environ[k] = tmp
    if not tmp.isascii():
        raise RuntimeError("Set TEMP and TMP to an ASCII-only path")

    def snapshot():
        h = hashlib.sha256()
        for path in sorted(user.rglob("*")):
            if path.is_file():
                h.update(path.relative_to(user).as_posix().encode() + b"\0")
                h.update(hashlib.sha256(path.read_bytes()).digest())
        return h.hexdigest()

    groups = [
        ("build", ["*.yaml", "*.bin"]),
        ("lua", ["*.lua", "lunar.db", "wenshu_neural.dll"]),
        ("opencc", ["*.json", "*.ocd2", "emoji.txt", "others.txt"]),
        ("nova_lm", ["gpt2.gguf", "charmap.tsv", "nova_rare.txt"]),
        ("neural", ["sentence-model.safetensors"]),
    ]
    for sub, patterns in groups:
        for pat in patterns:
            for file in (original / sub).rglob(pat):
                dest = user / file.relative_to(original)
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(file, dest)

    cfg = user / "build/rime_ice.schema.yaml"
    orig_cfg = cfg.read_bytes()
    new_cfg, edits = patch_schema(orig_cfg)
    fingerprint = snapshot()
    if new_cfg != orig_cfg:
        cfg.write_bytes(new_cfg)
    baseline_files = {p.relative_to(user).as_posix() for p in user.rglob("*") if p.is_file()}

    def reset_user_state():
        # Commits persist learnable state (nova_lm/user_freq.txt and possibly
        # rime userdb files) in the isolated user dir. Drop anything created
        # after the copy so each case starts from the same clean baseline.
        removed = []
        for path in sorted(user.rglob("*"), key=lambda x: len(x.parts), reverse=True):
            if path.is_file():
                rel = path.relative_to(user).as_posix()
                if rel not in baseline_files:
                    try:
                        path.unlink()
                        removed.append(rel)
                    except PermissionError:
                        pass
            elif path.is_dir():
                try:
                    if not any(path.iterdir()):
                        path.rmdir()
                except OSError:
                    pass
        return removed

    reset_user_state()

    check(root / "rime.dll", "3dd45ebc78ef941dd2cd408c43d6291c514d1792b1e3fbe62102b18800163185")
    check(user / "nova_lm/gpt2.gguf", "b72e0c8728e05454677373c700aba7860c8595c589d73b39683e3de2671708e3")
    check(user / "nova_lm/charmap.tsv", "dd2acac0bbf15361653be94d6fe74736f38ed365702b1d7b799167b3366e77a6")
    check(user / "lua/wenshu_neural.dll", "9bd8fabe90e2f3992b2b6a82825df1ffb40e2d0370a0aa5a9a4dd1f92e480959")
    check(user / "neural/sentence-model.safetensors", "6582643f0aa6f28d07717d752b20adf09f92ae240c6813bc48e35c016df64dfe")

    env_hashes = {
        "rime.dll": sha256(root / "rime.dll"),
        "build/rime_ice.schema.yaml (deployed)": hashlib.sha256(orig_cfg).hexdigest(),
        "lua/nova_weight.lua": sha256(user / "lua/nova_weight.lua"),
        "lua/nova_context.lua": sha256(user / "lua/nova_context.lua"),
        "lua/prediction_filter.lua": sha256(user / "lua/prediction_filter.lua"),
        "lua/prediction_capture.lua": sha256(user / "lua/prediction_capture.lua"),
        "lua/nova_bridge.lua": sha256(user / "lua/nova_bridge.lua"),
        "lua/wenshu_neural.dll": sha256(user / "lua/wenshu_neural.dll"),
        "neural/sentence-model.safetensors": sha256(user / "neural/sentence-model.safetensors"),
    }

    lib = c.CDLL(str(root / "rime.dll"))

    def bind(name, ret, *args):
        f = getattr(lib, "Rime" + name)
        f.argtypes = args
        f.restype = ret
        return f

    traits = Traits(c.sizeof(Traits) - 4, str(root / "data").encode(), str(user).encode(),
                    b"Wenshu Context Probe", b"wenshu", b"1", b"rime.wenshu_ctxprobe")
    for name in ("Setup", "Initialize"):
        bind(name, None, c.POINTER(Traits))(c.byref(traits))
    sid_t = c.c_size_t
    begin = bind("CreateSession", sid_t)
    end = bind("DestroySession", c.c_int, sid_t)
    select = bind("SelectSchema", c.c_int, sid_t, c.c_char_p)
    option = bind("SetOption", None, sid_t, c.c_char_p, c.c_int)
    get_option = bind("GetOption", c.c_int, sid_t, c.c_char_p)
    key = bind("ProcessKey", c.c_int, sid_t, c.c_int, c.c_int)
    get = bind("GetContext", c.c_int, sid_t, c.POINTER(Context))
    free = bind("FreeContext", None, c.POINTER(Context))
    prop = bind("GetProperty", c.c_int, sid_t, c.c_char_p, c.c_char_p, c.c_size_t)
    get_commit = bind("GetCommit", c.c_int, sid_t, c.POINTER(Commit))
    free_commit = bind("FreeCommit", None, c.POINTER(Commit))
    pick_cand = bind("SelectCandidate", c.c_int, sid_t, c.c_size_t)

    def new_session():
        sid = begin()
        if not sid:
            raise RuntimeError("no session")
        if not select(sid, b"rime_ice"):
            end(sid)
            raise RuntimeError("schema")
        option(sid, b"ascii_mode", 0)
        if get_option(sid, b"ascii_mode"):
            end(sid)
            raise RuntimeError("not in Chinese mode")
        return sid

    def read_ctx(sid):
        ctx = Context()
        ctx.size = c.sizeof(Context) - 4
        if not get(sid, c.byref(ctx)):
            raise RuntimeError("GetContext failed")
        try:
            n = ctx.menu.num_candidates
            cands = [ctx.menu.candidates[i].text.decode() for i in range(min(48, n))]
            preedit = (ctx.composition.preedit or b"").decode()
            return preedit, cands, n
        finally:
            free(c.byref(ctx))

    def read_prop(sid, name):
        buf = c.create_string_buffer(4096)
        if not prop(sid, name.encode(), buf, len(buf)):
            return None
        return buf.value.decode("utf-8", "replace")

    def type_seq(sid, word):
        for ch in word:
            if not key(sid, ord(ch), 0):
                raise RuntimeError("unhandled key: " + word)
            key(sid, ord(ch), 1 << 30)

    def take_commit(sid):
        commit = Commit()
        r = get_commit(sid, c.byref(commit))
        if not r or not commit.text:
            return None
        text = c.string_at(commit.text).decode("utf-8", "replace")
        free_commit(c.byref(commit))
        return text

    def select_index(sid, idx):
        # index 0: space commits the highlighted candidate; others: RimeSelectCandidate
        text = None
        if idx == 0:
            key(sid, 32, 0)
            text = take_commit(sid)
            key(sid, 32, 1 << 30)
        else:
            pick_cand(sid, idx)
            text = take_commit(sid)
        return text

    PROPS = [
        "nova_lm_ready", "nova_bridge/top", "nova_bridge/input", "nova_context/text",
        "nova_lm_history", "prediction/captured", "prediction/baseline_text",
        "prediction/baseline_quality", "prediction/baseline_type", "prediction/baseline_raw",
        "prediction/pre_native_top", "prediction/nova_text", "prediction/top",
        "prediction/source", "prediction/status", "prediction/guard_reverted",
        "nova_weight/guard_reverted", "nova_weight/rewritten", "nova_weight/text",
        "nova_weight/input", "nova_weight/ctx", "prediction/guard_status",
        "nova_pins", "nova_sel",
    ]

    def run_target(sid, case):
        chunks = []
        for pinyin, want in case.get("context", []):
            type_seq(sid, pinyin)
            preedit, cands, n = read_ctx(sid)
            if re.sub("[^a-z]", "", preedit) != pinyin:
                raise RuntimeError(("context preedit mismatch", pinyin, preedit))
            if want is None:
                idx = 0
            else:
                if want not in cands:
                    raise RuntimeError(("context text not in candidates", pinyin, want, cands[:12]))
                idx = cands.index(want)
            got = select_index(sid, idx)
            chunks.append({"pinyin": pinyin, "want": want, "index": idx,
                           "candidates": cands[:8],
                           "commit": got})
            if got is None:
                raise RuntimeError(("context chunk produced no commit", pinyin, want, idx))
            pre2, cands2, _ = read_ctx(sid)
            if pre2 != "":
                raise RuntimeError(("composition not empty after context commit", pre2))

        word = case["input"]
        type_seq(sid, word)
        preedit, cands, n = read_ctx(sid)
        if re.sub("[^a-z]", "", preedit) != word:
            raise RuntimeError(("preedit mismatch", word, preedit))
        props = {name: read_prop(sid, name) for name in PROPS}
        row = {
            "id": case["id"], "mode": mode, "input": word,
            "context_chunks": chunks,
            "context_actual": "".join((ch["commit"] or "") for ch in chunks),
            "preedit": preedit, "num_candidates": n,
            "top": cands[:8], "props": props,
        }
        committed = select_index(sid, 0)
        row["committed"] = committed
        row["top_text_matches_commit"] = (committed == (cands[0] if cands else None))
        return row

    out_rows = []
    try:
        probe = new_session()
        try:
            type_seq(probe, "nihao")
            read_ctx(probe)
        finally:
            end(probe)
        deadline = time.monotonic() + 10
        while True:
            probe = new_session()
            try:
                type_seq(probe, "jintiantianqihenhao")
                read_ctx(probe)
                ready = read_prop(probe, "nova_lm_ready")
            finally:
                end(probe)
            if ready == "1":
                break
            if time.monotonic() > deadline:
                raise RuntimeError("model readiness missing")
            time.sleep(0.1)

        for case in cases:
            sid = new_session()
            try:
                row = run_target(sid, case)
            finally:
                end(sid)
            row["state_after_case_removed"] = reset_user_state()
            out_rows.append(row)
            print(case["id"], "ok", flush=True)
    finally:
        bind("Finalize", None)()

    doc = {
        "mode": mode,
        "edits": edits,
        "created": datetime.datetime.now().isoformat(timespec="seconds"),
        "snapshot_pre_edit": fingerprint,
        "env_hashes": env_hashes,
        "cases": out_rows,
    }
    dest = dev / "temp" / out_name
    dest.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding="utf-8")
    print(mode, len(out_rows), "cases written", str(dest), flush=True)

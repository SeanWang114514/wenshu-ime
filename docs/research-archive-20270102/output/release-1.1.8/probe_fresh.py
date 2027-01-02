import ctypes
import json
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path


class Traits(ctypes.Structure):
    _fields_ = [
        ("size", ctypes.c_int),
        ("shared", ctypes.c_char_p),
        ("user", ctypes.c_char_p),
        ("name", ctypes.c_char_p),
        ("code", ctypes.c_char_p),
        ("version", ctypes.c_char_p),
        ("app", ctypes.c_char_p),
        ("modules", ctypes.c_void_p),
        ("level", ctypes.c_int),
        ("log", ctypes.c_char_p),
        ("prebuilt", ctypes.c_char_p),
        ("staging", ctypes.c_char_p),
    ]


class Composition(ctypes.Structure):
    _fields_ = [
        ("length", ctypes.c_int),
        ("cursor_pos", ctypes.c_int),
        ("sel_start", ctypes.c_int),
        ("sel_end", ctypes.c_int),
        ("preedit", ctypes.c_char_p),
    ]


class Candidate(ctypes.Structure):
    _fields_ = [
        ("text", ctypes.c_char_p),
        ("comment", ctypes.c_char_p),
        ("reserved", ctypes.c_void_p),
    ]


class Menu(ctypes.Structure):
    _fields_ = [
        ("page_size", ctypes.c_int),
        ("page_no", ctypes.c_int),
        ("is_last_page", ctypes.c_int),
        ("highlighted_candidate_index", ctypes.c_int),
        ("num_candidates", ctypes.c_int),
        ("candidates", ctypes.POINTER(Candidate)),
        ("select_keys", ctypes.c_char_p),
    ]


class Context(ctypes.Structure):
    _fields_ = [
        ("data_size", ctypes.c_int),
        ("composition", Composition),
        ("menu", Menu),
        ("commit_text_preview", ctypes.c_char_p),
        ("select_labels", ctypes.c_void_p),
    ]


def bind(lib, name, result, *args):
    fn = getattr(lib, "Rime" + name)
    fn.restype = result
    fn.argtypes = args
    return fn


def run(stage, root_kind, layout="legacy", repo_lua=False):
    stage = Path(stage).resolve()
    dll = stage / "bin" / "rime.dll"
    temp = Path(tempfile.mkdtemp(prefix="wenshu-release-probe-"))
    shared = temp / "shared"
    parent = temp / "文枢用户 目录" if root_kind == "unicode" else temp / "wenshu-user"
    parent.mkdir(parents=True)
    user = parent / "user"
    shutil.copytree(stage / "shared", shared)
    shutil.copytree(stage / "user", user)
    if layout == "shared-models":
        for area, names in (
            ("nova_lm", ("gpt2.gguf", "charmap.tsv", "nova_rare.txt", "nova_lexicon.txt")),
            ("neural", ("sentence-model.safetensors", "sentence-model-desktop.safetensors",
                        "MSIME-WINDOWS-LICENSE.txt")),
        ):
            (shared / area).mkdir(parents=True, exist_ok=True)
            for name in names:
                source = user / area / name
                if source.exists():
                    shutil.move(str(source), str(shared / area / name))
    if repo_lua:
        repo = Path(r"D:\VibeCoding\wenshu-ime\rime-sandbox\lua")
        for name in ("composition_context.lua", "nova_bridge.lua", "nova_context.lua",
                     "prediction_filter.lua"):
            shutil.copyfile(repo / name, user / "lua" / name)
    print("stage", stage, flush=True)
    print("shared", shared, flush=True)
    print("user", user, flush=True)

    lib = ctypes.CDLL(str(dll))
    setup = bind(lib, "Setup", None, ctypes.POINTER(Traits))
    deployer = bind(lib, "DeployerInitialize", None, ctypes.POINTER(Traits))
    deploy_config = bind(lib, "DeployConfigFile", ctypes.c_int, ctypes.c_char_p, ctypes.c_char_p)
    deploy_schema = bind(lib, "DeploySchema", ctypes.c_int, ctypes.c_char_p)
    initialize = bind(lib, "Initialize", None, ctypes.POINTER(Traits))
    finalize = bind(lib, "Finalize", None)
    create = bind(lib, "CreateSession", ctypes.c_size_t)
    destroy = bind(lib, "DestroySession", ctypes.c_int, ctypes.c_size_t)
    select = bind(lib, "SelectSchema", ctypes.c_int, ctypes.c_size_t, ctypes.c_char_p)
    current = bind(lib, "GetCurrentSchema", ctypes.c_int, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t)
    process = bind(lib, "ProcessKey", ctypes.c_int, ctypes.c_size_t, ctypes.c_int, ctypes.c_int)
    prop = bind(lib, "GetProperty", ctypes.c_int, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_size_t)
    get_context = bind(lib, "GetContext", ctypes.c_int, ctypes.c_size_t, ctypes.POINTER(Context))
    free_context = bind(lib, "FreeContext", ctypes.c_int, ctypes.POINTER(Context))

    traits = Traits(
        ctypes.sizeof(Traits) - ctypes.sizeof(ctypes.c_int),
        str(shared).encode("utf-8"),
        str(user).encode("utf-8"),
        b"Wenshu",
        b"wenshu",
        b"1.1.7",
        b"rime.releaseprobe",
        None,
        3,
        str(user / "logs").encode("utf-8"),
        b"",
        str(user / "build").encode("utf-8"),
    )
    setup(ctypes.byref(traits))
    deployer(ctypes.byref(traits))
    result = {
        "stage": str(stage),
        "root_kind": root_kind,
        "profile": str(user),
        "deploy": {},
    }
    result["deploy"]["default"] = bool(deploy_config(b"default.yaml", b"config_version"))
    result["deploy"]["rime_ice"] = bool(deploy_schema(str(user / "rime_ice.schema.yaml").encode("utf-8")))
    result["deploy"]["melt_eng"] = bool(deploy_schema(str(user / "melt_eng.schema.yaml").encode("utf-8")))
    initialize(ctypes.byref(traits))
    session = create()
    schema_buf = ctypes.create_string_buffer(256)

    def current_schema():
        current(session, schema_buf, ctypes.sizeof(schema_buf))
        return schema_buf.value.decode("utf-8", "replace")

    result["default_schema"] = current_schema()
    result["select_rime_ice"] = bool(select(session, b"rime_ice"))
    result["selected_schema"] = current_schema()

    def property_value(name):
        buf = ctypes.create_string_buffer(4096)
        if not prop(session, name.encode("utf-8"), buf, ctypes.sizeof(buf)):
            return ""
        return buf.value.decode("utf-8", "replace")

    input_text = sys.argv[5] if len(sys.argv) > 5 else "you"
    for ch in input_text:
        process(session, ord(ch), 0)
        process(session, ord(ch), 1 << 30)
    result["initial"] = {
        key: property_value(key)
        for key in ("nova_context/text", "nova_lm_ready", "nova_lm", "prediction/status", "prediction/source")
    }
    waited = 0
    for waited in range(1, 41):
        if property_value("nova_lm_ready") == "1":
            break
        time.sleep(1)
    context = Context()
    context.data_size = ctypes.sizeof(Context) - ctypes.sizeof(ctypes.c_int)
    get_context(session, ctypes.byref(context))
    candidates = []
    if context.menu.candidates:
        for index in range(context.menu.num_candidates):
            candidates.append(context.menu.candidates[index].text.decode("utf-8", "replace"))
    free_context(ctypes.byref(context))
    result["waited"] = waited
    result["properties"] = {
        key: property_value(key)
        for key in (
            "nova_context/text",
            "nova_lm_ready",
            "nova_lm",
            "prediction/status",
            "prediction/source",
            "prediction/top",
        )
    }
    result["candidates"] = candidates[:12]
    destroy(session)
    finalize()
    print(json.dumps(result, ensure_ascii=False, indent=2), flush=True)
    return result


if __name__ == "__main__":
    run(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "legacy",
        len(sys.argv) > 4 and sys.argv[4] == "repo-lua")

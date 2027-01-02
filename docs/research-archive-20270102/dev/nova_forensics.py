"""Read-only forensic replay against a copied Wenshu profile.

Usage:
  python dev/nova_forensics.py --input xianggefangan [--with-userdb] [--label tag]

The live profile is copied to an ASCII temp directory. Lua instrumentation is
injected only into that copy; production files are not modified.
"""
import argparse
import ctypes
import os
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPO = Path(r"D:\VibeCoding\wenshu-ime")
sys.path.insert(0, str(REPO / "tests"))
from test_engine_context import Engine  # noqa: E402

DLL = Path(r"C:\Program Files\Wenshu\rime.dll")
LIVE = Path(os.environ["APPDATA"]) / "Wenshu"


def patch_lua(path: Path, replacements: list[tuple[str, str]]) -> None:
    text = path.read_text(encoding="utf-8")
    for old, new in replacements:
        if old not in text:
            raise RuntimeError(f"patch anchor missing in {path.name}: {old[:60]!r}")
        text = text.replace(old, new, 1)
    path.write_text(text, encoding="utf-8")


def cands_lua(items: str) -> str:
    return (
        'local function cf(c,k) local ok,v=pcall(function() return c[k] end) '
        'if ok and v ~= nil then return tostring(v) end return "" end\n'
        'for i,c in ipairs(' + items + ') do '
        'f:write(string.format("  [%d] text=%s type=%s q=%s start=%s end=%s comment=%s\\n",'
        'i,cf(c,"text"),cf(c,"type"),cf(c,"quality"),cf(c,"start"),cf(c,"_end"),cf(c,"comment"))) end\n'
    )


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--input", default="xianggefangan")
    ap.add_argument("--context", default="", help="pinyin[:want],... committed before target")
    ap.add_argument("--no-user-freq", action="store_true")
    ap.add_argument("--words-log", action="store_true")
    ap.add_argument("--with-userdb", action="store_true")
    ap.add_argument("--label", default="")
    args = ap.parse_args()
    temp_root = Path(tempfile.mkdtemp(prefix="nova-forensics-"))
    if not str(temp_root).isascii():
        raise RuntimeError("temp path must be ASCII")
    profile = temp_root / "Wenshu"
    ignore = None if args.with_userdb else shutil.ignore_patterns("*.userdb")
    if args.with_userdb:
        profile.mkdir()
        skipped = []
        for root, dirs, files in os.walk(LIVE):
            rel = Path(root).relative_to(LIVE)
            (profile / rel).mkdir(parents=True, exist_ok=True)
            for name in files:
                src = Path(root) / name
                dst = profile / rel / name
                try:
                    shutil.copy2(src, dst)
                except PermissionError:
                    skipped.append(str(src))
        if skipped:
            print("SKIPPED_LOCKED", len(skipped), skipped[:8])
    else:
        shutil.copytree(LIVE, profile, ignore=ignore)
    if args.no_user_freq:
        uf = profile / "nova_lm" / "user_freq.txt"
        if uf.exists():
            uf.unlink()
    for rel in (
        "forensics.log", "nova_context.log", "nova_weight.log",
        "nova_lm/status.log", "nova_lm/bridge.log", "quality-probe.log",
        "vmenu-debug.log", "num-live.log", "stack-watchdog.log", "vmenu-uppage.log",
    ):
        p = profile / rel
        if p.exists():
            p.unlink()
    for src in (REPO / "rime-sandbox" / "lua").glob("*.lua"):
        shutil.copy2(src, profile / "lua" / src.name)

    if args.words_log:
        words_path = str(temp_root / "words.log").replace("\\", "/")
        nb = profile / "lua" / "nova_bridge.lua"
        nb_text = nb.read_text(encoding="utf-8")
        w_anchor = "      local cand = nxt(this)\n"
        w_inject = (
            "      local cand = nxt(this)\n"
            "      if cand and (key:find(\"xiang\", 1, true) or key:find(\"xian\", 1, true)) then\n"
            "        local f = io.open(" + json_quote(words_path) + ", \"a\")\n"
            "        if f then f:write(string.format(\"WORDS key=%s text=%s type=%s q=%s comment=%s preedit=%s\\n\", "
            "key, tostring(cand.text), tostring(cand.type), tostring(cand.quality), "
            "tostring(cand.comment), tostring(cand.preedit))) f:close() end\n"
            "      end\n"
        )
        if w_anchor not in nb_text:
            raise RuntimeError("WORDS anchor missing")
        nb.write_text(nb_text.replace(w_anchor, w_inject, 1), encoding="utf-8")

    # Insert a read-only diagnostic filter immediately before the C++ Nova filter.
    eng_debug = profile / "lua" / "zz_forensic_pre.lua"
    eng_debug.write_text(
        'local M={}\nfunction M.func(input,env)\n'
        'local f=io.open(' + json_quote(str(temp_root / "forensics_pre.log").replace("\\", "/")) + ',"a")\n'
        'if f then f:write("PRE raw="..tostring(env.engine.context.input).."\\n") end\n'
        'for cand in input:iter() do\n'
        ' if f then f:write(string.format("  text=%s type=%s q=%s start=%s end=%s comment=%s\\n",'
        'tostring(cand.text),tostring(cand.type),tostring(cand.quality),tostring(cand.start),'
        'tostring(cand._end),tostring(cand.comment))) end\n'
        ' yield(cand)\nend\nif f then f:close() end\nend\nreturn M\n',
        encoding="utf-8",
    )
    schema_path = profile / "build" / "rime_ice.schema.yaml"
    schema_text = schema_path.read_text(encoding="utf-8")
    old = '    - "lua_filter@*prediction_capture"'
    if old not in schema_text:
        raise RuntimeError("schema prediction_capture anchor missing")
    schema_path.write_text(
        schema_text.replace(old, old + '\n    - "lua_filter@*zz_forensic_pre"', 1),
        encoding="utf-8",
    )

    pf = profile / "lua" / "prediction_filter.lua"
    pf_text = pf.read_text(encoding="utf-8")
    anchor = "  if #prefix == 0 then\n"
    inject = (
        '  do local f=io.open(user_dir().."/forensics.log","a")\n'
        '    if f then f:write("PF raw="..tostring(raw).." baseline="..get(ctx,"prediction/baseline_text")'
        '.." baseline_type="..get(ctx,"prediction/baseline_type").." pre="..get(ctx,"prediction/pre_native_top")'
        '.." nova="..get(ctx,"prediction/nova_text").." source="..get(ctx,"prediction/source")'
        '.." status="..get(ctx,"prediction/status").."\\n")\n'
        + cands_lua("prefix") +
        '    f:close() end end\n'
    )
    pf.write_text(pf_text.replace(anchor, inject + anchor, 1), encoding="utf-8")
    anchor2 = "  -- 必须在 yield 之前发布：下游 badge 会在拿到候选时立即读这些属性。\n"
    inject2 = (
        '  do local f=io.open(user_dir().."/forensics.log","a")\n'
        '    if f then f:write("PF_OUT ok="..tostring(ok).." status="..tostring(status).." source="..tostring(source)'
        '.." top="..tostring(top).." nova="..tostring(nova_text).."\\n")\n'
        + cands_lua("out") +
        '    f:close() end end\n'
    )
    if anchor2 not in pf_text:
        raise RuntimeError("PF_OUT anchor missing")
    # re-read because first replacement already wrote
    pf_text2 = pf.read_text(encoding="utf-8")
    pf.write_text(pf_text2.replace(anchor2, inject2 + anchor2, 1), encoding="utf-8")

    nw = profile / "lua" / "nova_weight.lua"
    nw_text = nw.read_text(encoding="utf-8")
    forensics_env = str(temp_root / "forensics_nw.log").replace("\\", "/")
    nw_anchor = "  if #list > 0 then\n"
    nw_inject = (
        '  if #list > 0 then\n'
        '    do local f=io.open(' + json_quote(forensics_env) + ',"a")\n'
        '      if f then f:write("NW raw="..tostring(raw).." pre="..tostring(pre).." baseline="..tostring(prop_str(ctx,"prediction/baseline_text"))'
        '.." nova_top="..tostring(prop_str(ctx,"prediction/nova_text")).."\\n")\n'
        + cands_lua("list") +
        '      f:close() end end\n'
    )
    if nw_anchor not in nw_text:
        raise RuntimeError("NW anchor missing")
    nw.write_text(nw_text.replace(nw_anchor, nw_inject, 1), encoding="utf-8")

    badge = profile / "lua" / "nova_badge.lua"
    badge_text = badge.read_text(encoding="utf-8")
    b_anchor = "  local marked = false\n"
    b_inject = (
        '  local marked = false\n'
        '  do local f=io.open(' + json_quote(forensics_env) + ',"a")\n'
        '    if f then f:write("BADGE raw="..tostring(raw).." pred_status="..tostring(pred_status)'
        '.." pre="..tostring(pre).." first="..tostring(first_text).." rewritten="..tostring(rewritten).."\\n")\n'
        + cands_lua("list") +
        '    f:close() end end\n'
    )
    if b_anchor not in badge_text:
        raise RuntimeError("BADGE anchor missing")
    badge.write_text(badge_text.replace(b_anchor, b_inject, 1), encoding="utf-8")

    eng = Engine(str(DLL), str(profile))
    try:
        eng.open()
        eng.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
            eng.sid, b"ascii_mode", 0
        )
        context_done = []
        if args.context:
            for chunk in args.context.split(","):
                py, _, want = chunk.partition(":")
                py, want = py.strip(), want.strip()
                if not py:
                    continue
                eng.keys(py)
                cands = eng.candidates()
                if want:
                    if want not in cands:
                        raise RuntimeError(f"context want missing: {py} want={want} got={cands[:8]}")
                    idx = cands.index(want)
                else:
                    idx = 0
                eng.select(idx)
                got = eng.take_commit()
                if want and got != want:
                    raise RuntimeError(f"context commit mismatch: {py} want={want} got={got}")
                context_done.append({"pinyin": py, "want": want, "index": idx, "commit": got})
        for ch in args.input:
            eng.fn("process_key", ctypes.c_int, [ctypes.c_uint64, ctypes.c_int, ctypes.c_int])(
                eng.sid, ord(ch), 0
            )
        import time
        deadline = time.monotonic() + 8
        while eng.prop("nova_lm_ready") != "1" and time.monotonic() < deadline:
            time.sleep(0.1)
        print(f"TEMP={temp_root}")
        print(f"LABEL={args.label or '-'} INPUT={args.input} WITH_USERDB={args.with_userdb}")
        if context_done:
            print("CONTEXT", context_done)
        print("NOVA_LM", eng.prop("nova_lm"))
        print("PROPS", {k: eng.prop(k) for k in (
            "prediction/source", "prediction/status", "prediction/top",
            "prediction/nova_text", "prediction/baseline_text",
            "prediction/pre_native_top", "nova_lm_ready", "nova_bridge/top",
            "nova_context/text", "prediction/guard_reverted",
            "prediction/guard_status", "nova_weight/guard_reverted",
        )})
        print("CANDS", eng.candidates()[:12])
    finally:
        eng.finish()
    return 0


def json_quote(s: str) -> str:
    import json
    return json.dumps(s)


if __name__ == "__main__":
    raise SystemExit(main())

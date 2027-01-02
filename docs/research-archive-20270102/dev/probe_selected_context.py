import argparse
import ctypes
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(r"D:\VibeCoding\wenshu-ime")
sys.path.insert(0, str(REPO / "tests"))
from bench_prediction_holdout import BenchEngine, apply_variant, copy_profile, overlay_repo_lua


def snapshot(engine, label):
    candidates = engine.cands_with_comments()
    return {
        "label": label,
        "preedit": engine.preedit(),
        "candidates": candidates,
        "properties": {name: engine.prop(name) for name in (
            "nova_context/text", "nova_lm_history", "nova_lm_ready", "nova_lm",
            "nova_tree", "nova_tree_input", "nova_pins", "nova_sel",
            "prediction/source", "prediction/status", "prediction/pre_native_top",
            "prediction/baseline_start", "prediction/baseline_end", "prediction/nova_text",
            "predict_context", "predict_winner", "probe/preedit", "probe/segment",
            "probe/commit_text",
        )},
    }


def worker(args):
    profile = Path(args.profile).resolve()
    if not profile.is_relative_to(Path(tempfile.gettempdir()).resolve()):
        raise ValueError("Only temporary profiles are accepted")
    context_file = profile / "lua" / "nova_context.lua"
    source = context_file.read_text(encoding="utf-8-sig")
    source = source.replace("return M", """
local original_func = M.func
function M.func(input, env)
  local ctx = env.engine.context
  pcall(function() ctx:set_property("probe/preedit", ctx:get_preedit().text) end)
  pcall(function() ctx:set_property("probe/commit_text", ctx:get_commit_text()) end)
  pcall(function()
    local seg = ctx.composition:back()
    ctx:set_property("probe/segment", tostring(seg.start) .. ":" .. tostring(seg._end) .. ":" .. tostring(seg.status))
  end)
  return original_func(input, env)
end
return M
""")
    context_file.write_text(source, encoding="utf-8")
    engine = BenchEngine(r"C:\Program Files\Wenshu\rime.dll", str(profile))
    results = []
    try:
        for pinyin, prefix, suffix in (("you", "有", "dian"), ("ting", "停", "dian"),
                                       ("chang", "唱", "ge"), ("yi", "一", "ge")):
            for mode in ("committed", "selected"):
                engine.open()
                row = {"prefix": prefix, "input": suffix, "mode": mode, "steps": []}
                results.append(row)
                try:
                    if mode == "committed":
                        ok, actual, error = engine.commit_text(pinyin, prefix)
                        if not ok:
                            raise RuntimeError(error)
                        row["context_commit"] = actual
                        engine.type_keys(suffix)
                    else:
                        engine.type_keys(pinyin + suffix)
                        row["steps"].append(snapshot(engine, "whole-input"))
                        engine.fn("set_caret_pos", None, [ctypes.c_uint64, ctypes.c_size_t])(
                            engine.sid, len(pinyin))
                        row["steps"].append(snapshot(engine, "caret-after-prefix"))
                        texts = engine.candidates()
                        if prefix not in texts:
                            raise RuntimeError(f"missing prefix candidate {prefix}: {texts}")
                        if not engine.select(texts.index(prefix)):
                            raise RuntimeError("select failed")
                        row["context_commit"] = engine.take_commit()
                    row["steps"].append(snapshot(engine, "target"))
                    if not engine.select(0):
                        raise RuntimeError("final select failed")
                    row["final_commit"] = engine.take_commit()
                except Exception as error:
                    row["error"] = str(error)
                finally:
                    engine.close()
        engine.open()
        engine.type_keys("dian")
        results.append({"mode": "fresh-session", "steps": [snapshot(engine, "target")]})
    finally:
        engine.finish()
    Path(args.out).write_text(json.dumps(results, ensure_ascii=False, indent=2), encoding="utf-8")
    for row in results:
        target = row["steps"][-1] if row["steps"] else {}
        print(row.get("prefix", ""), row["mode"], row.get("error", ""),
              target.get("preedit"), target.get("candidates", [])[:3], row.get("final_commit", ""),
              target.get("properties", {}).get("nova_context/text"))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--profile")
    parser.add_argument("--out", required=True)
    parser.add_argument("--deployed", action="store_true")
    args = parser.parse_args()
    if args.profile:
        worker(args)
        return
    root = Path(tempfile.mkdtemp(prefix="wenshu-selected-"))
    profile = root / "Wenshu"
    copy_profile(Path(os.environ["APPDATA"]) / "Wenshu", profile)
    if not args.deployed:
        overlay_repo_lua(profile)
    apply_variant(profile, "full", {"nova_lm/learn": False, "nova_lm/user_freq": False,
                                     "translator/enable_user_dict": False})
    environment = dict(os.environ, APPDATA=str(root), PYTHONIOENCODING="utf-8")
    subprocess.run([sys.executable, "-X", "utf8", __file__, "--profile", str(profile),
                    "--out", args.out], env=environment, check=True, timeout=240)


if __name__ == "__main__":
    main()

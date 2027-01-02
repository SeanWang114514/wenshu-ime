"""Replay labeled fusion cases with real models in an isolated profile."""
from __future__ import annotations

import argparse
import ctypes
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from bench_prediction_holdout import (
    DEFAULT_DLL, DEFAULT_PROFILE, ROOT, apply_variant, copy_profile,
    overlay_repo_lua, sha256_file,
)
from bench_key_latency import wait_for_model, sys_mem
from test_engine_selected_context import CheckedEngine, select_text, snapshot


def run_case(engine, case, variant, render_each_key=False):
    row = dict(case, variant=variant)
    engine.open()
    try:
        engine.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
            engine.sid, b"ascii_mode", 0)
        committed = []
        for pinyin, text in case.get("context_parts", []):
            ok, actual, error = engine.commit_text(pinyin, text)
            if not ok:
                raise AssertionError(error)
            committed.append(actual)
        row["context_committed"] = "".join(committed)
        prefix = case.get("selected_prefix")
        raw = case["input"]
        if prefix:
            raw = prefix[0] + raw
        if case.get("fault_sentence"):
            engine.fn("set_property", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_char_p])(
                engine.sid, b"wenshu_test/sentence", case["fault_sentence"].encode("utf-8"))
            engine.fn("set_property", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_char_p])(
                engine.sid, b"wenshu_test/raw", raw.encode("utf-8"))
        if render_each_key:
            row["key_times_ms"], row["rendered"] = [], []
            for letter in raw:
                row["key_times_ms"].extend(engine.type_keys(letter))
                candidates = engine.cands_with_comments()
                row["rendered"].append({"key": letter, "candidates": candidates[:8],
                                        "tree": engine.prop("nova_tree"),
                                        "context": engine.prop("nova_context/text")})
        else:
            row["key_times_ms"] = engine.type_keys(raw)
        if prefix:
            engine.fn("set_caret_pos", None, [ctypes.c_uint64, ctypes.c_size_t])(
                engine.sid, len(prefix[0]))
            select_text(engine, prefix[1])
            if engine.take_commit():
                raise AssertionError("partial selection unexpectedly committed")
        actual_input = engine.fn("get_input", ctypes.c_char_p, [ctypes.c_uint64])(engine.sid)
        row["actual_input"] = actual_input.decode("utf-8") if actual_input else ""
        if row["actual_input"] != raw:
            raise AssertionError(f"input mismatch: {row['actual_input']!r} != {raw!r}")
        row.update(snapshot(engine))
        row["trace"] = engine.prop("prediction/trace")
        row["trace_empty"] = engine.prop("prediction/trace_empty")
        row["baseline"] = engine.prop("prediction/baseline_text")
        row["pre_native_tree"] = engine.prop("prediction/pre_native_tree")
        row["native_pool"] = engine.prop("prediction/native_pool")
        row["native_scores"] = engine.prop("nova_topn")
        row["decode_paths"] = engine.prop("prediction/decode_paths")
        row["pool"] = engine.prop("prediction/pool")
        texts = [candidate["text"] for candidate in row["candidates"]]
        row["rank"] = texts.index(case["target"]) + 1 if case["target"] in texts else None
        row["top1"] = row["rank"] == 1
        if not engine.select(0):
            raise AssertionError("final selection failed")
        row["final_commit"] = engine.take_commit()
        remaining = engine.fn("get_input", ctypes.c_char_p, [ctypes.c_uint64])(engine.sid)
        row["remaining"] = remaining.decode("utf-8") if remaining else ""
        if row["remaining"]:
            raise AssertionError(f"partial selection leaves {row['remaining']!r}")
        expected_commit = (prefix[1] if prefix else "") + texts[0]
        if row["final_commit"] != expected_commit:
            raise AssertionError(f"commit mismatch: {row['final_commit']!r} != {expected_commit!r}")
        expected_context = row["context_committed"] + (prefix[1] if prefix else "")
        if row["properties"]["nova_context/text"] != (expected_context or "-"):
            raise AssertionError("left context mismatch")
        if variant != "baseline" and row["properties"]["nova_lm_ready"] != "1":
            raise AssertionError("GPT-2 not ready")
    except Exception as error:
        row["error"] = f"{type(error).__name__}: {error}"
        row["top1"] = False
    finally:
        engine.close()
    print(f"{case['id']}: rank={row.get('rank')} commit={row.get('final_commit')} "
          f"error={row.get('error', '')}", flush=True)
    return row


def worker(args):
    profile = Path(args.profile).resolve()
    if not profile.is_relative_to(Path(tempfile.gettempdir()).resolve()):
        raise ValueError("Only temporary profiles are accepted")
    cases = json.loads(args.dataset.read_text(encoding="utf-8"))["cases"]
    engine = CheckedEngine(str(args.dll), str(profile))
    try:
        if args.variant != "baseline" and not wait_for_model(engine):
            raise RuntimeError("GPT-2 readiness timeout")
        rows = [run_case(engine, case, args.variant, args.render_each_key) for case in cases]
    finally:
        engine.finish()
    result = {
        "variant": args.variant, "lua_source": args.lua_source,
        "dll_sha256": sha256_file(args.dll), "memory": sys_mem(),
        "lua_hashes": {path.name: sha256_file(path) for path in (profile / "lua").glob("*.lua")},
        "dataset_sha256": sha256_file(args.dataset), "cases": rows,
        "top1": sum(row.get("top1", False) for row in rows),
        "errors": sum("error" in row for row in rows), "total": len(rows),
    }
    args.out.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"RESULT: {result['top1']}/{result['total']}, errors={result['errors']}")
    return int(result["errors"] > 0 or (args.assert_top1 and result["top1"] != result["total"]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dll", type=Path, default=DEFAULT_DLL)
    parser.add_argument("--profile", type=Path)
    parser.add_argument("--gpt2", type=Path)
    parser.add_argument("--dataset", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--variant", choices=("baseline", "nova", "full"), default="full")
    parser.add_argument("--lua-source", choices=("repo", "deployed"), default="repo")
    parser.add_argument("--assert-top1", action="store_true")
    parser.add_argument("--trace-empty", action="store_true")
    parser.add_argument("--render-each-key", action="store_true")
    parser.add_argument("--native-scores", action="store_true")
    args = parser.parse_args()
    args.out = args.out.resolve()
    args.dataset = args.dataset.resolve()
    args.out.parent.mkdir(parents=True, exist_ok=True)
    if args.profile:
        return worker(args)
    with tempfile.TemporaryDirectory(prefix="wenshu-fusion-") as temporary:
        root = Path(temporary)
        if not str(root).isascii():
            raise ValueError("TEMP must be an ASCII path")
        profile = root / "Wenshu"
        copy_profile(DEFAULT_PROFILE, profile)
        if args.lua_source == "repo":
            overlay_repo_lua(profile)
        if args.gpt2:
            shutil.copy2(args.gpt2, profile / "nova_lm" / "gpt2.gguf")
        if args.variant != "baseline" and not (profile / "nova_lm" / "gpt2.gguf").is_file():
            raise FileNotFoundError("GPT-2 missing from copied profile; supply --gpt2 with a local model")
        overrides = {"nova_lm/learn": False, "nova_lm/user_freq": False,
                     "translator/enable_user_dict": False}
        if args.native_scores:
            overrides["nova_lm/top_candidates"] = 5
        if args.variant == "baseline":
            overrides.update({"nova_lm/enabled": False, "nova_bridge/enabled": False,
                              "prediction/enabled": False})
        if args.variant == "nova":
            overrides["prediction/enabled"] = False
        apply_variant(profile, "full", overrides)
        path = profile / "lua" / "prediction_filter.lua"
        source = path.read_text(encoding="utf-8")
        source = source.replace('  local entry_top = prefix[1]', '''  local pool = {}
  for _, candidate in ipairs(prefix) do
    pool[#pool + 1] = table.concat({candidate.text, candidate.type, candidate.start,
      candidate._end, candidate.preedit or "", candidate.comment or ""}, "|")
  end
  set(ctx, "prediction/pool", table.concat(pool, "\\n"))
  local entry_top = prefix[1]''')
        marker = "  local ranked = {}\n"
        trace = '''  local trace = {context}
  for index, text in ipairs(texts) do
    trace[#trace + 1] = text .. "\\t" .. tostring(scores[index])
  end
  set(ctx, "prediction/trace", table.concat(trace, "\\n"))
'''
        if source.count(marker) != 1:
            raise ValueError("unexpected prediction filter trace insertion point")
        path.write_text(source.replace(marker, trace + marker), encoding="utf-8")
        if args.trace_empty:
            source = path.read_text(encoding="utf-8")
            score_marker = "    scores, status = model_scores(m, context, texts)\n"
            if source.count(score_marker) != 1:
                raise ValueError("unexpected prediction filter score insertion point")
            probe = score_marker + '''    local empty_scores = model_scores(m, "", texts)
    if empty_scores then
      local empty_trace = {}
      for index, text in ipairs(texts) do
        empty_trace[#empty_trace + 1] = text .. "\\t" .. tostring(empty_scores[index])
      end
      set(ctx, "prediction/trace_empty", table.concat(empty_trace, "\\n"))
    end
'''
            path.write_text(source.replace(score_marker, probe), encoding="utf-8")
        capture = profile / "lua" / "prediction_capture.lua"
        source = capture.read_text(encoding="utf-8")
        if any(case.get("fault_sentence") for case in
               json.loads(args.dataset.read_text(encoding="utf-8"))["cases"]):
            marker = '  local text = tostring(first.text or "")'
            if source.count(marker) != 1:
                raise ValueError("unexpected pre-native fault injection point")
            source = source.replace(marker, '''  local fault = call(ctx, "get_property", "wenshu_test/sentence") or ""
  if fault ~= "" and raw == call(ctx, "get_property", "wenshu_test/raw") then
    first = ShadowCandidate(first, "sentence", fault, "")
  end
''' + marker)
        source = source.replace('  yield(first)\n', '''  set(ctx, "prediction/pre_native_tree", ctx:get_property("nova_tree"))
  yield(first)
''')
        source = source.replace('  for _, candidate in ipairs(prepared) do yield(candidate) end', '''  local pool = {}
  for _, candidate in ipairs(prepared) do
    if candidate.type == "sentence" then pool[#pool + 1] = candidate.text end
  end
  set(ctx, "prediction/native_pool", table.concat(pool, "\\n"))
  set(ctx, "prediction/pre_native_tree", ctx:get_property("nova_tree"))
  for _, candidate in ipairs(prepared) do yield(candidate) end''')
        capture.write_text(source, encoding="utf-8")
        bridge = profile / "lua" / "nova_bridge.lua"
        source = bridge.read_text(encoding="utf-8")
        source = source.replace('  local top = paths[n]\n', '''  local top = paths[n]
  local trace = {}
  for _, path in ipairs(top or {}) do trace[#trace + 1] = path[1] end
  env.engine.context:set_property("prediction/decode_paths", table.concat(trace, "\\n"))
''')
        bridge.write_text(source, encoding="utf-8")
        environment = dict(os.environ, APPDATA=str(root), LOCALAPPDATA=str(root / "local"),
                           PYTHONIOENCODING="utf-8")
        command = [sys.executable, "-X", "utf8", str(Path(__file__).resolve()),
                   "--profile", str(profile), "--dataset", str(args.dataset),
                   "--out", str(args.out), "--dll", str(args.dll),
                   "--variant", args.variant, "--lua-source", args.lua_source]
        if args.assert_top1:
            command.append("--assert-top1")
        if args.trace_empty:
            command.append("--trace-empty")
        if args.render_each_key:
            command.append("--render-each-key")
        if args.native_scores:
            command.append("--native-scores")
        return subprocess.run(command, cwd=ROOT, env=environment, timeout=300, check=False).returncode


if __name__ == "__main__":
    sys.exit(main())

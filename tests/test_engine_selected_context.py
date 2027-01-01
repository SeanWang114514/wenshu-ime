"""真实引擎分段选词回归；仅操作 ASCII 临时 profile，不部署或修改用户词库。"""
from __future__ import annotations

import argparse
import ctypes
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

from bench_prediction_holdout import (
    BenchEngine, DEFAULT_DLL, DEFAULT_PROFILE, ROOT, apply_variant, copy_profile,
    overlay_repo_lua, sha256_file,
)
from bench_key_latency import wait_for_model

CASES = (
    ("you", "有", "dian", "点"),
    ("ting", "停", "dian", "电"),
    ("chang", "唱", "ge", "歌"),
    ("yi", "一", "ge", "个"),
    ("deng", "等", "ji", "级"),
    ("lao", "老", "shi", "师"),
    ("shi", "事", "shi", "实"),
    ("kai", "开", "hui", "会"),
)


class CheckedEngine(BenchEngine):
    def type_keys(self, sequence):
        process = self.fn("process_key", ctypes.c_int,
                          [ctypes.c_uint64, ctypes.c_int, ctypes.c_int])
        durations = []
        for character in sequence:
            started = time.perf_counter()
            if not process(self.sid, ord(character), 0):
                raise AssertionError(f"key down rejected: {character!r}")
            process(self.sid, ord(character), 1 << 30)
            durations.append((time.perf_counter() - started) * 1000)
        return durations


def snapshot(engine):
    candidates = engine.cands_with_comments()
    return {
        "preedit": engine.preedit(),
        "candidates": [{"text": text, "comment": comment} for text, comment in candidates],
        "properties": {name: engine.prop(name) for name in (
            "nova_context/text", "nova_lm_history", "nova_lm_ready", "nova_lm", "nova_tree",
            "nova_tree_input", "prediction/source", "prediction/status", "prediction/top",
            "prediction/nova_text", "prediction/pre_native_top", "prediction/baseline_start",
            "prediction/baseline_end",
        )},
    }


def select_text(engine, text):
    candidates = engine.candidates()
    if text not in candidates:
        raise AssertionError(f"missing selection {text!r}: {candidates}")
    if not engine.select(candidates.index(text)):
        raise AssertionError(f"selection failed: {text!r}")


def run_case(engine, case, mode, history_parts=()):
    pinyin, prefix, suffix, target = case
    row = {"mode": mode, "prefix_pinyin": pinyin, "prefix": prefix,
           "input": suffix, "target": target}
    engine.open()
    try:
        history = []
        for history_pinyin, history_text in history_parts:
            ok, committed, error = engine.commit_text(history_pinyin, history_text)
            if not ok:
                raise AssertionError(error)
            history.append(committed)
        row["history_committed"] = "".join(history)
        if mode == "committed":
            ok, committed, error = engine.commit_text(pinyin, prefix)
            row["prefix_commit"] = committed
            if not ok:
                raise AssertionError(error)
            row["key_times_ms"] = engine.type_keys(suffix)
            expected_commit = target
            start, finish = 0, len(suffix)
        else:
            row["key_times_ms"] = engine.type_keys(pinyin + suffix)
            engine.fn("set_caret_pos", None, [ctypes.c_uint64, ctypes.c_size_t])(
                engine.sid, len(pinyin))
            row["before_selection"] = snapshot(engine)
            select_text(engine, prefix)
            row["prefix_commit"] = engine.take_commit()
            if row["prefix_commit"]:
                raise AssertionError("partial selection unexpectedly committed")
            expected_commit = prefix + target
            start, finish = len(pinyin), len(pinyin + suffix)
        row.update(snapshot(engine))
        failures = []
        props = row["properties"]
        expected_context = row["history_committed"] + prefix
        if props["nova_context/text"] != expected_context:
            failures.append(f"left context {props['nova_context/text']!r} != {expected_context!r}")
        if props["nova_lm_ready"] != "1":
            failures.append("GPT-2 not ready")
        if props["prediction/status"] != "ok":
            failures.append(f"neural rerank did not run: {props['prediction/status']}")
        for line in props["nova_tree"].splitlines():
            fields = line.split("\t")
            if len(fields) >= 3 and not (start <= int(fields[1]) < int(fields[2]) <= finish):
                failures.append(f"tree crosses active scope: {fields[:3]}")
        if not props["nova_tree"]:
            failures.append("missing GPT-2 suffix tree")
        if not row["candidates"] or row["candidates"][0]["text"] != target:
            failures.append(f"top candidate != {target!r}")
        if not engine.select(0):
            failures.append("final selection failed")
        row["final_commit"] = engine.take_commit()
        if row["final_commit"] != expected_commit:
            failures.append(f"commit {row['final_commit']!r} != {expected_commit!r}")
        row["failures"] = failures
    except Exception as error:
        row["failures"] = [f"{type(error).__name__}: {error}"]
    finally:
        engine.close()
    return row


def worker(args):
    profile = Path(args.profile).resolve()
    if not profile.is_relative_to(Path(tempfile.gettempdir()).resolve()):
        raise ValueError("Only temporary profiles are accepted")
    engine = CheckedEngine(str(args.dll), str(profile))
    rows = []
    try:
        if not wait_for_model(engine):
            raise RuntimeError("GPT-2 readiness timeout")
        for case in CASES:
            for mode in ("committed", "selected"):
                row = run_case(engine, case, mode)
                rows.append(row)
                print(f"{mode} {case[1]}+{case[2]}: {row.get('final_commit', '')} "
                      f"{row['failures']}", flush=True)
        for case, history_parts in (
            (("haiyou", "还有", "dian", "电"), (("dianchi", "电池"),)),
            (("you", "有", "dian", "点"), (("zhege", "这个"), ("cai", "菜"))),
        ):
            row = run_case(engine, case, "selected", history_parts)
            rows.append(row)
            print(f"selected-history {row.get('history_committed', '')}+{case[1]}+{case[2]}: "
                  f"{row.get('final_commit', '')} {row['failures']}", flush=True)
        engine.open()
        engine.type_keys("dian")
        fresh = snapshot(engine)
        fresh["mode"] = "fresh-session"
        fresh["failures"] = ([] if fresh["properties"]["nova_context/text"] == "-"
                             else ["selected prefix leaked across sessions"])
        rows.append(fresh)
    finally:
        engine.finish()
    result = {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "lua_source": args.lua_source, "profile": str(profile),
        "dll": str(args.dll), "dll_sha256": sha256_file(args.dll),
        "lua_hashes": {name: sha256_file(profile / "lua" / name) for name in (
            "nova_context.lua", "nova_bridge.lua", "prediction_filter.lua", "composition_context.lua")
                       if (profile / "lua" / name).is_file()},
        "cases": rows,
        "passed": sum(not row["failures"] for row in rows), "total": len(rows),
    }
    Path(args.out).write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"RESULT: {result['passed']}/{result['total']}")
    return int(result["passed"] != result["total"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dll", type=Path, default=DEFAULT_DLL)
    parser.add_argument("--profile")
    parser.add_argument("--gpt2", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--lua-source", choices=("repo", "deployed"), default="repo")
    args = parser.parse_args()
    if args.profile:
        return worker(args)
    args.out = args.out.resolve()
    args.out.parent.mkdir(parents=True, exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="wenshu-selection-regression-"))
    profile = root / "Wenshu"
    copy_profile(DEFAULT_PROFILE, profile)
    if args.lua_source == "repo":
        overlay_repo_lua(profile)
    if args.gpt2:
        shutil.copy2(args.gpt2, profile / "nova_lm" / "gpt2.gguf")
    if not (profile / "nova_lm" / "gpt2.gguf").is_file():
        raise FileNotFoundError("GPT-2 missing from copied profile; supply --gpt2 with a local model")
    apply_variant(profile, "full", {"nova_lm/learn": False, "nova_lm/user_freq": False,
                                     "translator/enable_user_dict": False})
    environment = dict(os.environ, APPDATA=str(root), PYTHONIOENCODING="utf-8")
    return subprocess.run(
        [sys.executable, "-X", "utf8", str(Path(__file__).resolve()), "--profile", str(profile),
         "--out", str(args.out), "--dll", str(args.dll), "--lua-source", args.lua_source],
        cwd=ROOT, env=environment, timeout=240, check=False,
    ).returncode


if __name__ == "__main__":
    sys.exit(main())

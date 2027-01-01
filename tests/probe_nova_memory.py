"""Isolated process-memory and candidate probe for Nova GPT-2 DLL variants."""
from __future__ import annotations

import argparse
import ctypes
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

from bench_key_latency import proc_mem, wait_for_model
from bench_prediction_holdout import (
    DEFAULT_DLL, DEFAULT_PROFILE, ROOT, apply_variant, copy_profile, sha256_file,
)
from test_engine_selected_context import CheckedEngine, snapshot

QUERIES = ("nihao", "zaijian", "keyi", "xiexie", "jintiantianqihenhao",
           "womenyiqiqugongyuanwanba", "dian", "ge", "shi", "jiantieban")


def worker(args):
    profile = Path(args.profile).resolve()
    if not profile.is_relative_to(Path(tempfile.gettempdir()).resolve()):
        raise ValueError("Only temporary profiles are accepted")
    samples = {"before_engine": proc_mem()}
    engine = CheckedEngine(str(args.dll), str(profile))
    samples["after_engine_init"] = proc_mem()
    ready = wait_for_model(engine)
    if not ready:
        engine.finish()
        raise RuntimeError("GPT-2 readiness timeout")
    samples["after_model_ready"] = proc_mem()
    queries = []
    for query in QUERIES:
        engine.open()
        try:
            engine.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
                engine.sid, b"ascii_mode", 0)
            started = time.perf_counter()
            key_times = engine.type_keys(query)
            snap = snapshot(engine)
            if snap["properties"]["prediction/status"] == "no_model":
                raise RuntimeError("Secondary neural model not loaded; invalid comparison environment")
            elapsed = (time.perf_counter() - started) * 1000
            queries.append({
                "input": query,
                "candidates": [c["text"] for c in snap["candidates"][:20]],
                "properties": snap["properties"],
                "native_memory": engine.prop("nova_lm_memory"),
                "input_ms": round(elapsed, 2),
                "key_mean_ms": round(sum(key_times) / len(key_times), 2),
                "key_max_ms": round(max(key_times), 2),
            })
        finally:
            engine.close()
        samples[f"after_{query}"] = proc_mem()
    time.sleep(1.0)
    samples["after_idle_1s"] = proc_mem()
    reload_info = None
    if args.idle_seconds:
        engine.open()
        deadline = time.time() + args.idle_seconds + 15
        while time.time() < deadline:
            time.sleep(1)
            if proc_mem()["private_mb"] < samples["after_model_ready"]["private_mb"] - 50:
                break
        samples["after_idle_unload"] = proc_mem()
        reload_started = time.perf_counter()
        ready_again = False
        for attempt in range(100):
            engine.type_keys('nihao')
            ready_again = engine.prop('nova_lm_ready') == '1'
            engine.clear()
            if ready_again:
                break
            time.sleep(.05)
        if not ready_again or samples['after_idle_unload']['private_mb'] >= samples['after_model_ready']['private_mb'] - 50:
            raise RuntimeError('same-session unload/reload failed')
        reload_ms = (time.perf_counter() - reload_started) * 1000
        samples["after_reload"] = proc_mem()
        try:
            engine.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
                engine.sid, b"ascii_mode", 0)
            engine.type_keys("nihao")
            snap = snapshot(engine)
            reload_info = {"ready_again": ready_again, "reload_ms": round(reload_ms, 2),
                           "candidates": [c["text"] for c in snap["candidates"][:20]],
                           "properties": snap["properties"]}
        finally:
            engine.close()
    engine.finish()
    result = {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "dll": str(args.dll), "dll_sha256": sha256_file(args.dll),
        "model_ready": ready, "memory": samples, "queries": queries, "reload": reload_info,
    }
    Path(args.out).write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({"dll_sha256": result["dll_sha256"], "model_ready": ready,
                      "after_model_ready": samples.get("after_model_ready"),
                      "after_idle_1s": samples.get("after_idle_1s")}, ensure_ascii=False), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dll", type=Path, default=DEFAULT_DLL)
    parser.add_argument("--source-profile", type=Path)
    parser.add_argument("--gpt2", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--worker", action="store_true")
    parser.add_argument("--profile", type=Path)
    parser.add_argument("--idle-seconds", type=int)
    args = parser.parse_args()
    if args.dll.name.lower() != "rime.dll":
        parser.error("DLL must be named rime.dll because wenshu_neural.dll imports that exact module name")
    args.out = args.out.resolve()
    args.out.parent.mkdir(parents=True, exist_ok=True)
    if args.worker:
        return worker(args)
    source = args.source_profile or DEFAULT_PROFILE
    with tempfile.TemporaryDirectory(prefix="wenshu-memprobe-") as directory:
        root = Path(directory)
        if not str(root).isascii():
            raise ValueError("ASCII TEMP required")
        profile = root / "Wenshu"
        copy_profile(source, profile)
        if args.gpt2:
            shutil.copy2(args.gpt2, profile / "nova_lm" / "gpt2.gguf")
        overrides = {
            "nova_lm/learn": False, "nova_lm/user_freq": False,
            "translator/enable_user_dict": False, "nova_lm/top_candidates": 0,
        }
        if args.idle_seconds is not None:
            overrides["nova_lm/idle_unload_seconds"] = args.idle_seconds
        apply_variant(profile, "full", overrides)
        environment = dict(os.environ, APPDATA=str(root), LOCALAPPDATA=str(root / "local"),
                           PYTHONIOENCODING="utf-8")
        command = [sys.executable, "-X", "utf8", str(Path(__file__).resolve()), "--worker",
                   "--dll", str(args.dll.resolve()), "--profile", str(profile), "--out", str(args.out)]
        if args.idle_seconds is not None:
            command += ["--idle-seconds", str(args.idle_seconds)]
        return subprocess.run(command, cwd=ROOT, env=environment, timeout=600, check=False).returncode


if __name__ == "__main__":
    sys.exit(main())

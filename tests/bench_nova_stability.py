"""Streamed isolated active-input and retained-session idle/reload stability checks."""
from __future__ import annotations

import argparse
from collections import Counter
import ctypes
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

from bench_key_latency import proc_mem, wait_for_model
from bench_prediction_holdout import ROOT, apply_variant, copy_profile, sha256_file
from bench_ud_pinyin import memory
from probe_nova_memory import QUERIES
from test_engine_selected_context import CheckedEngine, snapshot


def timestamp():
    return datetime.now(timezone.utc).isoformat()


def handles():
    kernel = ctypes.windll.kernel32
    kernel.GetCurrentProcess.restype = ctypes.c_void_p
    kernel.GetProcessHandleCount.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_ulong)]
    count = ctypes.c_ulong()
    if not kernel.GetProcessHandleCount(kernel.GetCurrentProcess(), ctypes.byref(count)):
        raise ctypes.WinError()
    return count.value


def measured():
    return dict(process=proc_mem(), system=memory(), handles=handles())


def key_summary(histogram):
    total = sum(histogram.values())
    if not total:
        return {"n": 0}
    ordered = sorted(histogram.items())
    result = {"n": total, "mean": sum(value * count for value, count in ordered) / total}
    for name, quantile in (("p50", .5), ("p95", .95), ("p99", .99)):
        cumulative = 0
        for value, count in ordered:
            cumulative += count
            if cumulative > round((total - 1) * quantile):
                result[name] = value
                break
    result["max"] = ordered[-1][0]
    return result


def fingerprint(input_text, candidates, final_commit, remaining, context):
    return {"input": input_text, "candidates": candidates, "commit": final_commit,
            "remaining": remaining, "context": context}


def chinese_mode(engine):
    engine.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
        engine.sid, b"ascii_mode", 0)


def active(engine, args, emit):
    sessions = []
    histogram = Counter()
    cases = 0
    partial = 0
    trace = hashlib.sha256()
    first_checkpoint = None
    for session in range(2):
        engine.open()
        chinese_mode(engine)
        sessions.append(engine.sid)
    started = time.perf_counter()
    rounds = 0
    while time.perf_counter() - started < args.seconds or rounds < 2:
        if memory()["commit_available_mb"] < 512:
            raise MemoryError("Less than 512 MiB system commit headroom; stopping isolated load")
        engine.sid = sessions[rounds % len(sessions)]
        round_keys = []
        for query in QUERIES:
            key_times = engine.type_keys(query)
            snap = snapshot(engine)
            raw = engine.fn("get_input", ctypes.c_char_p, [ctypes.c_uint64])(engine.sid)
            if not raw or raw.decode("utf-8") != query:
                raise AssertionError("Raw input changed or lost a key")
            if snap["preedit"].replace(" ", "").replace("'", "") != query:
                raise AssertionError("Preedit does not reconstruct input")
            if snap["properties"]["nova_lm_ready"] != "1":
                raise AssertionError("Model became unavailable during continuous input")
            if snap["properties"]["prediction/status"] == "no_model":
                raise AssertionError("Secondary neural model not loaded; invalid comparison environment")
            candidates = [row["text"] for row in snap["candidates"]]
            if not candidates:
                raise AssertionError("No candidates during continuous input")
            if not engine.select(0):
                raise AssertionError("First candidate selection failed")
            committed = engine.take_commit()
            remaining = engine.preedit()
            partial += int(bool(remaining))
            if remaining or committed != candidates[0]:
                raise AssertionError(f"Incomplete or different commit for {query}: {committed!r}, {remaining!r}")
            record = fingerprint(query, candidates, committed, remaining,
                                 snap["properties"]["nova_context/text"])
            record.update(round=rounds, session=rounds % len(sessions))
            trace.update(json.dumps(record, ensure_ascii=False, sort_keys=True).encode("utf-8"))
            emit({"kind": "case", **record, "key_ms": key_times,
                  "properties": snap["properties"],
                  "native_memory": engine.prop("nova_lm_memory")})
            cases += 1
            round_keys.extend(key_times)
            histogram.update(round(value, 1) for value in key_times)
        if rounds % 5 == 0:
            retained = engine.sid
            try:
                engine.open()
                chinese_mode(engine)
                engine.type_keys("nihao")
                if engine.prop("nova_context/text") != "-":
                    raise AssertionError("Context leaked into a new session")
                engine.clear()
            finally:
                engine.close()
                engine.sid = retained
        elapsed = time.perf_counter() - started
        checkpoint = {"kind": "checkpoint", "round": rounds, "elapsed_s": elapsed,
                      "cases": cases, "trace_sha256": trace.hexdigest(),
                      "key_ms": key_summary(Counter(round(value, 1) for value in round_keys)),
                      **measured()}
        emit(checkpoint)
        if first_checkpoint is None:
            first_checkpoint = checkpoint
        if rounds % 10 == 0:
            print(json.dumps(checkpoint), flush=True)
        rounds += 1
    for session in sessions:
        engine.sid = session
        engine.close()
    return {"elapsed_s": time.perf_counter() - started, "rounds": rounds, "cases": cases,
            "partial_commits": partial, "key_ms": key_summary(histogram),
            "first_checkpoint": first_checkpoint, "last_checkpoint": checkpoint,
            "trace_sha256": trace.hexdigest()}


def idle(engine, args, emit):
    engine.open()
    chinese_mode(engine)
    ok, text, reason = engine.commit_text("yi", "一")
    if not ok:
        raise AssertionError(reason)
    rows = []
    for cycle in range(args.idle_cycles):
        engine.type_keys("ge")
        before = snapshot(engine)
        if before["properties"]["nova_lm_ready"] != "1":
            raise AssertionError("Model not ready before idle cycle")
        engine.clear()
        before_memory = measured()
        time.sleep(args.idle_seconds + 6)
        after_memory = measured()
        started = time.perf_counter()
        engine.type_keys("ge")
        first_ready = engine.prop("nova_lm_ready")
        if first_ready != "0":
            raise AssertionError("Idle test did not observe model unload")
        while engine.prop("nova_lm_ready") != "1" and time.perf_counter() - started < 30:
            time.sleep(.05)
            engine.clear()
            engine.type_keys("ge")
        after = snapshot(engine)
        if after["properties"]["nova_lm_ready"] != "1":
            raise AssertionError("Same-session reload timed out")
        if after["candidates"] != before["candidates"]:
            raise AssertionError("Candidate order/comments changed after same-session reload")
        context_before = before["properties"]["nova_context/text"]
        context_after = after["properties"]["nova_context/text"]
        if context_before != context_after or context_after != text:
            raise AssertionError("Committed context lost after reload")
        engine.clear()
        row = {"kind": "idle", "cycle": cycle, "same_session": engine.sid,
               "context": context_after, "reload_ms": (time.perf_counter() - started) * 1000,
               "before": before_memory, "unloaded": after_memory, "reloaded": measured()}
        emit(row)
        print(json.dumps(row), flush=True)
        rows.append(row)
    engine.close()
    return {"idle_cycles": len(rows), "cycles": rows}


def worker(args):
    profile = args.profile.resolve()
    if not profile.is_relative_to(Path(tempfile.gettempdir()).resolve()) or not str(profile).isascii():
        raise ValueError("Only isolated ASCII temporary profiles are accepted")
    result = {"complete": False, "mode": args.mode, "started": timestamp(),
              "dll_sha256": sha256_file(args.dll), "model_sha256": sha256_file(profile / "nova_lm/gpt2.gguf"),
              "lua_sha256": {path.name: sha256_file(path) for path in sorted((profile / "lua").glob("*.lua"))}}
    engine = None
    with args.out.open("x", encoding="utf-8") as sink:
        def emit(row):
            sink.write(json.dumps(row, ensure_ascii=False) + "\n")
            sink.flush()

        emit({"kind": "start", **result, **measured()})
        try:
            engine = CheckedEngine(str(args.dll), str(profile))
            if not wait_for_model(engine):
                raise RuntimeError("Model readiness timeout")
            emit({"kind": "ready", **measured()})
            result["summary"] = (active if args.mode == "active" else idle)(engine, args, emit)
            result["complete"] = True
        except Exception as error:
            result["error"] = f"{type(error).__name__}: {error}"
        finally:
            if engine:
                engine.finish()
            result["finished"] = timestamp()
            emit({"kind": "end", **result, **measured()})
    args.out.with_suffix(".summary.json").write_text(
        json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    if not result["complete"]:
        raise RuntimeError(result.get("error", "incomplete run"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dll", type=Path, required=True)
    parser.add_argument("--source-profile", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--mode", choices=("active", "idle"), default="active")
    parser.add_argument("--seconds", type=float, default=600)
    parser.add_argument("--idle-cycles", type=int, default=6)
    parser.add_argument("--idle-seconds", type=int, default=2)
    parser.add_argument("--worker", action="store_true")
    parser.add_argument("--profile", type=Path)
    args = parser.parse_args()
    args.out = args.out.resolve()
    args.out.parent.mkdir(parents=True, exist_ok=True)
    if args.worker:
        return worker(args)
    if args.out.exists():
        raise FileExistsError("Do not overwrite previous stability evidence")
    if args.dll.name.lower() != "rime.dll":
        raise ValueError("DLL must be named rime.dll: wenshu_neural.dll imports that exact module name")
    if memory()["commit_available_mb"] < 1024:
        raise MemoryError("Less than 1 GiB system commit headroom")
    with tempfile.TemporaryDirectory(prefix="wenshu-soak-") as directory:
        root = Path(directory)
        profile = root / "Wenshu"
        copy_profile(args.source_profile.resolve(), profile)
        apply_variant(profile, "full", {"nova_lm/learn": False, "nova_lm/user_freq": False,
                      "translator/enable_user_dict": False, "nova_lm/top_candidates": 0,
                      "nova_lm/idle_unload_seconds": args.idle_seconds if args.mode == "idle" else 300})
        environment = dict(os.environ, APPDATA=str(root), LOCALAPPDATA=str(root / "local"),
                           PYTHONIOENCODING="utf-8")
        command = [sys.executable, "-X", "utf8", str(Path(__file__).resolve()),
                   "--worker", "--dll", str(args.dll.resolve()), "--profile", str(profile),
                   "--source-profile", str(args.source_profile.resolve()), "--out", str(args.out),
                   "--mode", args.mode, "--seconds", str(args.seconds),
                   "--idle-cycles", str(args.idle_cycles), "--idle-seconds", str(args.idle_seconds)]
        process = subprocess.run(command, env=environment, cwd=ROOT,
                                 timeout=max(180, args.seconds + args.idle_cycles * (args.idle_seconds + 40) + 120))
        return process.returncode


if __name__ == "__main__":
    sys.exit(main())

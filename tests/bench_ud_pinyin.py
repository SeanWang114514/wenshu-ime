"""Isolated, checkpointed public-corpus replay with verified default commits and explicit failures."""
from __future__ import annotations

import argparse
from collections import Counter
import ctypes
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import sys
import tempfile
import time

from bench_prediction_holdout import (
    DEFAULT_DLL, DEFAULT_PROFILE, ROOT, apply_variant, copy_profile, overlay_repo_lua, sha256_file,
)
from bench_key_latency import MemoryStatusEx, wait_for_model
from test_engine_selected_context import CheckedEngine, snapshot


def memory():
    state = MemoryStatusEx()
    state.dwLength = ctypes.sizeof(state)
    if not ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(state)):
        raise OSError("GlobalMemoryStatusEx failed")
    return {"physical_used_pct": state.dwMemoryLoad,
            "physical_available_mb": round(state.ullAvailPhys / 2**20, 1),
            "commit_available_mb": round(state.ullAvailPageFile / 2**20, 1),
            "commit_limit_mb": round(state.ullTotalPageFile / 2**20, 1)}


def quantiles(values):
    if not values:
        return None
    values = sorted(values)
    return {"n": len(values), "mean": statistics.mean(values),
            **{name: values[round((len(values) - 1) * percentile)]
               for name, percentile in (("p50", .5), ("p95", .95), ("p99", .99))},
            "max": values[-1]}


def summarize(rows):
    total = len(rows)
    valid = [row for row in rows if not row.get("error")]
    evaluated = [row for row in valid if "candidates" in row]
    complete = sum(row.get("complete_correct", False) for row in rows)
    return {"total": total, "evaluated": len(evaluated), "errors": total - len(valid),
            "setup_failures": sum(row.get("phase") == "context" and bool(row.get("error")) for row in rows),
            "complete_correct": complete, "complete_rate_all": complete / total if total else None,
            "complete_rate_evaluated": complete / len(evaluated) if evaluated else None,
            "visible_hit": sum(row.get("rank") is not None for row in rows),
            "visible_mrr_all": sum(1 / row["rank"] for row in rows if row.get("rank")) / total if total else None,
            "partial_selection": sum(row.get("partial_selection", False) for row in rows),
            "missing_target": sum(row.get("rank") is None for row in evaluated),
            "corrections": sum(bool(row.get("correction")) for row in evaluated),
            "preedit_mismatch": sum(not row.get("preedit_matches_input", False) for row in evaluated),
            "neural_status_counts": dict(Counter(row.get("properties", {}).get("neural_status", "") for row in evaluated)),
            "model_ready_counts": dict(Counter(row.get("properties", {}).get("nova_lm_ready", "") for row in evaluated)),
            "source_counts": dict(Counter(row.get("properties", {}).get("prediction/source", "") for row in evaluated)),
            "key_ms": quantiles([value for row in evaluated for value in row.get("key_times_ms", [])]),
            "input_ms": quantiles([row["input_ms"] for row in evaluated])}


class PartError(RuntimeError):
    """Incomplete, corrupt, or identity-mismatched batch evidence."""


def identity_for(dataset, dll, profile, variant):
    model = Path(profile) / "nova_lm" / "gpt2.gguf"
    return {
        "dataset_sha256": sha256_file(Path(dataset)),
        "dll_sha256": sha256_file(Path(dll)),
        "gpt2_sha256": sha256_file(model),
        "variant": variant,
        "lua_sha256": {path.name: sha256_file(path)
                       for path in sorted((Path(profile) / "lua").glob("*.lua"))},
    }


def validate_part(path, dataset, start, end, identity):
    path = Path(path)
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except FileNotFoundError as error:
        raise PartError(f"missing part {path}") from error
    records = []
    for number, line in enumerate(lines, 1):
        if not line.strip():
            continue
        try:
            records.append(json.loads(line))
        except json.JSONDecodeError as error:
            raise PartError(f"{path.name} line {number}: invalid JSON: {error}") from error
    if not records or records[0].get("kind") != "meta":
        raise PartError(f"{path.name}: missing meta record")
    meta = records[0]
    if meta.get("identity") != identity:
        raise PartError(f"{path.name}: identity mismatch")
    if meta.get("batch_start") != start or meta.get("batch_end") != end:
        raise PartError(f"{path.name}: batch bounds mismatch")
    if records[-1].get("kind") != "end" or records[-1].get("complete") is not True:
        raise PartError(f"{path.name}: missing complete end record")
    if records[-1].get("count") != end - start:
        raise PartError(f"{path.name}: end count mismatch")
    cases = dataset["cases"]
    case_records = records[1:-1]
    if len(case_records) != end - start:
        raise PartError(f"{path.name}: case count {len(case_records)} != {end - start}")
    rows = []
    for offset, record in enumerate(case_records):
        index = start + offset
        if record.get("kind") != "case" or record.get("index") != index:
            raise PartError(f"{path.name}: case order mismatch at index {index}")
        row = record.get("row")
        if not isinstance(row, dict):
            raise PartError(f"{path.name}: missing row at index {index}")
        if row.get("id") != cases[index]["id"]:
            raise PartError(f"{path.name}: case id mismatch at index {index}")
        if row.get("variant") != identity["variant"]:
            raise PartError(f"{path.name}: variant mismatch at index {index}")
        rows.append(row)
    return rows


def replay(engine, case, variant):
    row = dict(case, variant=variant, phase="open", complete_correct=False)
    try:
        engine.open()
        engine.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
            engine.sid, b"ascii_mode", 0)
        row["phase"] = "context"
        committed = []
        for pinyin, expected in case.get("context_parts", []):
            ok, actual, reason = engine.commit_text(pinyin, expected)
            if not ok:
                raise RuntimeError(reason)
            committed.append(actual)
        row["context_committed"] = "".join(committed)
        row["phase"] = "target"
        started = time.perf_counter()
        row["key_times_ms"] = engine.type_keys(case["input"])
        row.update(snapshot(engine))
        row["input_ms"] = (time.perf_counter() - started) * 1000
        actual = engine.fn("get_input", ctypes.c_char_p, [ctypes.c_uint64])(engine.sid)
        row["actual_input"] = actual.decode("utf-8") if actual else ""
        if row["actual_input"] != case["input"]:
            raise AssertionError("Raw input changed or lost a key")
        row["preedit_matches_input"] = row["preedit"].replace(" ", "").replace("'", "") == case["input"]
        row["correction"] = engine.prop("prediction/correction")
        row["properties"]["neural_status"] = engine.prop("prediction/status")
        texts = [candidate["text"] for candidate in row["candidates"]]
        row["rank"] = texts.index(case["target"]) + 1 if case["target"] in texts else None
        if variant != "baseline" and row["properties"]["nova_lm_ready"] != "1":
            raise RuntimeError("GPT-2 was not ready")
        if variant != "baseline" and row["properties"]["nova_context/text"] != (row["context_committed"] or "-"):
            raise AssertionError("Model context did not match committed source context")
        row["phase"] = "commit"
        if not texts:
            raise RuntimeError("No candidate")
        if not engine.select(0):
            raise RuntimeError("select_candidate(0) failed")
        row["final_commit"] = engine.take_commit()
        row["remaining_preedit"] = engine.preedit()
        row["partial_selection"] = not row["final_commit"] and bool(row["remaining_preedit"])
        if not row["partial_selection"] and row["final_commit"] != texts[0]:
            raise AssertionError("Actual commit differs from visible candidate")
        row["complete_correct"] = (row["final_commit"] == case["target"] and not row["remaining_preedit"])
        row["phase"] = "done"
    except Exception as error:
        row["error"] = f"{type(error).__name__}: {error}"
    finally:
        engine.close()
    return row


def worker(args):
    profile = args.profile.resolve()
    if not profile.is_relative_to(Path(tempfile.gettempdir()).resolve()):
        raise ValueError("Profile must be a temporary isolated copy")
    if args.part_out is None or args.batch_start is None or args.batch_end is None:
        raise ValueError("Worker requires --part-out, --batch-start and --batch-end")
    dataset = json.loads(args.dataset.read_text(encoding="utf-8"))
    cases = dataset["cases"]
    start, end = args.batch_start, args.batch_end
    if not (0 <= start < end <= len(cases)):
        raise ValueError(f"Invalid batch range {start}:{end} for {len(cases)} cases")
    identity = identity_for(args.dataset, args.dll, profile, args.variant)
    part_out = args.part_out.resolve()
    part_out.parent.mkdir(parents=True, exist_ok=True)
    with part_out.open("w", encoding="utf-8") as sink:
        def emit(record):
            sink.write(json.dumps(record, ensure_ascii=False) + "\n")
            sink.flush()

        emit({"kind": "meta", "started": datetime.now(timezone.utc).isoformat(),
              "identity": identity, "batch_start": start, "batch_end": end,
              "memory_start": memory()})
        engine = CheckedEngine(str(args.dll), str(profile))
        try:
            if args.variant != "baseline" and not wait_for_model(engine):
                raise RuntimeError("GPT-2 readiness timeout")
            print("MEMORY_READY", json.dumps(memory()), flush=True)
            for index in range(start, end):
                case = cases[index]
                row = replay(engine, case, args.variant)
                row["index"] = index
                emit({"kind": "case", "index": index, "row": row})
                print(f"{index+1}/{len(cases)} {case['id']} correct={row['complete_correct']} "
                      f"rank={row.get('rank')} error={row.get('error', '')}", flush=True)
            emit({"kind": "end", "complete": True, "count": end - start, "memory_end": memory()})
        finally:
            engine.finish()


def utc_now():
    return datetime.now(timezone.utc).isoformat()


def wait_for_memory(required_mb, timeout_s, log):
    deadline = time.time() + timeout_s
    while True:
        state = memory()
        if state["commit_available_mb"] >= required_mb:
            return state
        if time.time() >= deadline:
            raise MemoryError(
                f"System commit headroom {state['commit_available_mb']} MB < {required_mb} MB "
                f"after waiting {timeout_s}s; no model batch started")
        log(f"MEMORY_WAIT commit={state['commit_available_mb']}MB need={required_mb}MB")
        time.sleep(3)


def run_batch(args, root, profile, start, end, part, worker_log, identity, dataset, log):
    required = 600 if args.variant != "baseline" else 200
    before = wait_for_memory(required, args.memory_wait, log)
    if part.exists():
        stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
        preserved = part.with_name(part.name + f".invalid-{stamp}")
        part.replace(preserved)
        log(f"INVALID_PART_PRESERVED {preserved}")
    command = [sys.executable, "-X", "utf8", str(Path(__file__).resolve()), "--profile", str(profile),
               "--dataset", str(args.dataset.resolve()), "--part-out", str(part),
               "--batch-start", str(start), "--batch-end", str(end),
               "--out", str(args.out),
               "--dll", str(args.dll.resolve()), "--gpt2", str(args.gpt2.resolve()),
               "--variant", args.variant, "--frozen-profile", str(args.frozen_profile.resolve())]
    environment = dict(os.environ, APPDATA=str(root), LOCALAPPDATA=str(root / "local"), PYTHONIOENCODING="utf-8")
    worker_log.parent.mkdir(parents=True, exist_ok=True)
    with worker_log.open("w", encoding="utf-8") as sink:
        process = subprocess.run(command, cwd=ROOT, env=environment, timeout=args.timeout,
                                 check=False, stdout=sink, stderr=subprocess.STDOUT)
    if process.returncode:
        if part.exists():
            stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
            preserved = part.with_name(part.name + f".failed-{stamp}")
            part.replace(preserved)
            log(f"FAILED_PART_PRESERVED {preserved}")
        tail = worker_log.read_text(encoding="utf-8", errors="replace")[-2000:]
        raise RuntimeError(f"Worker failed {process.returncode} for batch {start}:{end}; "
                           f"incomplete batch must not be scored. log={worker_log} tail={tail!r}")
    try:
        rows = validate_part(part, dataset, start, end, identity)
    except PartError as error:
        raise RuntimeError(f"Batch {start}:{end} failed validation: {error}") from error
    after = memory()
    return rows, {"batch_start": start, "batch_end": end, "part": str(part),
                  "worker_log": str(worker_log), "resumed": False,
                  "memory_before": before, "memory_after": after}


def write_atomic(path, payload):
    temp = path.with_name(path.name + ".tmp")
    temp.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
    os.replace(temp, path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dataset", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--dll", type=Path, default=DEFAULT_DLL)
    parser.add_argument("--gpt2", type=Path, required=True)
    parser.add_argument("--variant", choices=("baseline", "full", "full-no-correction"), default="full")
    parser.add_argument("--frozen-profile", type=Path, required=True)
    parser.add_argument("--profile", type=Path)
    parser.add_argument("--prepare-profile", action="store_true")
    parser.add_argument("--part-out", type=Path)
    parser.add_argument("--batch-start", type=int)
    parser.add_argument("--batch-end", type=int)
    parser.add_argument("--batch-size", type=int, default=40)
    parser.add_argument("--memory-wait", type=float, default=120.0)
    parser.add_argument("--timeout", type=float, default=3600.0)
    args = parser.parse_args()
    args.out = args.out.resolve()
    args.out.parent.mkdir(parents=True, exist_ok=True)
    if args.prepare_profile:
        if args.frozen_profile.exists():
            raise FileExistsError("Do not overwrite a frozen profile")
        copy_profile(DEFAULT_PROFILE, args.frozen_profile)
        overlay_repo_lua(args.frozen_profile)
        shutil.copy2(args.gpt2, args.frozen_profile / "nova_lm" / "gpt2.gguf")
        for name in ("custom_phrase.txt", "num_phrase.txt", "clipboard-cache.txt", "nova_lexicon.txt"):
            path = args.frozen_profile / name
            if path.exists():
                path.write_text("", encoding="utf-8")
        apply_variant(args.frozen_profile, "full", {"nova_lm/learn": False, "nova_lm/user_freq": False,
                      "translator/enable_user_dict": False, "nova_lm/top_candidates": 0})
        hashes = {path.relative_to(args.frozen_profile).as_posix(): sha256_file(path)
                  for path in sorted(args.frozen_profile.rglob("*")) if path.is_file()}
        args.out.write_text(json.dumps({"hashes": hashes, "gpt2": sha256_file(args.gpt2)}, indent=2), encoding="utf-8")
        print("FROZEN_PROFILE", args.frozen_profile)
        return
    if args.profile:
        return worker(args)
    if args.out.exists():
        raise FileExistsError("Do not overwrite previous evaluation evidence")
    if args.batch_size < 1:
        parser.error("--batch-size must be positive")
    dataset = json.loads(args.dataset.read_text(encoding="utf-8"))
    cases = dataset["cases"]
    if not cases:
        raise ValueError("Dataset has no cases")
    parts_dir = args.out.parent / (args.out.name + ".parts")
    parts_dir.mkdir(parents=True, exist_ok=True)
    log_path = args.out.parent / (args.out.name + ".run.log")

    def log(message):
        line = f"{utc_now()} {message}"
        print(line, flush=True)
        with log_path.open("a", encoding="utf-8") as sink:
            sink.write(line + "\n")

    started = utc_now()
    log(f"RUN_START variant={args.variant} cases={len(cases)} batch_size={args.batch_size} "
        f"dataset={args.dataset.resolve()}")
    log(f"MEMORY_START {json.dumps(memory())}")
    with tempfile.TemporaryDirectory(prefix="wenshu-ud-") as directory:
        root = Path(directory)
        if not str(root).isascii():
            raise ValueError("ASCII TEMP required")
        profile = root / "Wenshu"
        shutil.copytree(args.frozen_profile, profile)
        overrides = {"prediction/transpose_correction": args.variant != "full-no-correction"}
        if args.variant == "baseline":
            overrides.update({"nova_lm/enabled": False, "nova_bridge/enabled": False,
                              "prediction/enabled": False, "nova_weight/enabled": False})
        apply_variant(profile, "full", overrides)
        identity = identity_for(args.dataset, args.dll, profile, args.variant)
        all_rows = []
        batches = []
        for start in range(0, len(cases), args.batch_size):
            end = min(start + args.batch_size, len(cases))
            part = parts_dir / f"{args.variant}-{start:04d}-{end:04d}.jsonl"
            worker_log = parts_dir / f"{args.variant}-{start:04d}-{end:04d}.worker.log"
            try:
                rows = validate_part(part, dataset, start, end, identity)
                log(f"BATCH_RESUME {start}:{end} part={part}")
                batches.append({"batch_start": start, "batch_end": end, "part": str(part),
                                "worker_log": str(worker_log), "resumed": True})
            except PartError as reason:
                if part.exists():
                    log(f"PART_UNUSABLE {start}:{end} reason={reason}")
                try:
                    rows, info = run_batch(args, root, profile, start, end, part, worker_log,
                                           identity, dataset, log)
                except Exception as error:
                    status = {"complete": False, "variant": args.variant, "error": str(error),
                              "failed_batch": {"batch_start": start, "batch_end": end},
                              "completed_batches": batches, "finished_rows": len(all_rows),
                              "dataset_sha256": identity["dataset_sha256"],
                              "dll_sha256": identity["dll_sha256"], "gpt2_sha256": identity["gpt2_sha256"],
                              "recorded": utc_now()}
                    write_atomic(args.out.with_name(args.out.name + ".incomplete.json"), status)
                    log(f"RUN_INCOMPLETE {error}")
                    raise
                batches.append(info)
                log(f"BATCH_DONE {start}:{end} rows={len(rows)} rows_total={len(all_rows) + len(rows)} "
                    f"mem_after={info['memory_after']['commit_available_mb']}MB")
            all_rows.extend(rows)
        if len(all_rows) != len(cases):
            raise PartError(f"assembled rows {len(all_rows)} != dataset cases {len(cases)}")
        for index, row in enumerate(all_rows):
            if row.get("id") != cases[index]["id"]:
                raise PartError(f"assembled case id mismatch at index {index}")
            if row.get("variant") != args.variant:
                raise PartError(f"assembled variant mismatch at index {index}")
        result = {"started": started, "finished": utc_now(), "variant": args.variant,
                  "dataset": str(args.dataset.resolve()), "dataset_sha256": identity["dataset_sha256"],
                  "dll": str(args.dll.resolve()), "dll_sha256": identity["dll_sha256"],
                  "gpt2_sha256": identity["gpt2_sha256"], "lua_sha256": identity["lua_sha256"],
                  "batch_size": args.batch_size, "batches": batches,
                  "memory_end": memory(), "cases": all_rows, "complete": True}
        result["summary"] = summarize(all_rows)
        result["by_stratum"] = {kind: summarize([row for row in all_rows if row.get("stratum") == kind])
                                for kind in sorted({row.get("stratum", "unspecified") for row in all_rows})}
        write_atomic(args.out, result)
        log(f"RUN_DONE total={len(all_rows)} summary={json.dumps(result['summary'], ensure_ascii=False)}")


if __name__ == "__main__":
    main()

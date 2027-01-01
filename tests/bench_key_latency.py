# -*- coding: utf-8 -*-
"""真实 rime.dll 逐键延迟回放（可叠加系统内存压力）。

每个条件单独启动 worker：复制线上 profile 到 ASCII 临时目录，叠加仓库当前 Lua，
等待 nova_lm 模型就绪后，对每个测试串逐键发送 keydown + keyup 并计时。
父进程可在 worker 就绪后占用内存到指定系统占用率，再放行测试，以复现高内存卡顿。

用法：
  python tests/bench_key_latency.py --label baseline --target-pct 0 \
      --sequences dazi,jintiantianqihenhao,womenyiqiqugongyuanwanba \
      --repeat 3 --out tests/results/latency_baseline
  python tests/bench_key_latency.py --label mem72 --target-pct 72 \
      --sequences dazi,jintiantianqihenhao,womenyiqiqugongyuanwanba \
      --repeat 3 --out tests/results/latency_mem72
"""
from __future__ import annotations

import argparse
import ctypes
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tests"))
from bench_prediction_holdout import (  # noqa: E402
    VARIANTS,
    apply_variant,
    copy_profile,
    overlay_repo_lua,
    parse_scalar,
)
from test_engine_context import Engine  # noqa: E402

DEFAULT_DLL = Path(r"C:\Program Files\Wenshu\rime.dll")
DEFAULT_PROFILE = Path(os.environ.get("APPDATA", "")) / "Wenshu"
DEFAULT_SEQUENCES = "dazi,jintiantianqihenhao,womenyiqiqugongyuanwanba"


class MemoryStatusEx(ctypes.Structure):
    _fields_ = [
        ("dwLength", ctypes.c_ulong),
        ("dwMemoryLoad", ctypes.c_ulong),
        ("ullTotalPhys", ctypes.c_ulonglong),
        ("ullAvailPhys", ctypes.c_ulonglong),
        ("ullTotalPageFile", ctypes.c_ulonglong),
        ("ullAvailPageFile", ctypes.c_ulonglong),
        ("ullTotalVirtual", ctypes.c_ulonglong),
        ("ullAvailVirtual", ctypes.c_ulonglong),
        ("ullAvailExtendedVirtual", ctypes.c_ulonglong),
    ]


class ProcessMemoryCounters(ctypes.Structure):
    _fields_ = [
        ("cb", ctypes.c_ulong),
        ("PageFaultCount", ctypes.c_ulong),
        ("PeakWorkingSetSize", ctypes.c_size_t),
        ("WorkingSetSize", ctypes.c_size_t),
        ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
        ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
        ("PagefileUsage", ctypes.c_size_t),
        ("PeakPagefileUsage", ctypes.c_size_t),
    ]


def sys_mem() -> dict[str, float]:
    st = MemoryStatusEx()
    st.dwLength = ctypes.sizeof(st)
    if not ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(st)):
        raise OSError("GlobalMemoryStatusEx failed")
    total_mb = st.ullTotalPhys / (1024 * 1024)
    avail_mb = st.ullAvailPhys / (1024 * 1024)
    return {
        "used_pct": round(100.0 * (total_mb - avail_mb) / total_mb, 2),
        "total_mb": round(total_mb, 1),
        "avail_mb": round(avail_mb, 1),
    }


def proc_mem(pid: int | None = None) -> dict[str, float] | None:
    kernel32 = ctypes.windll.kernel32
    kernel32.GetCurrentProcess.restype = ctypes.c_void_p
    kernel32.OpenProcess.restype = ctypes.c_void_p
    kernel32.OpenProcess.argtypes = [ctypes.c_ulong, ctypes.c_int, ctypes.c_ulong]
    handle = kernel32.GetCurrentProcess() if pid is None else kernel32.OpenProcess(0x1000, False, pid)
    if not handle:
        return None
    get_info = kernel32.K32GetProcessMemoryInfo
    get_info.argtypes = [ctypes.c_void_p, ctypes.POINTER(ProcessMemoryCounters), ctypes.c_ulong]
    get_info.restype = ctypes.c_int
    try:
        counters = ProcessMemoryCounters()
        counters.cb = ctypes.sizeof(counters)
        if not get_info(handle, ctypes.byref(counters), counters.cb):
            return None
        return {
            "ws_mb": round(counters.WorkingSetSize / (1024 * 1024), 1),
            "private_mb": round(counters.PagefileUsage / (1024 * 1024), 1),
            "peak_ws_mb": round(counters.PeakWorkingSetSize / (1024 * 1024), 1),
        }
    finally:
        if pid is not None:
            kernel32.CloseHandle(ctypes.c_void_p(handle))


def stats(values: list[float]) -> dict[str, float]:
    if not values:
        return {}
    ordered = sorted(values)
    return {
        "mean": round(statistics.fmean(ordered), 2),
        "median": round(statistics.median(ordered), 2),
        "p90": round(ordered[min(len(ordered) - 1, int(0.90 * len(ordered)))], 2),
        "p95": round(ordered[min(len(ordered) - 1, int(0.95 * len(ordered)))], 2),
        "p99": round(ordered[min(len(ordered) - 1, int(0.99 * len(ordered)))], 2),
        "max": round(max(ordered), 2),
        "min": round(min(ordered), 2),
    }


def wait_for_model(eng: Engine, timeout: float = 90.0) -> bool:
    deadline = time.time() + timeout
    while time.time() < deadline:
        eng.open()
        try:
            eng.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(eng.sid, b"ascii_mode", 0)
            eng.keys("nihao")
            if eng.prop("nova_lm_ready") == "1":
                return True
        finally:
            eng.close()
        time.sleep(0.25)
    return False


def run_worker(args: argparse.Namespace) -> int:
    profile = Path(args.profile).resolve()
    dll = Path(args.dll).resolve()
    out_path = Path(args.out).resolve()
    eng = Engine(str(dll), str(profile))
    try:
        ready = True if args.skip_model_wait else wait_for_model(eng)
        wait_info = {"nova_lm_ready": ready}
        if not ready:
            out_path.write_text(json.dumps({"ok": False, "error": "model not ready", **wait_info}, ensure_ascii=False), encoding="utf-8")
            return 2
        # 预热一局，让首个真实测试串不再承担首次 session 的冷启动。
        eng.open()
        try:
            eng.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(eng.sid, b"ascii_mode", 0)
            eng.keys("nihao")
        finally:
            eng.close()
        mem0 = proc_mem()
        if args.ready_file:
            Path(args.ready_file).write_text(json.dumps({"pid": os.getpid(), "mem": mem0, "sys": sys_mem()}), encoding="utf-8")
        deadline = time.time() + 120.0
        while args.go_file and not Path(args.go_file).exists():
            if time.time() > deadline:
                raise TimeoutError("go file not created")
            time.sleep(0.1)
        sequences = [s.strip() for s in args.sequences.split(",") if s.strip()]
        if args.cycles > 0:
            return run_cycles(eng, args, sequences, out_path)
        runs: list[dict[str, Any]] = []
        for repeat in range(args.repeat):
            for seq in sequences:
                eng.open()
                try:
                    eng.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(eng.sid, b"ascii_mode", 0)
                    pk = eng.fn("process_key", ctypes.c_int, [ctypes.c_uint64, ctypes.c_int, ctypes.c_int])
                    before = sys_mem()
                    pm0 = proc_mem()
                    p0 = eng.prop("nova_lm_ready")
                    downs: list[float] = []
                    ups: list[float] = []
                    for ch in seq:
                        t0 = time.perf_counter()
                        pk(eng.sid, ord(ch), 0)
                        t1 = time.perf_counter()
                        pk(eng.sid, -ord(ch), 0)
                        t2 = time.perf_counter()
                        downs.append((t1 - t0) * 1000.0)
                        ups.append((t2 - t1) * 1000.0)
                    cands = eng.candidates()
                    t0 = time.perf_counter()
                    pk(eng.sid, ord(" "), 0)
                    commit_ms = (time.perf_counter() - t0) * 1000.0
                    pk(eng.sid, -ord(" "), 0)
                    committed = eng.take_commit()
                    after = sys_mem()
                    pm1 = proc_mem()
                finally:
                    eng.close()
                runs.append({
                    "repeat": repeat,
                    "sequence": seq,
                    "keys": len(seq),
                    "key_down_ms": [round(x, 3) for x in downs],
                    "key_up_ms": [round(x, 3) for x in ups],
                    "down_stats": stats(downs),
                    "up_stats": stats(ups),
                    "pair_total_ms": round(sum(downs) + sum(ups), 1),
                    "top": cands[:5],
                    "commit_ms": round(commit_ms, 2),
                    "committed": committed,
                    "nova_lm_ready": p0,
                    "sys_mem_before": before,
                    "sys_mem_after": after,
                    "proc_mem_before": pm0,
                    "proc_mem_after": pm1,
                })
        all_down = [x for r in runs for x in r["key_down_ms"]]
        all_up = [x for r in runs for x in r["key_up_ms"]]
        result = {
            "ok": True,
            "label": args.label,
            "dll": str(dll),
            "nova_lm_ready": True,
            "proc_mem_start": mem0,
            "proc_mem_end": proc_mem(),
            "key_down_all": stats(all_down),
            "key_up_all": stats(all_up),
            "runs": runs,
        }
        if args.lm_debug:
            lm_debug = summarize_lm_debug(profile / "nova_lm" / "debug.log")
            if lm_debug:
                result["lm_debug"] = lm_debug
        bridge_log = profile / "nova_lm" / "bridge.log"
        if bridge_log.is_file():
            text = bridge_log.read_text(encoding="utf-8", errors="replace")
            vals = [float(m) for m in re.findall(r" ms=([0-9.]+)", text)]
            if vals:
                result["bridge_debug"] = {"lines": len(text.splitlines()), "ms": stats(vals)}
        out_path.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
        return 0
    finally:
        try:
            eng.finish()
        except Exception:
            pass


def run_cycles(eng: Engine, args: argparse.Namespace, sequences: list[str], out_path: Path) -> int:
    """同一 session 连续「拼音 + 空格上屏」，模拟真实长时使用：上下文累积到预算、Lua 堆长期运行。"""
    all_down: list[float] = []
    all_commit: list[float] = []
    rows: list[dict[str, Any]] = []
    eng.open()
    try:
        eng.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(eng.sid, b"ascii_mode", 0)
        pk = eng.fn("process_key", ctypes.c_int, [ctypes.c_uint64, ctypes.c_int, ctypes.c_int])
        for cycle in range(args.cycles):
            before = sys_mem()
            pm0 = proc_mem()
            downs: list[float] = []
            commits: list[float] = []
            texts: list[str] = []
            for seq in sequences:
                for ch in seq:
                    t0 = time.perf_counter()
                    pk(eng.sid, ord(ch), 0)
                    t1 = time.perf_counter()
                    pk(eng.sid, -ord(ch), 0)
                    downs.append((t1 - t0) * 1000.0)
                t0 = time.perf_counter()
                pk(eng.sid, ord(" "), 0)
                commit_ms = (time.perf_counter() - t0) * 1000.0
                pk(eng.sid, -ord(" "), 0)
                texts.append(eng.take_commit())
                commits.append(commit_ms)
            row = {
                "cycle": cycle,
                "key_down_ms": [round(x, 3) for x in downs],
                "down_stats": stats(downs),
                "commit_ms": [round(x, 2) for x in commits],
                "committed": texts,
                "nova_context": eng.prop("nova_context/text"),
                "nova_lm_ready": eng.prop("nova_lm_ready"),
                "sys_mem_before": before,
                "sys_mem_after": sys_mem(),
                "proc_mem_before": pm0,
                "proc_mem_after": proc_mem(),
            }
            rows.append(row)
            all_down.extend(downs)
            all_commit.extend(commits)
    finally:
        eng.close()
    tail_n = min(10, len(rows))
    tail_down = [x for r in rows[-tail_n:] for x in r["key_down_ms"]]
    tail_commit = [x for r in rows[-tail_n:] for x in r["commit_ms"]]
    result = {
        "ok": True,
        "label": args.label,
        "dll": str(Path(args.dll).resolve()),
        "nova_lm_ready": True,
        "cycles_requested": args.cycles,
        "cycles_done": len(rows),
        "key_down_all": stats(all_down),
        "commit_all": stats(all_commit),
        "tail_key_down": stats(tail_down),
        "tail_commit": stats(tail_commit),
        "proc_mem_end": proc_mem(),
        "rows": rows,
    }
    if args.lm_debug:
        profile = Path(eng.traits.user_data_dir.decode("utf-8", "replace"))
        lm_debug = summarize_lm_debug(profile / "nova_lm" / "debug.log")
        if lm_debug:
            result["lm_debug"] = lm_debug
        bridge_log = profile / "nova_lm" / "bridge.log"
        if bridge_log.is_file():
            text = bridge_log.read_text(encoding="utf-8", errors="replace")
            vals = [float(m) for m in re.findall(r" ms=([0-9.]+)", text)]
            if vals:
                result["bridge_debug"] = {"lines": len(text.splitlines()), "ms": stats(vals)}
    out_path.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    return 0


def summarize_lm_debug(debug_log: Path) -> dict[str, Any] | None:
    if not debug_log.is_file():
        return None
    text = debug_log.read_text(encoding="utf-8", errors="replace")
    lines = text.splitlines()
    lm_vals: list[float] = []
    pull_vals: list[float] = []
    for line in lines:
        match = re.search(r"lm=([0-9.]+)ms pull=([0-9.]+)ms", line)
        if match:
            lm_vals.append(float(match.group(1)))
            pull_vals.append(float(match.group(2)))
    return {
        "lines": len(lines),
        "key_count": len(lm_vals),
        "lm_ms": stats(lm_vals),
        "pull_ms": stats(pull_vals),
    }


def touch_bytes(size_bytes: int) -> bytearray:
    buf = bytearray(size_bytes)
    buf[::4096] = b"\x01" * ((size_bytes + 4095) // 4096)
    return buf


FILTER_STUB = "return { func = function(input, env) for c in input:iter() do yield(c) end end }\n"
TRANSLATOR_STUB = "return function() end\n"


def apply_noops(profile: Path, filters: str, translators: str) -> None:
    lua_dir = profile / "lua"
    for name in [x.strip() for x in filters.split(",") if x.strip()]:
        path = lua_dir / f"{name}.lua"
        if not path.is_file():
            raise FileNotFoundError(path)
        path.write_text(FILTER_STUB, encoding="utf-8")
    for name in [x.strip() for x in translators.split(",") if x.strip()]:
        path = lua_dir / f"{name}.lua"
        if not path.is_file():
            raise FileNotFoundError(path)
        path.write_text(TRANSLATOR_STUB, encoding="utf-8")


def run_parent(args: argparse.Namespace) -> int:
    dll = Path(args.dll).resolve()
    src_profile = Path(args.profile).resolve()
    if not dll.is_file():
        raise FileNotFoundError(dll)
    if not src_profile.is_dir():
        raise FileNotFoundError(src_profile)
    temp_root = Path(tempfile.mkdtemp(prefix="wenshu_keylat_"))
    profile = temp_root / "Wenshu"
    worker_out = temp_root / "worker.json"
    ready_file = temp_root / "ready.json"
    go_file = temp_root / "go"
    chunks: list[bytearray] = []
    result: dict[str, Any] = {
        "label": args.label,
        "target_pct": args.target_pct,
        "overrides": list(args.set or []),
        "sys_mem_initial": sys_mem(),
    }
    try:
        copy_profile(src_profile, profile)
        overlays: dict[str, Any] = {}
        for item in args.set or []:
            if "=" not in item:
                raise ValueError(f"--set expects SECTION/KEY=VALUE: {item}")
            key, value = item.split("=", 1)
            overlays[key.strip()] = parse_scalar(value)
        apply_variant(profile, args.variant, overlays)
        if args.lua_source == "repo":
            overlay_repo_lua(profile)
        if args.noop_filter or args.noop_translator:
            apply_noops(profile, args.noop_filter, args.noop_translator)
        if args.lm_debug:
            (profile / "nova_lm" / "debug.on").write_text("1", encoding="utf-8")
        cmd = [
            sys.executable, str(Path(__file__).resolve()), "--worker",
            "--dll", str(dll), "--profile", str(profile),
            "--sequences", args.sequences, "--repeat", str(args.repeat),
            "--out", str(worker_out), "--ready-file", str(ready_file), "--go-file", str(go_file),
            "--label", args.label,
        ]
        if args.skip_model_wait:
            cmd.append("--skip-model-wait")
        if args.lm_debug:
            cmd.append("--lm-debug")
        if args.cycles > 0:
            cmd += ["--cycles", str(args.cycles)]
        env = os.environ.copy()
        env["APPDATA"] = str(temp_root)
        env["LOCALAPPDATA"] = str(temp_root / "localappdata")
        proc = subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                                encoding="utf-8", errors="replace")
        deadline = time.time() + 120.0
        while not ready_file.exists():
            if proc.poll() is not None:
                out, err = proc.communicate()
                raise RuntimeError(f"worker exited early rc={proc.returncode}: {out}\n{err}")
            if time.time() > deadline:
                proc.kill()
                raise TimeoutError("worker not ready in 120s")
            time.sleep(0.2)
        result["worker_ready"] = json.loads(ready_file.read_text(encoding="utf-8"))
        result["sys_mem_before_pressure"] = sys_mem()
        allocated_mb = 0
        if args.target_pct > 0:
            chunk_mb = 64
            while allocated_mb < 6000:
                now = sys_mem()
                if now["used_pct"] >= args.target_pct:
                    break
                chunks.append(touch_bytes(chunk_mb * 1024 * 1024))
                allocated_mb += chunk_mb
                time.sleep(0.05)
            time.sleep(0.8)
        if args.soak_seconds > 0:
            time.sleep(args.soak_seconds)
            result["sys_mem_after_soak"] = sys_mem()
            worker_pid = result["worker_ready"].get("pid")
            if worker_pid and args.soak_seconds > 0:
                result["worker_mem_at_go"] = proc_mem(worker_pid)
        result["pressure_allocated_mb"] = allocated_mb
        result["sys_mem_at_go"] = sys_mem()
        go_file.write_text("go", encoding="utf-8")
        try:
            out, err = proc.communicate(timeout=args.timeout)
        except subprocess.TimeoutExpired:
            proc.kill()
            out, err = proc.communicate()
            raise TimeoutError(f"worker timed out after {args.timeout}s")
        if proc.returncode != 0:
            detail = worker_out.read_text(encoding="utf-8") if worker_out.exists() else ""
            raise RuntimeError(f"worker rc={proc.returncode}\n{out}\n{err}\n{detail}")
        worker = json.loads(worker_out.read_text(encoding="utf-8"))
        result.update(worker)
        result["sys_mem_after_worker"] = sys_mem()
        out_base = Path(args.out)
        if out_base.suffix.lower() == ".json":
            out_base = out_base.with_suffix("")
        out_base.parent.mkdir(parents=True, exist_ok=True)
        out_base.with_suffix(".json").write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
        # 摘要
        downs = result["key_down_all"]
        if result.get("cycles_done"):
            print(f"[{args.label}] alloc={allocated_mb}MB at_go={result['sys_mem_at_go']['used_pct']}% "
                  f"cycles={result['cycles_done']} keys n={sum(len(r['key_down_ms']) for r in result['rows'])} "
                  f"down mean={downs.get('mean')} med={downs.get('median')} p95={downs.get('p95')} max={downs.get('max')} "
                  f"commit mean={result['commit_all'].get('mean')} max={result['commit_all'].get('max')}")
            print(f"  tail10 key mean={result['tail_key_down'].get('mean')} med={result['tail_key_down'].get('median')} "
                  f"p95={result['tail_key_down'].get('p95')} max={result['tail_key_down'].get('max')} "
                  f"commit mean={result['tail_commit'].get('mean')} max={result['tail_commit'].get('max')}")
            print(f"  mem: {result.get('proc_mem_start')} -> {result.get('proc_mem_end')}")
            print(f"  out={out_base.with_suffix('.json')}")
            return 0
        ups = result["key_up_all"]
        seq_line = []
        for r in result["runs"]:
            if r["repeat"] != 0:
                continue
            seq_line.append(f"{r['sequence']}={r['pair_total_ms']:.1f}ms(max {r['down_stats'].get('max')})")
        print(f"[{args.label}] alloc={allocated_mb}MB at_go={result['sys_mem_at_go']['used_pct']}% "
              f"down mean={downs.get('mean')} med={downs.get('median')} p95={downs.get('p95')} max={downs.get('max')} "
              f"| all keys n={sum(r['keys'] for r in result['runs'])}")
        print("  " + "; ".join(seq_line))
        print(f"  out={out_base.with_suffix('.json')}")
        return 0
    finally:
        chunks.clear()
        shutil.rmtree(temp_root, ignore_errors=True)


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--dll", default=str(DEFAULT_DLL))
    p.add_argument("--profile", default=str(DEFAULT_PROFILE))
    p.add_argument("--variant", default="full", choices=sorted(VARIANTS))
    p.add_argument("--lua-source", choices=("repo", "deployed"), default="repo")
    p.add_argument("--set", action="append", default=[], metavar="SECTION/KEY=VALUE")
    p.add_argument("--sequences", default=DEFAULT_SEQUENCES)
    p.add_argument("--repeat", type=int, default=2)
    p.add_argument("--target-pct", type=float, default=0.0, help="占用物理内存到该百分比后再测；0=不施压")
    p.add_argument("--timeout", type=float, default=300.0)
    p.add_argument("--label", default="run")
    p.add_argument("--skip-model-wait", action="store_true", help="不等 nova_lm 就绪（用于关闭 nova_lm 的对照）")
    p.add_argument("--soak-seconds", type=float, default=0.0, help="达到目标占用后保持多少秒再开始测试")
    p.add_argument("--lm-debug", action="store_true", help="在临时 profile 打开 nova_lm debug.on，记录 lm/pull 耗时")
    p.add_argument("--cycles", type=int, default=0, help=">0 时同一 session 连续「拼音+空格上屏」N 轮")
    p.add_argument("--noop-filter", default="", help="逗号分隔，临时 profile 内把这些 Lua filter 替换为透传（仅诊断）")
    p.add_argument("--noop-translator", default="", help="逗号分隔，临时 profile 内把这些 Lua translator 替换为空（仅诊断）")
    p.add_argument("--out", required=True)
    p.add_argument("--worker", action="store_true", help=argparse.SUPPRESS)
    p.add_argument("--ready-file", help=argparse.SUPPRESS)
    p.add_argument("--go-file", help=argparse.SUPPRESS)
    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    return run_worker(args) if args.worker else run_parent(args)


if __name__ == "__main__":
    sys.exit(main())

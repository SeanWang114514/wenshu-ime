# -*- coding: utf-8 -*-
"""真实 rime.dll 留出集回放：baseline-off / msime / hybrid / nova / full。

设计约束
--------
* 每个 case 都 create_session -> 提交上文 -> 输入目标拼音 -> 取候选 -> destroy_session。
  同一进程只复用已加载的模型，不把上一个 case 的 composition / commit_history 带进来。
* 每个 variant 使用独立的临时 profile；worker 的 APPDATA 指向临时目录，
  防止 nova_context / nova_weight 等 Lua 把日志写回真实 %APPDATA%\\Wenshu。
* 只改临时副本里的 build/rime_ice.schema.yaml 与 rime_ice.custom.yaml，不碰生产 Lua。
* 只依赖 Python 标准库；不要求 PyYAML。

用法
----
  python tests/bench_prediction_holdout.py --dll "C:/Program Files/Wenshu/rime.dll" \
      --datasets daily,literary,tech --variants baseline-off,msime,hybrid,nova,full \
      --out tests/results/prediction_holdout

  python tests/bench_prediction_holdout.py --self-test
  python tests/bench_prediction_holdout.py --validate-only

数据格式（tests/data/prediction_holdout_*.json）
------------------------------------------------
  {
    "name": "daily",
    "description": "...",
    "cases": [
      {
        "id": "daily-01",
        "context": "今天天气",
        "context_parts": [["jintian", "今天"], ["tianqi", "天气"]],
        "input": "zenmeyang",
        "target": "怎么样",
        "tags": ["weather"]
      }
    ]
  }

context_parts 是逐词提交的 (拼音, 应上屏文本)；也可以只给 context_pinyin
（整段拼音一次提交，要求整段文本出现在候选里）。context 为空表示无上文。
"""
from __future__ import annotations

import argparse
import ctypes
import hashlib
import json
import math
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
TESTS = ROOT / "tests"
DATA_DIR = TESTS / "data"
DEFAULT_DLL = Path(r"C:\Program Files\Wenshu\rime.dll")
DEFAULT_PROFILE = Path(os.environ.get("APPDATA", "")) / "Wenshu"

sys.path.insert(0, str(TESTS))
from test_engine_context import Engine, Context  # noqa: E402


# ---------------------------------------------------------------------------
# 配置变体
# ---------------------------------------------------------------------------

VARIANTS: dict[str, dict[str, Any]] = {
    "baseline-off": {
        "prediction/enabled": False,
        "prediction/mode": "off",
        "nova_lm/enabled": False,
        "nova_bridge/enabled": False,
        "nova_weight/enabled": False,
        "nova_context/enabled": False,
    },
    "msime": {
        "prediction/enabled": True,
        "prediction/mode": "msime",
        "nova_lm/enabled": False,
        "nova_bridge/enabled": False,
        "nova_weight/enabled": False,
        "nova_context/enabled": False,
    },
    "hybrid": {
        "prediction/enabled": True,
        "prediction/mode": "hybrid",
        "nova_lm/enabled": False,
        "nova_bridge/enabled": False,
        "nova_weight/enabled": False,
        "nova_context/enabled": False,
    },
    "nova": {
        # 只保留 Nova GPT-2 层；prediction_filter 仍会跑，但 enabled=false。
        "prediction/enabled": False,
        "prediction/mode": "off",
        "nova_lm/enabled": True,
        "nova_bridge/enabled": True,
        "nova_weight/enabled": True,
        "nova_context/enabled": True,
    },
    "full": {
        # 生产默认：水杉 hybrid + Nova GPT-2。
        "prediction/enabled": True,
        "prediction/mode": "hybrid",
        "nova_lm/enabled": True,
        "nova_bridge/enabled": True,
        "nova_weight/enabled": True,
        "nova_context/enabled": True,
    },
}


def parse_scalar(raw: str) -> Any:
    s = raw.strip()
    low = s.lower()
    if low in ("true", "yes", "on"):
        return True
    if low in ("false", "no", "off"):
        return False
    if low in ("null", "none", "~"):
        return None
    try:
        return int(s)
    except ValueError:
        pass
    try:
        return float(s)
    except ValueError:
        return s


def yaml_scalar(value: Any) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if value is None:
        return "null"
    if isinstance(value, (int, float)):
        return str(value)
    s = str(value)
    if s == "":
        return '""'
    if re.fullmatch(r"[A-Za-z0-9_./\\-]+", s):
        return s
    return json.dumps(s, ensure_ascii=False)


def set_nested_yaml(text: str, section: str, key: str, value: Any) -> str:
    """改 build/rime_ice.schema.yaml 里的顶层 section 下的 key。"""
    lines = text.splitlines()
    start = None
    for i, line in enumerate(lines):
        if re.match(rf"^{re.escape(section)}:\s*(?:#.*)?$", line):
            start = i
            break
    if start is None:
        raise ValueError(f"section not found: {section}")
    end = len(lines)
    for i in range(start + 1, len(lines)):
        line = lines[i]
        if line and not line.startswith((" ", "\t")) and not line.lstrip().startswith("#"):
            end = i
            break
    pat = re.compile(rf"^(\s+){re.escape(key)}:\s*.*$")
    for i in range(start + 1, end):
        m = pat.match(lines[i])
        if m:
            lines[i] = f"{m.group(1)}{key}: {yaml_scalar(value)}"
            return "\n".join(lines) + "\n"
    lines.insert(end, f"  {key}: {yaml_scalar(value)}")
    return "\n".join(lines) + "\n"


def set_flat_yaml(text: str, section: str, key: str, value: Any) -> str:
    """改 rime_ice.custom.yaml 里的 section/key: value（patch 下的扁平键）。"""
    flat = f"{section}/{key}"
    pat = re.compile(rf"^(\s*){re.escape(flat)}:\s*.*$", re.M)
    if pat.search(text):
        return pat.sub(lambda m: f"{m.group(1)}{flat}: {yaml_scalar(value)}", text, count=1)
    # 没有该键时插到 patch: 之后；custom 的 patch 是顶层块。
    m = re.search(r"^patch:\s*$", text, re.M)
    if not m:
        raise ValueError("patch: block not found in custom yaml")
    insert_at = m.end()
    if insert_at < len(text) and text[insert_at] == "\n":
        insert_at += 1
    return text[:insert_at] + f"  {flat}: {yaml_scalar(value)}\n" + text[insert_at:]


def apply_variant(profile: Path, variant: str, overrides: dict[str, Any] | None = None) -> dict[str, Any]:
    if variant not in VARIANTS:
        raise ValueError(f"unknown variant: {variant}")
    config = dict(VARIANTS[variant])
    if overrides:
        config.update(overrides)
    built = profile / "build" / "rime_ice.schema.yaml"
    custom = profile / "rime_ice.custom.yaml"
    if not built.is_file():
        raise FileNotFoundError(f"missing built schema: {built}")
    built_text = built.read_text(encoding="utf-8")
    custom_text = custom.read_text(encoding="utf-8") if custom.is_file() else ""
    for flat_key, value in config.items():
        if "/" not in flat_key:
            raise ValueError(f"config key must be section/key: {flat_key}")
        section, key = flat_key.split("/", 1)
        built_text = set_nested_yaml(built_text, section, key, value)
        if custom_text:
            custom_text = set_flat_yaml(custom_text, section, key, value)
    built.write_text(built_text, encoding="utf-8")
    if custom_text:
        custom.write_text(custom_text, encoding="utf-8")
    return config


# ---------------------------------------------------------------------------
# 数据与指标
# ---------------------------------------------------------------------------


def load_dataset(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or not isinstance(data.get("cases"), list):
        raise ValueError(f"dataset must have cases[]: {path}")
    name = str(data.get("name") or path.stem)
    seen: set[str] = set()
    cases = []
    for i, raw in enumerate(data["cases"]):
        if not isinstance(raw, dict):
            raise ValueError(f"{path}: case #{i} is not an object")
        cid = str(raw.get("id") or f"{name}-{i + 1:03d}")
        if cid in seen:
            raise ValueError(f"{path}: duplicate case id {cid}")
        seen.add(cid)
        inp = str(raw.get("input") or "").strip()
        target = str(raw.get("target") or "")
        if not inp or not target:
            raise ValueError(f"{path}: case {cid} needs input and target")
        parts = raw.get("context_parts")
        if parts is not None:
            if not isinstance(parts, list):
                raise ValueError(f"{path}: case {cid} context_parts must be a list")
            norm_parts = []
            for p in parts:
                if not isinstance(p, (list, tuple)) or len(p) != 2:
                    raise ValueError(f"{path}: case {cid} bad context_parts item")
                py, tx = str(p[0]).strip(), str(p[1])
                if not py or not tx:
                    raise ValueError(f"{path}: case {cid} empty context part")
                norm_parts.append([py, tx])
            context = str(raw.get("context") or "".join(x[1] for x in norm_parts))
        else:
            norm_parts = []
            context = str(raw.get("context") or "")
            context_pinyin = str(raw.get("context_pinyin") or "").strip()
            if context and context_pinyin:
                norm_parts = [[context_pinyin, context]]
            elif context and not context_pinyin:
                raise ValueError(f"{path}: case {cid} has context but no context_parts/context_pinyin")
        cases.append({
            "id": cid,
            "context": context,
            "context_parts": norm_parts,
            "input": inp,
            "target": target,
            "tags": list(raw.get("tags") or []),
        })
    return {"name": name, "description": str(data.get("description") or ""), "cases": cases, "path": str(path)}


def resolve_datasets(spec: str | None) -> list[dict[str, Any]]:
    if not spec:
        paths = sorted(DATA_DIR.glob("prediction_holdout_*.json"))
    else:
        paths = []
        for item in [x.strip() for x in spec.split(",") if x.strip()]:
            p = Path(item)
            if not p.is_absolute():
                p = ROOT / p
            if not p.is_file():
                p = DATA_DIR / f"prediction_holdout_{item}.json"
            if not p.is_file():
                raise FileNotFoundError(f"dataset not found: {item}")
            paths.append(p)
    if not paths:
        raise FileNotFoundError(f"no datasets under {DATA_DIR}")
    return [load_dataset(p) for p in paths]


def percentile(values: list[float], q: float) -> float | None:
    if not values:
        return None
    vals = sorted(values)
    idx = max(0, min(len(vals) - 1, math.ceil(q * len(vals)) - 1))
    return vals[idx]


def summarize(rows: list[dict[str, Any]]) -> dict[str, Any]:
    ok = [r for r in rows if not r.get("error")]
    n = len(rows)
    n_ok = len(ok)
    lat = [float(r["latency_ms"]) for r in ok if r.get("latency_ms") is not None]
    sources = Counter(str(r.get("source_effective") or "(empty)") for r in ok)
    return {
        "n": n,
        "ok": n_ok,
        "errors": n - n_ok,
        "top1": (sum(1 for r in ok if r.get("top1")) / n_ok) if n_ok else None,
        "mrr": (sum(float(r.get("reciprocal_rank") or 0.0) for r in ok) / n_ok) if n_ok else None,
        "hit_rate": (sum(1 for r in ok if r.get("rank")) / n_ok) if n_ok else None,
        "latency_ms": {
            "mean": (statistics.fmean(lat) if lat else None),
            "median": (statistics.median(lat) if lat else None),
            "p95": percentile(lat, 0.95),
            "min": (min(lat) if lat else None),
            "max": (max(lat) if lat else None),
        },
        "sources": dict(sorted(sources.items())),
    }


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


# ---------------------------------------------------------------------------
# Worker：真实引擎回放
# ---------------------------------------------------------------------------


class BenchEngine(Engine):
    def prop(self, name: str) -> str:
        buf = ctypes.create_string_buffer(65536)
        get = self.fn("get_property", ctypes.c_int, [ctypes.c_uint64, ctypes.c_char_p,
                                                      ctypes.c_char_p, ctypes.c_size_t])
        if not get(self.sid, name.encode("utf-8"), buf, len(buf)):
            return ""
        return buf.value.decode("utf-8", "replace")

    def cands_with_comments(self) -> list[tuple[str, str]]:
        ctx = Context()
        ctx.data_size = ctypes.sizeof(ctx) - 4
        ok = self.fn("get_context", ctypes.c_int, [ctypes.c_uint64, ctypes.c_void_p])(
            self.sid, ctypes.byref(ctx))
        out: list[tuple[str, str]] = []
        if ok and ctx.menu.candidates:
            for i in range(ctx.menu.num_candidates):
                c = ctx.menu.candidates[i]
                out.append((
                    c.text.decode("utf-8", "replace") if c.text else "",
                    c.comment.decode("utf-8", "replace") if c.comment else "",
                ))
        self.fn("free_context", ctypes.c_int, [ctypes.c_void_p])(ctypes.byref(ctx))
        return out

    def preedit(self) -> str:
        ctx = Context()
        ctx.data_size = ctypes.sizeof(ctx) - 4
        ok = self.fn("get_context", ctypes.c_int, [ctypes.c_uint64, ctypes.c_void_p])(
            self.sid, ctypes.byref(ctx))
        text = ""
        if ok and ctx.composition.preedit:
            text = ctx.composition.preedit.decode("utf-8", "replace")
        self.fn("free_context", ctypes.c_int, [ctypes.c_void_p])(ctypes.byref(ctx))
        return text

    def clear(self) -> None:
        self.fn("clear_composition", None, [ctypes.c_uint64])(self.sid)

    def type_keys(self, seq: str) -> list[float]:
        pk = self.fn("process_key", ctypes.c_int, [ctypes.c_uint64, ctypes.c_int, ctypes.c_int])
        times = []
        for ch in seq:
            t0 = time.perf_counter()
            pk(self.sid, ord(ch), 0)
            times.append((time.perf_counter() - t0) * 1000.0)
        return times

    def commit_text(self, pinyin: str, expected: str) -> tuple[bool, str, str]:
        """提交一段上文；返回 (ok, actual_commit, error)。"""
        self.type_keys(pinyin)
        cands = self.cands_with_comments()
        texts = [t for t, _ in cands]
        if expected not in texts:
            return False, "", f"context text not in candidates: {expected!r} (top={texts[:6]!r})"
        idx = texts.index(expected)
        if not self.select(idx):
            return False, "", f"select_candidate({idx}) failed for {expected!r}"
        actual = self.take_commit()
        if actual != expected:
            return False, actual, f"commit mismatch: expected {expected!r}, got {actual!r}"
        self.clear()
        return True, actual, ""


def run_worker(args: argparse.Namespace) -> int:
    profile = Path(args.profile).resolve()
    dll = Path(args.dll).resolve()
    # 父进程把 APPDATA 指向临时根目录，所以这里不能拿 APPDATA/Wenshu 当“真实目录”。
    # 只接受 %TEMP% 下的 profile，防止误把真实用户目录交给 worker。
    temp_root = Path(tempfile.gettempdir()).resolve()
    if not profile.is_relative_to(temp_root):
        raise RuntimeError(f"REFUSING non-temp profile: {profile}")
    if not profile.is_dir():
        raise FileNotFoundError(profile)
    if not dll.is_file():
        raise FileNotFoundError(dll)
    payload = json.loads(Path(args.cases_json).read_text(encoding="utf-8"))
    cases = payload["cases"]
    variant = args.variant
    top_n = args.top
    eng = BenchEngine(str(dll), str(profile))
    rows: list[dict[str, Any]] = []
    started = time.perf_counter()
    try:
        if variant in ("nova", "full"):
            ready = False
            deadline = time.time() + 90.0
            while time.time() < deadline:
                eng.open()
                try:
                    eng.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
                        eng.sid, b"ascii_mode", 0)
                    eng.type_keys("nihao")
                    if eng.prop("nova_lm_ready") == "1":
                        ready = True
                        break
                finally:
                    eng.close()
                time.sleep(0.25)
            if not ready:
                raise RuntimeError("GPT-2 readiness timeout")
        for _ in range(args.warmup):
            eng.open()
            try:
                eng.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
                    eng.sid, b"ascii_mode", 0)
                eng.type_keys("nihao")
                eng.cands_with_comments()
            finally:
                eng.close()
        for case in cases:
            row: dict[str, Any] = {
                "dataset": payload["dataset"],
                "id": case["id"],
                "context": case.get("context", ""),
                "input": case["input"],
                "target": case["target"],
                "tags": case.get("tags", []),
                "variant": variant,
            }
            t_open = time.perf_counter()
            try:
                eng.open()
                row["session_open_ms"] = (time.perf_counter() - t_open) * 1000.0
                eng.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
                    eng.sid, b"ascii_mode", 0)
                committed = []
                for pinyin, expected in case.get("context_parts", []):
                    ok, actual, err = eng.commit_text(pinyin, expected)
                    if not ok:
                        raise RuntimeError(f"context commit failed: {err}")
                    committed.append(actual)
                row["context_committed"] = "".join(committed)
                row["context_verified"] = row["context_committed"] == case.get("context", "")
                # 目标拼音：逐键计时；get_context 单独计时。
                t0 = time.perf_counter()
                key_times = eng.type_keys(case["input"])
                t_keys = time.perf_counter()
                cands = eng.cands_with_comments()
                t1 = time.perf_counter()
                row["latency_ms"] = (t1 - t0) * 1000.0
                row["keys_ms"] = sum(key_times)
                row["first_key_ms"] = key_times[0] if key_times else None
                row["context_ms"] = (t1 - t_keys) * 1000.0
                row["key_times_ms"] = [round(x, 3) for x in key_times]
                texts = [t for t, _ in cands]
                row["candidate_count"] = len(texts)
                row["candidates"] = [{"text": t, "comment": c} for t, c in cands[:top_n]]
                row["preedit"] = eng.preedit()
                target = case["target"]
                rank = texts.index(target) + 1 if target in texts else None
                row["rank"] = rank
                row["top1"] = bool(texts and texts[0] == target)
                row["reciprocal_rank"] = (1.0 / rank) if rank else 0.0
                # 原始属性全部保留；source_effective 只是显式标注的展示口径。
                props = {
                    "prediction_source": "prediction/source",
                    "prediction_status": "prediction/status",
                    "prediction_top": "prediction/top",
                    "prediction_nova_text": "prediction/nova_text",
                    "prediction_pre_native_top": "prediction/pre_native_top",
                    "prediction_baseline_text": "prediction/baseline_text",
                    "prediction_guard_reverted": "prediction/guard_reverted",
                    "prediction_model": "prediction/model",
                    "nova_lm_ready": "nova_lm_ready",
                    "nova_bridge_status": "nova_bridge/status",
                    "nova_bridge_top": "nova_bridge/top",
                    "nova_weight_rewritten": "nova_weight/rewritten",
                    "nova_weight_text": "nova_weight/text",
                    "nova_context_text": "nova_context/text",
                    "nova_weight_guard_reverted": "nova_weight/guard_reverted",
                }
                for out_key, prop_name in props.items():
                    row[out_key] = eng.prop(prop_name)
                raw_source = row["prediction_source"]
                if variant == "nova":
                    # 生产 nova_weight 是 guard_only，不写 nova_weight/rewritten；
                    # 用 C++ 改写前快照 prediction/pre_native_top 与最终首候选比较。
                    pre_native = row.get("prediction_pre_native_top") or ""
                    final_top = texts[0] if texts else ""
                    if row["nova_lm_ready"] == "1" and pre_native and final_top != pre_native:
                        row["source_effective"] = "nova"
                    elif row["nova_lm_ready"] == "1":
                        row["source_effective"] = "rime"
                    else:
                        row["source_effective"] = "unavailable"
                else:
                    row["source_effective"] = raw_source or "(empty)"
            except Exception as exc:  # noqa: BLE001
                row["error"] = f"{type(exc).__name__}: {exc}"
                row["latency_ms"] = None
                row["top1"] = False
                row["reciprocal_rank"] = 0.0
                row["rank"] = None
            finally:
                try:
                    eng.close()
                except Exception:
                    pass
            rows.append(row)
            print(f"[{variant}] {case['id']}: top1={row.get('top1')} rank={row.get('rank')} "
                  f"latency={row.get('latency_ms')} source={row.get('source_effective')} "
                  f"error={row.get('error', '')}", file=sys.stderr, flush=True)
    finally:
        try:
            eng.finish()
        except Exception:
            pass
    out = {
        "variant": variant,
        "dataset": payload["dataset"],
        "dll": str(dll),
        "profile": str(profile),
        "warmup_sessions": args.warmup,
        "elapsed_ms": (time.perf_counter() - started) * 1000.0,
        "cases": rows,
    }
    Path(args.out).write_text(json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8")
    return 0


# ---------------------------------------------------------------------------
# 临时 profile 与父进程
# ---------------------------------------------------------------------------


def copy_profile(src: Path, dst: Path) -> None:
    """复制运行所需文件；排除 userdb、日志、备份和用户词频。"""
    if not src.is_dir():
        raise FileNotFoundError(src)
    dst.mkdir(parents=True, exist_ok=False)
    ignore = shutil.ignore_patterns(
        "*.userdb", "*.log", "*.bak*", "backup*", "rollback*", "probe-logs",
        "__pycache__", "*.pyc", "user_freq.txt", "installation.yaml", "user.yaml",
    )
    for name in ("build", "lua", "neural", "nova_lm", "cn_dicts", "en_dicts", "opencc"):
        s = src / name
        if s.is_dir():
            shutil.copytree(s, dst / name, ignore=ignore)
    for f in src.iterdir():
        if not f.is_file():
            continue
        if f.suffix.lower() not in (".yaml", ".txt", ".tsv", ".json"):
            continue
        low = f.name.lower()
        if any(x in low for x in ("log", "backup", "secret", "token", "key")):
            continue
        if low in ("installation.yaml", "user.yaml", "default.custom.yaml"):
            continue
        shutil.copy2(f, dst / f.name)


def overlay_repo_lua(profile: Path) -> None:
    """让临时 profile 使用仓库当前 Lua，而不是只测线上已部署副本。"""
    src = ROOT / "rime-sandbox" / "lua"
    dst = profile / "lua"
    if not src.is_dir() or not dst.is_dir():
        return
    for f in src.glob("*.lua"):
        if f.is_file():
            shutil.copy2(f, dst / f.name)


def resolve_out(spec: str | None) -> Path:
    if spec:
        p = Path(spec)
        if not p.is_absolute():
            p = ROOT / p
        if p.suffix.lower() in (".json", ".md"):
            p = p.with_suffix("")
        return p
    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    return TESTS / "results" / f"prediction_holdout_{stamp}"


def fmt_pct(x: float | None) -> str:
    return "—" if x is None else f"{x * 100:.1f}%"


def fmt_ms(x: float | None) -> str:
    return "—" if x is None else f"{x:.1f}"


def md_escape(s: Any) -> str:
    return str(s).replace("|", "\\|").replace("\n", " ")


def write_markdown(path: Path, result: dict[str, Any]) -> None:
    meta = result["meta"]
    lines = [
        "# 水杉神经预测 + Nova GPT-2 留出集回放",
        "",
        f"- 生成时间：{meta['generated_at']}",
        f"- rime.dll：`{meta['dll']['path']}`",
        f"- rime.dll SHA-256：`{meta['dll']['sha256']}`",
        f"- profile 来源：`{meta['profile_source']}`（只读复制到临时目录）",
        f"- warmup sessions：{meta['warmup_sessions']}",
        f"- 说明：{meta['note']}",
        "",
        "## 总体结果",
        "",
        "| 变体 | N | OK | Top-1 | MRR | Hit@N | 平均 ms | 中位 ms | P95 ms | 来源分布 |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|---|",
    ]
    for variant, v in result["variants"].items():
        m = v["metrics"]
        src = ", ".join(f"{k}={n}" for k, n in m["sources"].items()) or "—"
        lines.append(
            f"| {md_escape(variant)} | {m['n']} | {m['ok']} | {fmt_pct(m['top1'])} | "
            f"{'—' if m['mrr'] is None else f'{m['mrr']:.3f}'} | {fmt_pct(m['hit_rate'])} | "
            f"{fmt_ms(m['latency_ms']['mean'])} | {fmt_ms(m['latency_ms']['median'])} | "
            f"{fmt_ms(m['latency_ms']['p95'])} | {md_escape(src)} |"
        )
    lines += [
        "",
        "## 分数据集",
        "",
        "| 变体 | 数据集 | N | OK | Top-1 | MRR | 平均 ms | P95 ms | 来源分布 |",
        "|---|---|---:|---:|---:|---:|---:|---:|---|",
    ]
    for variant, v in result["variants"].items():
        for ds, d in v["by_dataset"].items():
            m = d["metrics"]
            src = ", ".join(f"{k}={n}" for k, n in m["sources"].items()) or "—"
            lines.append(
                f"| {md_escape(variant)} | {md_escape(ds)} | {m['n']} | {m['ok']} | "
                f"{fmt_pct(m['top1'])} | {'—' if m['mrr'] is None else f'{m['mrr']:.3f}'} | "
                f"{fmt_ms(m['latency_ms']['mean'])} | {fmt_ms(m['latency_ms']['p95'])} | {md_escape(src)} |"
            )
    lines += [
        "",
        "## 逐 case 结果",
        "",
        "| 变体 | 数据集 | case | 目标 | Top-1 | rank | ms | source | top-3 | 错误 |",
        "|---|---|---|---|---|---:|---:|---|---|---|",
    ]
    for variant, v in result["variants"].items():
        for r in v["cases"]:
            top3 = " / ".join(c["text"] for c in (r.get("candidates") or [])[:3])
            lines.append(
                f"| {md_escape(variant)} | {md_escape(r.get('dataset', ''))} | {md_escape(r['id'])} | "
                f"{md_escape(r['target'])} | {'✓' if r.get('top1') else '✗'} | "
                f"{r.get('rank') if r.get('rank') is not None else '—'} | "
                f"{fmt_ms(r.get('latency_ms'))} | {md_escape(r.get('source_effective', ''))} | "
                f"{md_escape(top3)} | {md_escape(r.get('error', ''))} |"
            )
    lines += [
        "",
        "## 口径",
        "",
        "- Top-1：最终候选第 1 位与 target 完全相等。",
        "- MRR：target 在完整候选列表中的首个名次取倒数；未命中为 0。",
        "- 延迟：目标拼音逐键 process_key + get_context/free_context 的墙钟时间；不含 session 创建和上文提交。",
        "- 每个 case 新建并销毁一个 Rime session；每个变体独立临时 profile 和独立 worker 进程。",
        "- `source_effective`：非 nova 变体直接取 `prediction/source`；nova 变体因 prediction_filter 关闭，"
        "按 `nova_lm_ready` 与 `prediction/pre_native_top` 是否被最终首候选改写显式映射为 nova/rime/unavailable。"
        "生产 nova_weight 为 guard_only，不写 `nova_weight/rewritten`；原始属性在 JSON 中保留。",
        "- 错误 case 不计入 Top-1/MRR/延迟分母；JSON 同时给出 n/ok/errors。",
        "",
    ]
    path.write_text("\n".join(lines), encoding="utf-8")


def run_parent(args: argparse.Namespace) -> int:
    dll = Path(args.dll).resolve()
    src_profile = Path(args.profile).resolve()
    if not dll.is_file():
        raise FileNotFoundError(dll)
    if not src_profile.is_dir():
        raise FileNotFoundError(src_profile)
    live = DEFAULT_PROFILE.resolve()
    if src_profile == live and not args.allow_live_source:
        # 默认允许从真实目录只读复制；这里只拒绝把真实目录直接当运行目录。
        pass
    datasets = resolve_datasets(args.datasets)
    variants = [v.strip() for v in args.variants.split(",") if v.strip()]
    for v in variants:
        if v not in VARIANTS:
            raise ValueError(f"unknown variant {v}; choose from {', '.join(VARIANTS)}")
    overrides: dict[str, Any] = {}
    for item in args.set or []:
        if "=" not in item:
            raise ValueError(f"--set expects key=value: {item}")
        k, v = item.split("=", 1)
        overrides[k.strip()] = parse_scalar(v)
    if args.prediction_model:
        overrides["prediction/model"] = str(Path(args.prediction_model).resolve())
    out_base = resolve_out(args.out)
    out_base.parent.mkdir(parents=True, exist_ok=True)
    temp_root = Path(tempfile.mkdtemp(prefix="wenshu_holdout_"))
    base_profile = temp_root / "base" / "Wenshu"
    print(f"[prepare] copying profile -> {base_profile}", file=sys.stderr, flush=True)
    copy_profile(src_profile, base_profile)
    if args.lua_source == "repo":
        overlay_repo_lua(base_profile)
    result: dict[str, Any] = {
        "meta": {
            "generated_at": datetime.now(timezone.utc).isoformat(),
            "dll": {"path": str(dll), "sha256": sha256_file(dll), "size": dll.stat().st_size},
            "profile_source": str(src_profile),
            "warmup_sessions": args.warmup,
            "lua_source": args.lua_source,
            "variants": variants,
            "datasets": {d["name"]: {"path": d["path"], "cases": len(d["cases"])} for d in datasets},
            "overrides": overrides,
            "note": "每个 case 新 session；每个 variant 独立临时 profile/worker；"
                    "临时 profile 叠加仓库当前 Lua，不修改生产 Lua。",
        },
        "variants": {},
    }
    try:
        for variant in variants:
            vroot = temp_root / variant
            vprofile = vroot / "Wenshu"
            print(f"[variant] {variant}: copying profile", file=sys.stderr, flush=True)
            shutil.copytree(base_profile, vprofile)
            config = apply_variant(vprofile, variant, overrides)
            vrows: list[dict[str, Any]] = []
            by_dataset: dict[str, Any] = {}
            for ds in datasets:
                cases_path = vroot / f"cases_{ds['name']}.json"
                worker_out = vroot / f"out_{ds['name']}.json"
                cases_path.write_text(json.dumps({"dataset": ds["name"], "cases": ds["cases"]},
                                                 ensure_ascii=False), encoding="utf-8")
                env = os.environ.copy()
                env["APPDATA"] = str(vroot)
                env["LOCALAPPDATA"] = str(vroot / "localappdata")
                cmd = [
                    sys.executable, str(Path(__file__).resolve()), "--worker",
                    "--dll", str(dll), "--profile", str(vprofile),
                    "--cases-json", str(cases_path), "--variant", variant,
                    "--out", str(worker_out), "--warmup", str(args.warmup),
                    "--top", str(args.top),
                ]
                print(f"[run] {variant}/{ds['name']} ({len(ds['cases'])} cases)", file=sys.stderr, flush=True)
                try:
                    proc = subprocess.run(cmd, env=env, capture_output=True, text=True,
                                          encoding="utf-8", errors="replace", timeout=args.timeout)
                    if proc.stderr:
                        print(proc.stderr.rstrip(), file=sys.stderr)
                    if proc.returncode != 0:
                        raise RuntimeError(f"worker exit {proc.returncode}: {proc.stderr[-2000:]}")
                    data = json.loads(worker_out.read_text(encoding="utf-8"))
                    rows = data["cases"]
                except Exception as exc:  # noqa: BLE001
                    rows = [{
                        "dataset": ds["name"], "id": c["id"], "context": c.get("context", ""),
                        "input": c["input"], "target": c["target"], "tags": c.get("tags", []),
                        "variant": variant, "error": f"{type(exc).__name__}: {exc}",
                        "top1": False, "reciprocal_rank": 0.0, "rank": None, "latency_ms": None,
                        "source_effective": "error",
                    } for c in ds["cases"]]
                vrows.extend(rows)
                by_dataset[ds["name"]] = {"metrics": summarize(rows), "cases": rows}
            result["variants"][variant] = {
                "config": config,
                "metrics": summarize(vrows),
                "by_dataset": by_dataset,
                "cases": vrows,
            }
        json_path = out_base.with_suffix(".json")
        md_path = out_base.with_suffix(".md")
        json_path.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
        write_markdown(md_path, result)
        print(f"[done] {json_path}")
        print(f"[done] {md_path}")
        for variant, v in result["variants"].items():
            m = v["metrics"]
            print(f"{variant}: n={m['n']} ok={m['ok']} top1={fmt_pct(m['top1'])} "
                  f"mrr={m['mrr']} mean_ms={fmt_ms(m['latency_ms']['mean'])} sources={m['sources']}")
    finally:
        if args.keep_temp:
            print(f"[temp kept] {temp_root}", file=sys.stderr)
        else:
            shutil.rmtree(temp_root, ignore_errors=True)
    return 0


# ---------------------------------------------------------------------------
# 自检
# ---------------------------------------------------------------------------


def self_test() -> int:
    built = "prediction:\n  enabled: true\n  mode: hybrid\n  strength: 0.65\nnova_lm:\n  enabled: true\n"
    out = set_nested_yaml(built, "prediction", "mode", "msime")
    assert "  mode: msime\n" in out
    out = set_nested_yaml(out, "prediction", "enabled", False)
    assert "  enabled: false\n" in out
    out = set_nested_yaml(out, "prediction", "model", "")
    assert '  model: ""\n' in out
    custom = "patch:\n  prediction/enabled: true\n  prediction/mode: hybrid\n"
    out = set_flat_yaml(custom, "prediction", "mode", "off")
    assert "  prediction/mode: off\n" in out
    out = set_flat_yaml(out, "prediction", "model", "")
    assert '  prediction/model: ""\n' in out
    rows = [
        {"top1": True, "reciprocal_rank": 1.0, "rank": 1, "latency_ms": 10.0, "source_effective": "msime"},
        {"top1": False, "reciprocal_rank": 0.5, "rank": 2, "latency_ms": 30.0, "source_effective": "rime"},
        {"top1": False, "reciprocal_rank": 0.0, "rank": None, "latency_ms": 20.0, "source_effective": "rime"},
    ]
    m = summarize(rows)
    assert m["n"] == 3 and m["ok"] == 3
    assert abs(m["top1"] - 1 / 3) < 1e-9
    assert abs(m["mrr"] - 0.5) < 1e-9
    assert m["latency_ms"]["median"] == 20.0
    assert m["sources"] == {"msime": 1, "rime": 2}
    m2 = summarize(rows + [{"error": "boom", "latency_ms": None, "top1": False, "reciprocal_rank": 0.0}])
    assert m2["n"] == 4 and m2["ok"] == 3 and m2["errors"] == 1
    print("self-test: PASS")
    return 0


def validate_only(args: argparse.Namespace) -> int:
    datasets = resolve_datasets(args.datasets)
    total = 0
    for ds in datasets:
        total += len(ds["cases"])
        print(f"{ds['name']}: {len(ds['cases'])} cases ({ds['path']})")
    print(f"datasets={len(datasets)} cases={total} variants={','.join(VARIANTS)}")
    return 0


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--dll", default=str(DEFAULT_DLL), help="rime.dll path")
    p.add_argument("--profile", default=str(DEFAULT_PROFILE), help="source profile to copy (read-only)")
    p.add_argument("--datasets", help="comma-separated dataset names or paths; default all tests/data/prediction_holdout_*.json")
    p.add_argument("--variants", default="baseline-off,msime,hybrid,nova,full", help="comma-separated variants")
    p.add_argument("--out", help="output prefix; writes .json and .md")
    p.add_argument("--set", action="append", default=[], metavar="SECTION/KEY=VALUE", help="override config for all variants")
    p.add_argument("--prediction-model", help="override prediction/model (absolute path)")
    p.add_argument("--lua-source", choices=("repo", "deployed"), default="repo",
                   help="overlay repo Lua (default) or keep the copied profile Lua")
    p.add_argument("--warmup", type=int, default=0, help="throwaway warmup sessions per worker")
    p.add_argument("--top", type=int, default=12, help="candidates stored per case")
    p.add_argument("--timeout", type=float, default=900.0, help="per-dataset worker timeout seconds")
    p.add_argument("--keep-temp", action="store_true", help="keep temp profiles for inspection")
    p.add_argument("--allow-live-source", action="store_true", help="accepted for compatibility; source is always copied")
    p.add_argument("--self-test", action="store_true")
    p.add_argument("--validate-only", action="store_true")
    p.add_argument("--worker", action="store_true", help=argparse.SUPPRESS)
    p.add_argument("--cases-json", help=argparse.SUPPRESS)
    p.add_argument("--variant", help=argparse.SUPPRESS)
    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.self_test:
        return self_test()
    if args.worker:
        return run_worker(args)
    if args.validate_only:
        return validate_only(args)
    return run_parent(args)


if __name__ == "__main__":
    sys.exit(main())

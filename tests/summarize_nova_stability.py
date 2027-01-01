"""Summarize validated streamed soak evidence without counting incomplete runs."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import statistics


def series_stats(points):
    if not points:
        return None
    times = [point[0] for point in points]
    values = [point[1] for point in points]
    time_mean = statistics.mean(times)
    value_mean = statistics.mean(values)
    variance = sum((value - time_mean) ** 2 for value in times)
    slope = (sum((elapsed - time_mean) * (value - value_mean) for elapsed, value in points)
             / variance * 60 if variance else 0)
    return {"n": len(points), "median": statistics.median(values), "min": min(values),
            "max": max(values), "first": values[0], "last": values[-1],
            "slope_mib_per_minute": slope}


def summarize(path):
    case_count = 0
    checkpoints = []
    start = None
    end = None
    with path.open(encoding="utf-8") as source:
        for line in source:
            row = json.loads(line)
            if row["kind"] == "start":
                start = row
            if row["kind"] == "case":
                case_count += 1
            if row["kind"] == "checkpoint":
                checkpoints.append(row)
            if row["kind"] == "end":
                end = row
    if not start or not end or not end.get("complete"):
        raise ValueError(f"Incomplete soak cannot be scored: {path}")
    if end["summary"]["cases"] != case_count:
        raise ValueError(f"Case count mismatch: {path}")
    elapsed = end["summary"]["elapsed_s"]
    latter = [row for row in checkpoints if row["elapsed_s"] >= elapsed / 2]
    result = {"file": str(path), "dll_sha256": start["dll_sha256"],
              "model_sha256": start["model_sha256"], "lua_sha256": start["lua_sha256"],
              "elapsed_s": elapsed, "cases": case_count, "rounds": end["summary"]["rounds"],
              "key_ms": end["summary"]["key_ms"], "complete": True,
              "trace_sha256": end["summary"]["trace_sha256"],
              "min_system_commit_mib": min(row["system"]["commit_available_mb"] for row in checkpoints),
              "handles": sorted({row["handles"] for row in checkpoints})}
    for field in ("private_mb", "ws_mb"):
        result[field] = series_stats([(row["elapsed_s"], row["process"][field]) for row in checkpoints])
        result[field + "_latter_half"] = series_stats(
            [(row["elapsed_s"], row["process"][field]) for row in latter])
    return result


def matching_prefix(first, second):
    def cases(path):
        with path.open(encoding="utf-8") as source:
            for line in source:
                row = json.loads(line)
                if row["kind"] == "case":
                    yield row

    compared = 0
    differences = []
    for index, (before, after) in enumerate(zip(cases(first), cases(second))):
        fields = ("input", "candidates", "commit", "remaining", "context", "round", "session")
        changed = [field for field in fields if before.get(field) != after.get(field)]
        if changed:
            differences.append({"index": index, "fields": changed})
        compared += 1
    return {"compared_cases": compared, "differences": differences}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    before = summarize(args.before)
    after = summarize(args.after)
    for field in ("model_sha256", "lua_sha256"):
        if before[field] != after[field]:
            raise ValueError(f"Comparison input identity mismatch: {field}")
    result = {"before": before, "after": after,
              "matching_prefix": matching_prefix(args.before, args.after)}
    if args.out.exists():
        raise FileExistsError(args.out)
    args.out.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

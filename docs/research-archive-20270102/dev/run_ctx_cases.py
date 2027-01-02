"""Run each context-replay case in its own process (fresh isolated user dir).

Usage (from the project root):
    python dev/run_ctx_cases.py <mode> <cases.json> <batch_out_name.json>

Why one process per case: committing text in a Rime session writes learning
state (nova_lm/user_freq.txt, rime_ice.userdb) in the user dir; reusing the
same process carries that state into later cases. A fresh process + fresh
temporary copy keeps every case on the same clean baseline.
"""
import json, pathlib, subprocess, sys, os

dev = pathlib.Path(__file__).resolve().parent
temp = dev / "temp"
mode = sys.argv[1]
spec_path = pathlib.Path(sys.argv[2])
batch_name = sys.argv[3]
cases = json.loads(spec_path.read_text(encoding="utf-8"))["cases"]

pid = os.getpid()
one_spec = temp / ("_one_%d.json" % pid)
one_out = "_one_%d_out.json" % pid

rows, env_hashes, edits, created = [], None, None, None
for i, case in enumerate(cases):
    one_spec.write_text(json.dumps({"cases": [case]}, ensure_ascii=False), encoding="utf-8")
    proc = subprocess.run([sys.executable, "-B", str(dev / "context_replay.py"), mode,
                           str(one_spec), one_out], capture_output=True, text=True,
                          encoding="utf-8", errors="replace", cwd=str(dev.parent))
    if proc.returncode != 0:
        print("FAILED", case.get("id"), proc.stdout[-500:], proc.stderr[-800:], flush=True)
        sys.exit(1)
    doc = json.loads((temp / one_out).read_text(encoding="utf-8"))
    row = doc["cases"][0]
    # per-process learning state should have started clean; log what the run left
    if env_hashes is None:
        env_hashes, edits, created = doc["env_hashes"], doc["edits"], doc["created"]
    elif doc["env_hashes"] != env_hashes:
        raise RuntimeError("environment changed mid-batch: " + case.get("id", ""))
    rows.append(row)
    print("[%d/%d] %s ok" % (i + 1, len(cases), case.get("id")), flush=True)

one_spec.unlink(missing_ok=True)
(temp / one_out).unlink(missing_ok=True)
out = {"mode": mode, "edits": edits, "created": created, "env_hashes": env_hashes,
       "isolation": "one fresh process and fresh temp user dir per case", "cases": rows}
(temp / batch_name).write_text(json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8")
print("wrote", str(temp / batch_name), flush=True)

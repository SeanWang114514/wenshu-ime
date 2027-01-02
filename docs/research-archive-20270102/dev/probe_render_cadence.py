import json
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "wenshu-fix-20270102" / "tests"))
import test_engine_candidate_fusion as replay
replay.__file__ = __file__

original_type = replay.CheckedEngine.type_keys
frames = []


def observed_type(engine, text):
    times = []
    for letter in text:
        times.extend(original_type(engine, letter))
        candidates = engine.cands_with_comments()
        frames.append({"key": letter, "input": engine.fn("get_input", replay.ctypes.c_char_p,
                       [replay.ctypes.c_uint64])(engine.sid).decode(),
                       "top": candidates[:6], "context": engine.prop("nova_context/text"),
                       "tree": engine.prop("nova_tree"),
                       "ready": engine.prop("nova_lm_ready")})
    return times


if os.environ.get("WENSHU_OBSERVE_KEYS") == "1":
    replay.CheckedEngine.type_keys = observed_type

result = replay.main()
if "--profile" in sys.argv:
    Path(str(sys.argv[sys.argv.index("--out") + 1]) + ".frames.json").write_text(
        json.dumps(frames, ensure_ascii=False, indent=2), encoding="utf-8")
sys.exit(result)

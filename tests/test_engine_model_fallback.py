"""Check real engine input/commit when Nova is missing, disabled, or not yet ready."""
import argparse
import ctypes
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from bench_prediction_holdout import DEFAULT_PROFILE, ROOT, apply_variant, copy_profile, overlay_repo_lua
from test_engine_selected_context import CheckedEngine


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dll", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--worker", choices=("cold", "missing", "disabled"))
    parser.add_argument("--profile", type=Path)
    args = parser.parse_args()
    if args.worker:
        engine = CheckedEngine(str(args.dll), str(args.profile))
        try:
            engine.open()
            engine.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
                engine.sid, b"ascii_mode", 0)
            ready_before = engine.prop("nova_lm_ready")
            times = engine.type_keys("nihao")
            candidates = engine.candidates()
            assert "你好" in candidates, candidates
            assert engine.select(candidates.index("你好"))
            committed = engine.take_commit()
            remaining = engine.fn("get_input", ctypes.c_char_p, [ctypes.c_uint64])(engine.sid)
            assert committed == "你好" and not remaining, (committed, remaining)
            ready_after = engine.prop("nova_lm_ready")
            if args.worker != "cold":
                assert ready_after != "1", ready_after
            args.out.write_text(json.dumps({"mode": args.worker, "ready_before": ready_before,
                "ready_after": ready_after, "candidates": candidates, "committed": committed,
                "key_times_ms": times}, ensure_ascii=False, indent=2), encoding="utf-8")
        finally:
            engine.finish()
        return 0
    args.out.mkdir(parents=True, exist_ok=True)
    for mode in ("cold", "missing", "disabled"):
        with tempfile.TemporaryDirectory(prefix="wenshu-model-fallback-") as temporary:
            root = Path(temporary)
            profile = root / "Wenshu"
            copy_profile(DEFAULT_PROFILE, profile)
            overlay_repo_lua(profile)
            overrides = {"nova_lm/learn": False, "nova_lm/user_freq": False,
                         "translator/enable_user_dict": False}
            if mode == "missing":
                overrides["nova_lm/model"] = str(root / "absent-model.gguf")
            if mode == "disabled":
                overrides["nova_lm/enabled"] = False
            apply_variant(profile, "full", overrides)
            command = [sys.executable, "-X", "utf8", str(Path(__file__).resolve()),
                "--worker", mode, "--dll", str(args.dll), "--profile", str(profile),
                "--out", str(args.out.resolve() / f"{mode}.json")]
            subprocess.run(command, cwd=ROOT, env=dict(os.environ, APPDATA=str(root),
                LOCALAPPDATA=str(root / "local")), timeout=90, check=True)
            print(f"PASS {mode}: input and complete commit", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())

"""Fresh packaged-user API smoke test; no TSF registration or desktop interaction."""
import argparse
import ctypes
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

REPO = Path(r"D:\VibeCoding\wenshu-fix-20270102")
sys.path.insert(0, str(REPO / "tests"))
from test_engine_context import Api, Traits
from test_engine_selected_context import CheckedEngine
from bench_key_latency import wait_for_model


class PackageEngine(CheckedEngine):
    def __init__(self, package, user):
        self.dll = ctypes.CDLL(str(package / "bin" / "rime.dll"))
        self.dll.rime_get_api.restype = ctypes.c_void_p
        self.ptr = ctypes.cast(self.dll.rime_get_api(), ctypes.POINTER(Api)).contents.ptr
        logs = user / "logs"
        logs.mkdir()
        traits = Traits()
        traits.data_size = ctypes.sizeof(Traits) - 4
        traits.shared_data_dir = str(package / "shared").encode("utf-8")
        traits.user_data_dir = str(user).encode("utf-8")
        traits.distribution_name = b"Wenshu"
        traits.distribution_code_name = b"wenshu"
        traits.distribution_version = b"1.1.10-test"
        traits.app_name = b"rime.packageprobe"
        traits.min_log_level = 3
        traits.log_dir = str(logs).encode("utf-8")
        traits.prebuilt_data_dir = str(user / "build").encode("utf-8")
        traits.staging_dir = str(user / "build").encode("utf-8")
        self.traits = traits
        self.sid = None
        self.fn("setup", None, [ctypes.c_void_p])(ctypes.byref(traits))
        self.fn("initialize", None, [ctypes.c_void_p])(ctypes.byref(traits))
        if self.fn("start_maintenance", ctypes.c_int, [ctypes.c_int])(1):
            self.fn("join_maintenance_thread", None, [])()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--worker", choices=("ascii", "unicode"))
    args = parser.parse_args()
    if not args.worker:
        args.out.mkdir(parents=True, exist_ok=True)
        for mode in ("ascii", "unicode"):
            subprocess.run([sys.executable, "-X", "utf8", __file__, "--package", str(args.package),
                "--out", str(args.out / f"{mode}.json"), "--worker", mode], timeout=300, check=True)
        return
    with tempfile.TemporaryDirectory(prefix="wenshu-package-110-") as temporary:
        root = Path(temporary)
        os.environ["APPDATA"] = str(root)
        os.environ["LOCALAPPDATA"] = str(root / "local")
        user = root / ("Wenshu" if args.worker == "ascii" else "中文用户文枢")
        shutil.copytree(args.package / "user", user)
        assert not (user / "nova_lm" / "gpt2.gguf").exists()
        engine = PackageEngine(args.package, user)
        try:
            assert wait_for_model(engine), "packaged GPT-2 readiness timeout"
            engine.open()
            engine.fn("set_option", None, [ctypes.c_uint64, ctypes.c_char_p, ctypes.c_int])(
                engine.sid, b"ascii_mode", 0)
            for raw, target in (("you", "有"), ("zhongzhihefasong", "终止和发送")):
                times = engine.type_keys(raw)
                candidates = engine.candidates()
                assert target in candidates, (raw, candidates)
                assert engine.prop("prediction/status") == "ok"
                assert engine.prop("nova_lm_ready") == "1"
                assert engine.select(candidates.index(target))
                assert engine.take_commit() == target
                assert not engine.fn("get_input", ctypes.c_char_p, [ctypes.c_uint64])(engine.sid)
            result = {"mode": args.worker, "fresh_user": True, "shared_model": True,
                "ready": engine.prop("nova_lm_ready"), "prediction_status": "ok",
                "last_candidates": candidates, "last_commit": target, "last_key_times_ms": times}
            args.out.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
            print(json.dumps(result, ensure_ascii=False), flush=True)
        finally:
            engine.finish()


if __name__ == "__main__":
    main()

# -*- coding: utf-8 -*-
"""真实 rime.dll 整句上下文端到端回放。

验证仓库当前 nova_context.lua + 临时 profile 配置：
1. 提交「今天天气很好，我们去公园。」后，再提交新句开头「我们」；
2. 输入目标拼音 qu 时，nova_context/text 必须包含上一整句 + 当前片段；
3. nova_lm_history 必须被 C++ nova_lm_filter 消费清空（debug 开关生效）；
4. 目标候选「去」可见并可选中上屏。

只读取当前用户目录到 ASCII 临时副本，不修改真实用户目录。
用法：python tests\\test_engine_sentence_context.py [rime.dll 路径]
"""
import ctypes
import os
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tests"))
from bench_prediction_holdout import apply_variant, copy_profile, overlay_repo_lua  # noqa: E402
from test_engine_context import Engine  # noqa: E402

DLL = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(r"C:\Program Files\Wenshu\rime.dll")
LIVE = Path(os.environ.get("APPDATA", "")) / "Wenshu"


def clear(eng):
    eng.fn("clear_composition", None, [ctypes.c_uint64])(eng.sid)


def commit_word(eng, pinyin, expected):
    eng.keys(pinyin)
    cands = eng.candidates()
    if expected not in cands:
        raise RuntimeError(f"{pinyin}: {expected!r} not in candidates {cands[:8]!r}")
    if not eng.select(cands.index(expected)):
        raise RuntimeError(f"select failed: {expected}")
    got = eng.take_commit()
    clear(eng)
    if got != expected:
        raise RuntimeError(f"{pinyin}: commit {got!r} != {expected!r}")
    return got


def commit_punct(eng, key, allowed):
    eng.keys(key)
    got = eng.take_commit()
    clear(eng)
    if got not in allowed:
        raise RuntimeError(f"punct {key!r}: commit {got!r} not in {allowed!r}")
    return got


def main():
    tmp_root = Path(tempfile.mkdtemp(prefix="wenshu_sentence_ctx_"))
    profile = tmp_root / "Wenshu"
    eng = None
    try:
        copy_profile(LIVE, profile)
        apply_variant(profile, "full", {
            "nova_lm/debug": True,
            "nova_lm/context": 96,
            "nova_lm/beam": 12,
        })
        overlay_repo_lua(profile)
        eng = Engine(str(DLL), str(profile))
        eng.open()

        pieces = []
        pieces.append(commit_word(eng, "jintian", "今天"))
        pieces.append(commit_word(eng, "tianqi", "天气"))
        pieces.append(commit_word(eng, "henhao", "很好"))
        pieces.append(commit_punct(eng, ",", ("，", ",")))
        pieces.append(commit_word(eng, "women", "我们"))
        pieces.append(commit_word(eng, "qu", "去"))
        pieces.append(commit_word(eng, "gongyuan", "公园"))
        pieces.append(commit_punct(eng, ".", (".", "。")))
        previous_sentence = "".join(pieces)

        # 新句已输入片段「我们」，此时输入目标词 qu。
        current = commit_word(eng, "women", "我们")
        eng.keys("qu")
        cands = eng.candidates()
        context = eng.context_text()
        history_left = eng.prop("nova_lm_history")
        expected = previous_sentence + current
        failures = []
        if context != expected:
            failures.append(f"context={context!r} expected={expected!r}")
        if history_left != "":
            failures.append(f"nova_lm_history not consumed: {history_left!r}")
        if "去" not in cands:
            failures.append(f"target 去 missing: {cands[:8]!r}")
        else:
            if eng.select(cands.index("去")) != 1:
                failures.append("select 去 failed")
            final = eng.take_commit()
            if final != "去":
                failures.append(f"final commit={final!r}, expected 去")
        print(f"previous_sentence={previous_sentence!r}")
        print(f"context={context!r}")
        print(f"candidates={cands[:6]!r}")
        print(f"nova_lm_history_after_apply={history_left!r}")
        if failures:
            for item in failures:
                print("FAIL", item)
            return 1
        print("PASS engine sentence context: full previous sentence + current fragment, "
              "comma preserved, C++ history hook consumed, target selected")
        return 0
    finally:
        if eng is not None:
            try:
                eng.finish()
            except Exception:
                pass
        shutil.rmtree(tmp_root, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())

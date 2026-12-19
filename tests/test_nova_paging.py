# -*- coding: utf-8 -*-
"""真实 rime.dll 翻页回归：非首页必须清掉 nova_tree/nova_tree_groups/nova_redecode，
回首页必须重建树。数据目录永远是 %TEMP% 的副本，绝不打开线上用户目录。

用法：
  python tests/test_nova_paging.py <rime.dll> [data_dir] [input]
省略 data_dir 时自动把 %APPDATA%\\Wenshu 复制到临时探针目录（排除 userdb），
并把仓库里的 nova_bridge.lua / nova_weight.lua 覆盖到副本的 lua/ 下。
"""
import os
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LUA = ROOT / "rime-sandbox" / "lua"
LIVE = Path(os.environ.get("APPDATA", "")) / "Wenshu"

sys.path.insert(0, str(ROOT / "tests"))
from test_engine_context import Engine  # noqa: E402


class PagingEngine(Engine):
    def prop(self, name):
        import ctypes
        buf = ctypes.create_string_buffer(8192)
        get = self.fn("get_property", ctypes.c_int, [ctypes.c_uint64, ctypes.c_char_p,
                                                  ctypes.c_char_p, ctypes.c_size_t])
        if not get(self.sid, name.encode(), buf, len(buf)):
            return None
        return buf.value.decode("utf-8", "replace")

    def flip(self, backward):
        import ctypes
        # 走用户真实路径：menu_processor 把纯拼音下的 -/= 转成 core.page_next/prev，
        # 页码是 Lua 侧 vmenu_page_*，不是引擎原生 change_page。
        key = ord("-") if backward else ord("=")
        return bool(self.fn("process_key", ctypes.c_int, [ctypes.c_uint64, ctypes.c_int,
                                                         ctypes.c_int])(self.sid, key, 0))


def prepare_probe():
    dst = Path(tempfile.gettempdir()) / "rime-engine-probe"
    if dst.exists():
        shutil.rmtree(dst, ignore_errors=True)
    shutil.copytree(LIVE, dst, ignore=shutil.ignore_patterns("rime_ice.userdb"))
    for name in ("nova_bridge.lua", "nova_weight.lua"):
        shutil.copy2(LUA / name, dst / "lua" / name)
    if (LUA / "nova_bridge.lua").read_bytes() != (dst / "lua" / "nova_bridge.lua").read_bytes():
        raise RuntimeError("overlay nova_bridge.lua failed")
    return dst


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    dll = Path(sys.argv[1])
    data = Path(sys.argv[2]) if len(sys.argv) > 2 else prepare_probe()
    text = sys.argv[3] if len(sys.argv) > 3 else "dazi"
    if data.resolve() == LIVE.resolve():
        print("REFUSING: data_dir is the live user directory; use a probe copy.")
        return 2

    eng = PagingEngine(str(dll), str(data))
    try:
        eng.open()
        eng.keys(text)
        page1 = eng.candidates()
        top1 = eng.prop("nova_bridge/top")
        tree1 = eng.prop("nova_tree")
        if not page1:
            raise AssertionError("no candidates for %r" % text)
        if not tree1:
            raise AssertionError("page1 built no nova_tree; probe lua/config not active")
        if eng.prop("nova_bridge/first_page") != "1":
            raise AssertionError("page1 first_page=%r" % eng.prop("nova_bridge/first_page"))

        if not eng.flip(False):
            raise AssertionError("input %r has no second page" % text)
        page2 = eng.candidates()
        if not page2 or page2 == page1:
            raise AssertionError("page2 did not advance: page2=%r" % (page2[:6],))
        for name in ("nova_tree", "nova_tree_groups", "nova_redecode"):
            val = eng.prop(name)
            if val not in (None, ""):
                raise AssertionError("page2 left C++ input %s=%r" % (name, val))
        if eng.prop("nova_bridge/top") != top1:
            raise AssertionError("page2 changed nova_bridge/top: %r -> %r" % (top1, eng.prop("nova_bridge/top")))
        if eng.prop("nova_bridge/first_page") != "0":
            raise AssertionError("page2 first_page=%r" % eng.prop("nova_bridge/first_page"))

        if not eng.flip(True):
            raise AssertionError("cannot page back to page1")
        back = eng.candidates()
        if back != page1:
            raise AssertionError("page1 after paging back changed: %r -> %r" % (page1[:6], back[:6]))
        if eng.prop("nova_bridge/first_page") != "1":
            raise AssertionError("back to page1 first_page=%r" % eng.prop("nova_bridge/first_page"))
        tree_back = eng.prop("nova_tree")
        if not tree_back:
            raise AssertionError("page1 after paging back did not rebuild nova_tree")
        if eng.prop("nova_bridge/top") != top1:
            raise AssertionError("page1 after paging back top changed")
        print("PASS nova paging: %r pages %r -> %r -> %r, tree cleared on p2 and rebuilt on p1"
              % (text, page1[:4], page2[:4], back[:4]))
        return 0
    finally:
        try:
            eng.close()
        finally:
            eng.fn("finalize", None, [])()


if __name__ == "__main__":
    sys.exit(main())

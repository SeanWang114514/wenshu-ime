"""nova_bridge.lua words_from 精确读音约束回归。

用法：python tests\\test_nova_bridge_words.py <rime.dll 路径>
"""
import ctypes
import json
import re
import sys
from pathlib import Path

DLL = Path(sys.argv[1])
ROOT = Path(__file__).resolve().parents[1]
LUA_DIR = ROOT / "rime-sandbox" / "lua"

HARNESS = r"""
package.path = "__LUADIR__/?.lua;" .. package.path
function Set(t) return t end
function Segment(start, stop) return { start = start, stop = stop } end

local RESPONSES = {}
local translator = {
  query = function(self, key, seg)
    local list = RESPONSES[key] or {}
    local i = 0
    return { iter = function() return function() i = i + 1; return list[i] end end }
  end,
}
Component = {
  Translator = function(engine, ns, name) return translator end,
}

local M = (function()
__LUA_BODY__
end)()

local function newctx(raw)
  local p = {}
  return {
    input = raw,
    props = p,
    get_property = function(_, k) local v = p[k]; if v == nil then return "" end return tostring(v) end,
    set_property = function(_, k, v) p[k] = v == nil and "" or tostring(v) end,
    get_option = function() return false end,
  }
end

local function run(raw, first_text)
  local ctx = newctx(raw)
  local env = {
    engine = { context = ctx },
    enabled = true, debug = false, penalty = 0.5, fuzzy = false,
    global_pool = true, promote = false, promote_margin = 0,
    promote_min = 2, promote_min_blocks = 2,
  }
  local cs = {
    { text = first_text, type = "sentence", quality = 0.0, start = 0, _end = #raw, comment = "" },
  }
  local i = 0
  local input = { iter = function() return function() i = i + 1; return cs[i] end end }
  local out = {}
  yield = function(c) out[#out + 1] = c end
  M.func(input, env)
  return ctx.props["nova_tree"] or ""
end

local function has(tree, word, label)
  assert(tree:find(word, 1, true) ~= nil, label .. ": missing " .. word .. " in [" .. tree .. "]")
end

local function lacks(tree, word, label)
  assert(tree:find(word, 1, true) == nil, label .. ": unexpected " .. word .. " in [" .. tree .. "]")
end

__TESTS__
"""

TESTS = r'''
-- 1) xiang ge 查询到的模糊派生词 献歌/弦歌（［xian ge］）不得进入 GPT-2 词树
do
  RESPONSES["xiang ge"] = {
    { text = "献歌", type = "phrase", quality = 2.34, comment = "［xian ge］" },
    { text = "弦歌", type = "phrase", quality = 2.33, comment = "［xian ge］" },
    { text = "像个", type = "phrase", quality = 2.34, comment = "［xiang ge］" },
    { text = "想个", type = "phrase", quality = 2.33, comment = "［xiang ge］" },
    { text = "相隔", type = "phrase", quality = 2.32, comment = "［xiang ge］" },
  }
  RESPONSES["ge"] = {
    { text = "歌", type = "phrase", quality = 3.0, comment = "［ge］" },
    { text = "个", type = "phrase", quality = 2.9, comment = "［ge］" },
  }
  local tree = run("xiangge", "像个")
  lacks(tree, "献歌", "fuzzy xian ge must be filtered")
  lacks(tree, "弦歌", "fuzzy xian ge must be filtered")
  has(tree, "像个", "exact xiang ge kept")
  has(tree, "想个", "exact xiang ge kept")
end

-- 2) ü/u:/u 拼写归一：lü、lv 都算 lv，lu 必须是另一读音被拒绝
do
  RESPONSES["lv"] = {
    { text = "绿", type = "phrase", quality = 3.0, comment = "［lü］" },
    { text = "律", type = "phrase", quality = 2.9, comment = "［lv］" },
    { text = "路", type = "phrase", quality = 2.8, comment = "［lu］" },
  }
  local tree = run("lv", "绿")
  has(tree, "绿", "ü normalized to v")
  has(tree, "律", "lv kept")
  lacks(tree, "路", "lu mismatch rejected")
end

-- 3) 注释缺拼音时保持兼容放行；有拼音但读音不符仍拒绝
do
  RESPONSES["xiang"] = {
    { text = "像", type = "phrase", quality = 3.0, comment = "［xiang］" },
    { text = "先", type = "phrase", quality = 2.9, comment = "［xian］" },
    { text = "香", type = "phrase", quality = 2.8, comment = "" },
  }
  local tree = run("xiang", "像")
  has(tree, "像", "exact xiang kept")
  has(tree, "香", "comment without pinyin tolerated")
  lacks(tree, "先", "mismatched xian rejected")
end
'''


def run_lua(block: str):
    source = (HARNESS
              .replace("__LUADIR__", json.dumps(str(LUA_DIR).replace("\\", "/"))[1:-1])
              .replace("__LUA_BODY__", (LUA_DIR / "nova_bridge.lua").read_text(encoding="utf-8-sig"))
              .replace("__TESTS__", block))
    lib = ctypes.CDLL(str(DLL.resolve()))
    lib.luaL_newstate.restype = ctypes.c_void_p
    lib.luaL_openlibs.argtypes = [ctypes.c_void_p]
    lib.luaL_loadstring.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
    lib.lua_pcallk.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int,
                               ctypes.c_int, ctypes.c_ssize_t, ctypes.c_void_p]
    lib.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
    lib.lua_tolstring.restype = ctypes.c_char_p
    lib.lua_close.argtypes = [ctypes.c_void_p]
    state = lib.luaL_newstate()
    lib.luaL_openlibs(state)
    try:
        code = source.encode("utf-8")
        if lib.luaL_loadstring(state, code) != 0:
            raise RuntimeError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
        if lib.lua_pcallk(state, 0, 0, 0, 0, None) != 0:
            raise AssertionError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
    finally:
        lib.lua_close(state)


def main():
    blocks = [b for b in re.split(r"(?m)^(?=-- \d+\))", TESTS) if b.strip()]
    for block in blocks:
        run_lua(block)
    print("PASS nova_bridge words: exact pinyin excludes fuzzy words, ü normalization, comment compat")


if __name__ == "__main__":
    main()

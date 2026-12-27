"""fuzzy_filter.lua 前缀/局部候选模糊音过滤回归。

用法：python tests\\test_fuzzy_filter.py <rime.dll 路径>
"""
import ctypes
import re
import sys
import tempfile
from pathlib import Path

DLL = Path(sys.argv[1])
LUA = Path(__file__).resolve().parents[1] / "rime-sandbox" / "lua" / "fuzzy_filter.lua"
TMP = Path(tempfile.mkdtemp(prefix="fuzzy_filter_test_"))

HARNESS = r"""
local USER_DIR = "__USER_DIR__"
rime_api = { get_user_data_dir = function() return USER_DIR end }
local M = (function()
__LUA_BODY__
end)()

local function write_cfg(text)
  local f = assert(io.open(USER_DIR .. "/fuzzy-settings.txt", "w"))
  f:write(text)
  f:close()
end

local function cand(text, comment, start, finish, typ)
  local c = {
    text = text, comment = comment, type = typ or "phrase",
    quality = 2.2, start = start, _end = finish, preedit = "",
  }
  c.get_genuine = function(self) return self end
  return c
end

local function run(raw, cands)
  local ctx = { input = raw }
  local env = { engine = { context = ctx } }
  local i, out = 0, {}
  local input = { iter = function() return function() i = i + 1; return cands[i] end end }
  yield = function(c) out[#out + 1] = c end
  M.func(input, env)
  return out
end

local function names(out)
  local t = {}
  for i, c in ipairs(out) do t[i] = c.text end
  return table.concat(t, ",")
end

local function eq(got, want, label)
  assert(got == want, label .. ": got [" .. tostring(got) .. "] want [" .. tostring(want) .. "]")
end

__TESTS__
"""

TESTS = r'''
-- 1) 关闭 ian_iang：输入中段的前缀候选献歌也必须按自身范围对齐并被隐藏
do
  write_cfg("nasal=true\nnasal_ian_iang=false\n")
  local out = run("xianggefangan", {
    cand("献歌", "［xian ge］", 0, 7),
    cand("像个", "［xiang ge］", 0, 7),
    cand("献歌方案", "［xian ge fang an］", 0, 13),
    cand("方案", "［fang an］", 7, 13),
  })
  eq(names(out), "像个,方案", "prefix fuzzy candidate hidden")
end

-- 2) 非零起点候选：候选区间 2..9 也要按上下文对齐后隐藏
do
  write_cfg("nasal=true\nnasal_ian_iang=false\n")
  local out = run("woxianggefangan", {
    cand("我", "［wo］", 0, 2),
    cand("献歌", "［xian ge］", 2, 9),
    cand("像个", "［xiang ge］", 2, 9),
    cand("方案", "［fang an］", 9, 15),
  })
  eq(names(out), "我,像个,方案", "non-zero-range fuzzy candidate hidden")
end

-- 3) 总开关开启且该韵母对开启：前缀模糊候选不消失，但移到精确候选之后并带内联标注
do
  write_cfg("nasal=true\nnasal_ian_iang=true\n")
  local out = run("xianggefangan", {
    cand("献歌", "［xian ge］", 0, 7),
    cand("像个", "［xiang ge］", 0, 7),
  })
  eq(names(out), "像个,献歌", "fuzzy candidate ordered after exact")
  assert(out[2].comment:sub(1, 1) == "\2", "fuzzy candidate carries inline marker")
  assert(out[2].comment:find("1:xian", 1, true) ~= nil, "marker includes real syllable")
end

-- 4) 总开关关闭：区间内模糊候选全部丢弃，精确候选保留
do
  write_cfg("nasal=false\n")
  local out = run("xianggefangan", {
    cand("献歌", "［xian ge］", 0, 7),
    cand("像个", "［xiang ge］", 0, 7),
    cand("方案", "［fang an］", 7, 13),
  })
  eq(names(out), "像个,方案", "master off drops prefix fuzzy candidate")
end
'''


def run_lua(block: str):
    import json

    source = (HARNESS
              .replace("__USER_DIR__", json.dumps(str(TMP).replace("\\", "/"))[1:-1])
              .replace("__LUA_BODY__", LUA.read_text(encoding="utf-8-sig"))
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
    print("PASS fuzzy_filter: partial-range alignment, hidden/annotated fuzzy candidates, master off")


if __name__ == "__main__":
    main()

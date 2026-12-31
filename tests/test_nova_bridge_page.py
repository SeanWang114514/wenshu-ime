"""nova_bridge.lua 翻页状态回归（不启动输入法）。

验证 filters 顺序里 menu_filter 先切片带来的问题：第 2 页首候选不是引擎首候选，
bridge 必须原样放行，且不得改写 nova_bridge/top、nova_tree 或 nova_bridge/first_page=0。

用法：python tests\test_nova_bridge_page.py <rime.dll 路径> [nova_bridge.lua 路径]
"""
import ctypes
import sys
from pathlib import Path

DLL = Path(sys.argv[1])
LUA = (Path(sys.argv[2]) if len(sys.argv) > 2 else
       Path(__file__).resolve().parents[1] / "rime-sandbox" / "lua" / "nova_bridge.lua")

HARNESS = r"""
package.path = "LUADIR\\?.lua;" .. package.path
local M = (function()
LUA_BODY
end)()

local function newctx(raw, props, page)
  local p = props or {}
  return {
    input = raw,
    get_property = function(_, k) local v = p[k]; if v == nil then return "" end return tostring(v) end,
    set_property = function(_, k, v) p[k] = v end,
    get_option = function(_, k) return k == ("vmenu_page_" .. tostring(page or 0)) end,
    props = p,
  }
end

local function run(raw, texts, props, page, seed, range)
  local ctx = newctx(raw, props, page)
  if range then
    ctx.composition = { back = function() return { start = range[1], _end = range[2] } end }
  end
  local env = { enabled = false, debug = false, engine = { context = ctx } }
  for k, v in pairs(seed or {}) do env[k] = v end
  local i, out = 0, {}
  local input = { iter = function() return function() i = i + 1; if texts[i] then return { text = texts[i] } end end end }
  yield = function(c) out[#out + 1] = c.text end
  M.func(input, env)
  return out, ctx, env
end

local props = { ["nova_bridge/top"] = "一样", ["nova_tree"] = "TREE",
                ["nova_tree_groups"] = "G", ["nova_redecode"] = "0:2:x",
                ["nova_pins"] = "PIN", ["nova_sel"] = "1" }
local out = run("yiyang", { "别的", "候选" }, props, 1)
assert(table.concat(out, ",") == "别的,候选", "page2 must pass candidates through: " .. table.concat(out, ","))
assert(props["nova_bridge/top"] == "一样", "page2 must keep nova_bridge/top")
assert(props["nova_tree"] == "", "page2 must clear nova_tree for C++")
assert(props["nova_tree_groups"] == "", "page2 must clear nova_tree_groups for C++")
assert(props["nova_redecode"] == "", "page2 must clear nova_redecode for C++")
assert(props["nova_pins"] == "PIN" and props["nova_sel"] == "1",
       "page2 must keep pins and focused block")
assert(props["nova_bridge/first_page"] == "0", "page2 must record first_page=0")

-- 对照组：同 raw/sig 且 tree 非空时 same_input 早退，不刷新 _last_input。
local props_same = { ["nova_bridge/top"] = "一样", ["nova_tree"] = "TREE" }
local out_same, _, env_same = run("yiyang", { "一样", "备选" }, props_same, 0,
                                  { _last_sig = "yiyang||0", _last_input = "OLD" })
assert(env_same._last_input == "OLD", "non-empty tree must take same_input early return")
assert(table.concat(out_same, ",") == "一样,备选", "same_input passes candidates through")

-- 回到首页：tree 已被清空，即使 raw/sig 仍是上一轮，也必须重走建树而不是
-- same_input 早退。enabled=false 下无法造树，用 env._last_input 被刷新证明走的是
-- 重建分支（same_input 分支在 :940 直接 return，不会写 _last_input）。
local props2 = { ["nova_bridge/top"] = "一样", ["nova_tree"] = "" }
out, _, env_rebuild = run("yiyang", { "一样", "备选" }, props2, 0,
                          { _last_sig = "yiyang||0", _last_input = "OLD" })
assert(env_rebuild._last_input == "yiyang", "empty nova_tree must bypass same_input and rebuild")
assert(table.concat(out, ",") == "一样,备选", "page1 keeps order: " .. table.concat(out, ","))
assert(props2["nova_bridge/first_page"] == "1", "page1 must record first_page=1")
assert(props2["nova_bridge/top"] == "一样", "page1 stores engine top")

local props3 = {}
run("nvzi", { "x" }, props3, 2)
assert(props3["nova_bridge/first_page"] == "0" and props3["nova_bridge/top"] == nil
       and props3["nova_tree"] == "" and props3["nova_redecode"] == "",
       "cold page2 writes no engine top and clears C++ inputs")

local stale = { ["nova_tree"] = "0a0\t0\t7\tybdm\t有点\31" .. "0" }
local suffix, _, suffix_env = run("youdian", { "点", "电" }, stale, 0,
  { _last_sig = "youdian||0", _last_input = "youdian", _last_start = 0, _last_end = 7 }, {3, 7})
assert(stale["nova_tree"] == "", "selected suffix must not reuse whole-input tree")
assert(stale["nova_redecode"] == "3:7:youdian", "scope switch invalidates native sentence carry")
assert(stale["nova_bridge/top"] == "点", "selected suffix stores current engine top")
assert(suffix_env._last_sig == "youdian||0|3:7", "cache signature includes candidate scope")
assert(table.concat(suffix, ",") == "点,电", "scope switch preserves candidates")

local middle = { ["nova_tree"] = "TREE" }
run("youdian", { "有", "又" }, middle, 0,
    { _last_sig = "youdian||0", _last_input = "youdian", _last_start = 0, _last_end = 7 }, {0, 3})
assert(middle["nova_tree"] == "", "caret-only scope switch invalidates whole-input tree")
return 0
"""


def main():
    lib = ctypes.CDLL(str(DLL))
    lib.luaL_newstate.restype = ctypes.c_void_p
    lib.luaL_openlibs.argtypes = [ctypes.c_void_p]
    lib.luaL_loadstring.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
    lib.lua_pcallk.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int,
                               ctypes.c_int, ctypes.c_ssize_t, ctypes.c_void_p]
    lib.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
    lib.lua_tolstring.restype = ctypes.c_char_p
    lib.lua_close.argtypes = [ctypes.c_void_p]
    source = HARNESS.replace("LUA_BODY", LUA.read_text(encoding="utf-8-sig")).replace(
        "LUADIR", str(LUA.parent).replace("\\", "\\\\"))
    state = lib.luaL_newstate()
    lib.luaL_openlibs(state)
    try:
        code = source.encode("utf-8")
        result = lib.luaL_loadstring(state, code)
        if result != 0:
            raise RuntimeError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
        result = lib.lua_pcallk(state, 0, 0, 0, 0, None)
        if result != 0:
            raise AssertionError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
    finally:
        lib.lua_close(state)
    print("PASS nova_bridge: page-2 clears C++ tree/redecode and keeps top/pins, "
          "page-1 with empty tree rebuilds, cold page-2 writes nothing")


if __name__ == "__main__":
    main()

"""num_live_proc.lua 数字直接上屏回归测试。

覆盖：1/2 位数字直接上屏且不留 composition；3 位命中仍进入 ghost 候选；
遗留纯数字 composition 被清理；ascii_mode 放行。

优先用 lupa；未安装时回退到 rime.dll + ctypes。
用法：python tests\test_num_live_digit.py [rime.dll 路径]
"""
import sys
from pathlib import Path

LUA = (Path(sys.argv[2]) if len(sys.argv) > 2 else
       Path(__file__).resolve().parents[1] / "rime-sandbox" / "lua" / "num_live_proc.lua")

HARNESS = r"""package.preload['num_live_data'] = function()
  local function hits(buf) if buf == '131' or buf == '123' then return {'hit'} end return {} end
  -- 生产环境 num_live_proc 用 D.common(buf)（与 num_live_trans 同源）；query 保留给旧断言。
  return {query = hits, common = hits}
end
NUM_LIVE = nil
local M = (function()
__LUA__
end)()
local function new_ctx(input, ascii)
  local ctx = {input = input or '', clears = 0, props = {}}
  function ctx:clear() self.input = ''; self.clears = self.clears + 1 end
  function ctx:set_property(k, v) self.props[k] = v end
  function ctx:get_property(k) return self.props[k] or '' end
  function ctx:get_option(k) return ascii == true end
  ctx.selected = nil
  function ctx:get_selected_candidate() return self.selected end
  return ctx
end
local function run(keys, init_input, ascii, init_buf)
  NUM_LIVE = {buf = init_buf or ''}
  local ctx = new_ctx(init_input, ascii)
  ctx.props.num_live_buf = init_buf or ""
  local committed = {}
  local engine = {context = ctx, commit_text = function(_, t) committed[#committed+1] = t end}
  local env = {engine = engine}
  local res = {}
  for _, code in ipairs(keys) do
    local key = {keycode = code, release = function() return false end,
      ctrl = function() return false end, alt = function() return false end,
      super = function() return false end, shift = function() return false end}
    res[#res+1] = M(key, env)
    assert(ctx.input == '', 'keydown must not create composition')
    key.release = function() return true end
    M(key, env)
  end
  return table.concat(committed, ''), ctx.input, ctx.clears, table.concat(res, ',')
end
local function eq(got, want, label)
  assert(got == want, label .. ': got [' .. tostring(got) .. '] want [' .. tostring(want) .. ']')
end
local ZW = string.rep('\226\128\139', 3)

-- 1) 单个数字直接上屏、无候选残留
local c, inp, cl, rc = run({0x31}, '', false)
eq(c, '1', 'single commit'); eq(inp, '', 'single input cleared'); eq(cl > 0, true, 'single clears')

-- 2) 两位数字逐个直接上屏、无候选残留
c, inp, cl, rc = run({0x31, 0x32}, '', false)
eq(c, '12', 'two digits commit'); eq(inp, '', 'two digits input cleared'); eq(rc, '1,1', 'two digits return')

-- 3) 三位命中：数字上屏且保留 ghost 候选
c, inp, cl, rc = run({0x31, 0x33, 0x31}, '', false)
eq(c, '131', 'three digits commit'); eq(inp, ZW, 'three digits ghost'); eq(rc, '1,1,1', 'three digits return')

-- 3b) 三位无命中：数字仍完整上屏，无 ghost 或占位候选
c, inp, cl, rc = run({0x37, 0x37, 0x37}, '', false)
eq(c, '777', 'no-hit digits commit'); eq(inp, '', 'no-hit digits clear')

-- 4) 遗留纯数字 composition 被清理，不产生「原始输入」候选
c, inp, cl, rc = run({0x33}, '12', false)
eq(c, '3', 'leftover commit'); eq(inp, '', 'leftover no ghost'); eq(cl > 0, true, 'leftover clears')

-- 4b) composition 已消失但模块级 buf 还留着：必须重置，不能和下一串数字拼起来
c, inp, cl, rc = run({0x39}, '', false, '777777777777')
eq(c, '9', 'stale buf no merge'); eq(inp, '', 'stale buf reset')

-- 5) ascii_mode 放行：不接管、不上屏
c, inp, cl, rc = run({0x31}, '', true)
eq(c, '', 'ascii no commit'); eq(inp, '', 'ascii input untouched'); eq(rc, '2', 'ascii passthrough')

-- 5b) Ctrl+Shift+数字由 key_binder 处理，不得被数字直上屏处理器吞掉
NUM_LIVE = {buf = ''}
local ctx5b = new_ctx('', false)
local committed5b = {}
local engine5b = {context = ctx5b, commit_text = function(_, t) committed5b[#committed5b+1] = t end}
local key5b = {keycode = 0x31, release = function() return false end,
  ctrl = function() return true end, alt = function() return false end,
  super = function() return false end, shift = function() return true end}
local r5b = M(key5b, {engine = engine5b})
eq(table.concat(committed5b, ''), '', 'modified digit not committed')
eq(NUM_LIVE.buf, '', 'modified digit does not change numeric buffer')
eq(r5b, 2, 'modified digit passes to key binder')

-- 6) ghost 上继续输入无命中：立即清理，不残留零宽串
c, inp, cl, rc = run({0x32}, ZW, false)
eq(c, '2', 'after ghost commit'); eq(inp, '', 'after ghost cleared')
-- 7) 无匹配收藏词时按空格：只关闭零宽 composition，不制造或提交占位候选
NUM_LIVE = {buf = '777'}
local ctx7 = new_ctx(ZW, false)
local committed7 = {}
local engine7 = {context = ctx7, commit_text = function(_, t) committed7[#committed7+1] = t end}
local r7 = M({keycode = 0x20, release = function() return false end,
  ctrl = function() return false end, alt = function() return false end,
  super = function() return false end, shift = function() return false end}, {engine = engine7})
eq(table.concat(committed7, ''), '', 'no-hit space commits nothing')
eq(ctx7.input, '', 'no-hit space clears ghost')
eq(r7, 1, 'no-hit space consumed')

-- 8) ghost 上按空格：只收尾，不自动展开常用词
NUM_LIVE = {buf = '131'}
local ctx8 = new_ctx(ZW, false)
ctx8.props.num_live_buf = '131'
ctx8.selected = {text = '22500717', type = 'num_live'}
local committed8 = {}
local engine8 = {context = ctx8, commit_text = function(_, t) committed8[#committed8+1] = t end}
local r8 = M({keycode = 0x20, release = function() return false end,
  ctrl = function() return false end, alt = function() return false end,
  super = function() return false end, shift = function() return false end}, {engine = engine8})
eq(table.concat(committed8, ''), '', 'space must not expand favorite')
eq(r8, 1, 'favorite space consumed')

print('PASS num_live_proc: direct digit commit, no residual composition, ghost hits, ascii passthrough, echo/favorite space dispatch')

""".replace("__LUA__", LUA.read_text(encoding="utf-8-sig"))

BRIDGE = Path(__file__).resolve().parents[1] / "rime-sandbox" / "lua" / "nova_bridge.lua"
BRIDGE_HARNESS = r"""
package.path = "__LUA_DIR__/?.lua;" .. package.path
package.preload["nova_bridge_table"] = function() return {code = {}, freq = {}} end
local bridge = (function()
__BRIDGE__
end)()
local ZW3 = string.rep("\226\128\139", 3)
local function ctx_for(buf)
  local ctx = {input = ZW3, props = {num_live_buf = buf}}
  function ctx:get_property(k) return self.props[k] or "" end
  function ctx:set_property(k, v) self.props[k] = v end
  return ctx
end
local function source(candidates)
  return {iter = function()
    local i = 0
    return function() i = i + 1; return candidates[i] end
  end}
end
local emitted = {}
yield = function(c) emitted[#emitted + 1] = c end
local favorite = {type = "num_live", text = "13122500717"}
local ctx = ctx_for("131")
bridge.func(source({favorite}), {engine = {context = ctx}})
assert(#emitted == 1 and emitted[1] == favorite, "number favorite must pass through unchanged")
assert(ctx.props["nova_bridge/top"] == "", "numeric ghost must clear the Nova top marker")
emitted = {}
local nohit = ctx_for("777")
bridge.func(source({}), {engine = {context = nohit}})
assert(#emitted == 0, "no-match numeric input must not create a raw-input placeholder")
print("PASS nova_bridge: numeric ghosts pass through favorites and never synthesize raw-input candidates")
""".replace("__BRIDGE__", BRIDGE.read_text(encoding="utf-8-sig")).replace("__LUA_DIR__", BRIDGE.parent.as_posix())

TRANS = Path(__file__).resolve().parents[1] / "rime-sandbox/lua/num_live_trans.lua"
TRANS_HARNESS = r"""
package.loaded["num_live_data"] = {common = function() return {
  {text = "13122500717"}, {text = "张三"}, {text = "1314"},
  {text = "1311314"}, {text = "1 · % █ \\ :"},
} end}
local trans = (function()
__TRANS__
end)()
Candidate = function(typ, start, finish, text, comment)
  return {type = typ, text = text, comment = comment}
end
local props = {num_live_buf = "131", wenshu_num_display_v1 = "1"}
local env = {engine = {context = {get_property = function(_, k) return props[k] or "" end}}}
local result = {}
yield = function(candidate) result[#result + 1] = candidate end
local ghost = string.rep("\226\128\139", 3)
local function check(displays)
  result = {}
  trans.func(ghost, {start = 0, _end = #ghost}, env)
  assert(#result == 5, "all numeric favourites preserved")
  local full = {"13122500717", "张三", "1314", "1311314", "1 · % █ \\ :"}
  local tails = {"22500717", "张三", "4", "1314", "1 · % █ \\ :"}
  for i, candidate in ipairs(result) do
    assert(candidate.text == tails[i], "selection text must not change")
    local wanted = displays and ("\31NL1:" .. #full[i] .. ":" .. full[i]) or ""
    assert(candidate.comment == wanted, "display metadata must use exact UTF-8 byte length")
  end
end
check(true)
props.wenshu_num_display_v1 = ""
check(false)
print("PASS num_live_trans: complete display metadata, mixed favourites, repeated prefix, old-client fallback")
""".replace("__TRANS__", TRANS.read_text(encoding="utf-8-sig"))

def full_harness():
    return HARNESS + BRIDGE_HARNESS + TRANS_HARNESS

def run_with_lupa():
    import lupa
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(full_harness())

def run_with_rime():
    import ctypes
    lib = ctypes.CDLL(str(Path(sys.argv[1]).resolve()))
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
        code = full_harness().encode("utf-8")
        if lib.luaL_loadstring(state, code) != 0:
            raise RuntimeError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
        if lib.lua_pcallk(state, 0, 0, 0, 0, None) != 0:
            raise AssertionError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
    finally:
        lib.lua_close(state)

def main():
    try:
        import lupa  # noqa: F401
    except ImportError:
        if len(sys.argv) < 2:
            raise SystemExit("need rime.dll path when lupa is not installed")
        run_with_rime()
    else:
        run_with_lupa()

if __name__ == "__main__":
    main()

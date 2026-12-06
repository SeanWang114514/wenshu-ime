"""nova_weight.lua 单元测试。

用 ctypes 加载 rime.dll 里的 Lua，把 nova_weight.lua 当普通模块跑：
伪造 engine.context / engine.schema.config / 候选迭代器，只验证排序规则本身。
不启动输入法、不碰用户目录（freq/log 路径由配置指向临时文件）。

用法：python tests\test_nova_weight.py <rime.dll 路径> [nova_weight.lua 路径]
"""
import ctypes
import sys
import tempfile
from pathlib import Path

DLL = Path(sys.argv[1])
LUA = (Path(sys.argv[2]) if len(sys.argv) > 2 else
       Path(__file__).resolve().parents[1] / "rime-sandbox" / "lua" / "nova_weight.lua")

TMP = Path(tempfile.mkdtemp(prefix="nova_weight_test_"))
FREQ = TMP / "user_freq.txt"
LOG = TMP / "nova_weight.log"

# ---------------------------------------------------------------- Lua 外壳
HARNESS = r'''
package.preload.vmenu_core = nil
local CFG = {}
local M = (function()
LUA_BODY
end)()

local function config()
  return {
    get_bool = function(_, k) local v = CFG[k]; if type(v) == "boolean" then return v end end,
    get_int = function(_, k) local v = CFG[k]; if type(v) == "number" then return math.floor(v) end end,
    get_double = function(_, k) local v = CFG[k]; if type(v) == "number" then return v end end,
    get_string = function(_, k) local v = CFG[k]; if type(v) == "string" then return v end end,
  }
end

local function newctx(raw, props)
  local p = props or {}
  return {
    input = raw,
    get_property = function(_, k) local v = p[k]; if v == nil then return "" end return tostring(v) end,
    set_property = function(_, k, v) p[k] = v end,
    props = p,
  }
end

local function cand(text, quality)
  return { text = text, quality = quality or 0 }
end

-- 跑一次过滤；返回 (输出文本数组, ctx)
local function run(raw, cands, pre, ctxprops, cfg_overrides)
  for k in pairs(CFG) do CFG[k] = nil end
  CFG["nova_weight/freq_path"] = FREQ
  CFG["nova_weight/log_path"] = LOG
  CFG["nova_weight/base"] = 2.28
  CFG["nova_weight/margin"] = 0.0
  CFG["nova_weight/single_syllable_base"] = -1e9
  CFG["nova_weight/single_freq_weight"] = 0.08
  CFG["nova_weight/word_freq_weight"] = 0.02
  CFG["nova_weight/de_context"] = true
  if cfg_overrides then
    for k, v in pairs(cfg_overrides) do CFG[k] = v end
  end
  local ctx = newctx(raw, ctxprops)
  if pre ~= nil and pre ~= "" then ctx.props["nova_bridge/top"] = pre end
  local env = { engine = { context = ctx, schema = { config = config() } } }
  local i = 0
  local out = {}
  local input = { iter = function()
    return function()
      i = i + 1
      return cands[i]
    end
  end }
  yield = function(c) out[#out + 1] = c.text end
  M.func(input, env)
  return out, ctx
end

local function join(t) return table.concat(t, ",") end
local function eq(got, want, label)
  assert(join(got) == want, label .. ": got [" .. join(got) .. "] want [" .. want .. "]")
end
local passed = 0

-- 1) 特殊输入原样放行
local out = run("123", { cand("1"), cand("一") }, "")
eq(out, "1,一", "special input passthrough")

-- 2) 单音节被 Nova 改写：Nova 候选必须被压下去
out = run("ji", { cand("及", 0), cand("机", 2.29), cand("记", 2.25) }, "机")
eq(out, "机,及,记", "single syllable keeps engine order")

-- 3) 多音节改写：常规候选 quality 2.29 > 2.28 才反超
out = run("jintian", { cand("今天天气", 0), cand("今天", 2.29) }, "今天")
eq(out, "今天,今天天气", "multi syllable rival above base promotes")
out = run("jintian", { cand("今天天气", 0), cand("今天", 2.20) }, "今天")
eq(out, "今天天气,今天", "multi syllable rival below base stays")

-- 4) 用户词（custom_phrase ≈ 99.5）永远反超 Nova
out = run("jintian", { cand("今天天气", 0), cand("今天", 99.5) }, "今天")
eq(out, "今天,今天天气", "user word outranks nova")

-- 5) 用户词频加成能打破 2.28 的平衡（2.20 + 0.02*ln(101) = 2.2923）
out = run("ceshi", { cand("测试一下", 0), cand("测试", 2.20) }, "测试")
eq(out, "测试一下,测试", "no freq file means no bonus")
FREQ_WRITE("测试\t100\n")
out = run("ceshi", { cand("测试一下", 0), cand("测试", 2.20) }, "测试")
eq(out, "测试,测试一下", "freq bonus breaks the tie")
-- 加成封顶：freq_cap=0 时彻底关掉加成
out = run("ceshi", { cand("测试一下", 0), cand("测试", 2.20) }, "测试",
          nil, { ["nova_weight/freq_cap"] = 0.0 })
eq(out, "测试一下,测试", "freq_cap=0 disables bonus")
-- 单字加成更强（0.08）：count=40 时 0.08*ln41=0.297 能反超，
-- 若误按多字系数 0.02 算只有 0.074，反超不了 → 专门盯这个回归
FREQ_WRITE("机\t40\n")
out = run("ji", { cand("及", 0), cand("机", 2.20) }, "机")
eq(out, "机,及", "single char freq uses single_freq_weight")

-- 6) 幂等：同一个 ctx 连跑两次，结果必须一致（回归：缓存把上轮首候选当成 Nova）
local ctxprops = {}
local first = run("jintian", { cand("今天天气", 0), cand("今天", 2.29) }, "今天", ctxprops)
local second = run("jintian", { cand("今天天气", 0), cand("今天", 2.29) }, "今天", ctxprops)
eq(first, "今天,今天天气", "first pass promotes")
eq(second, "今天,今天天气", "second pass is idempotent")
-- 未改写时也要把 rewritten 标志写对（wenshu_pin 的「文枢」不是 Nova 改写）
out = run("jintian", { cand("今天", 2.20), cand("今天天气", 2.1) }, "今天", ctxprops)
eq(out, "今天,今天天气", "no rewrite keeps order")

-- 7) de 上下文：动词后得 / 副词后地 / 代词后的
out = run("de", { cand("的"), cand("得"), cand("地") }, "", { ["nova_context/text"] = "跑" })
eq(out, "得,的,地", "verb + de -> 得")
out = run("de", { cand("的"), cand("得"), cand("地") }, "", { ["nova_context/text"] = "慢慢" })
eq(out, "地,的,得", "adverb + de -> 地")
out = run("de", { cand("的"), cand("得"), cand("地") }, "", { ["nova_context/text"] = "我" })
eq(out, "的,得,地", "pronoun + de -> 的")
out = run("de", { cand("的"), cand("得"), cand("地") }, "", { ["nova_context/text"] = "跑的" })
eq(out, "的,得,地", "already has particle -> unchanged")
-- 多音节 ……de：按候选末尾的助词重排
out = run("paode", { cand("跑的", 2.20), cand("跑得", 2.20), cand("跑地", 2.10) }, "跑的",
          { ["nova_context/text"] = "跑" })
eq(out, "跑得,跑的,跑地", "multi syllable de tail reorder")
-- 超出 de_window 的长尾不动
out = run("paode", { cand("跑的", 2.20), cand("a", 2.0), cand("b", 2.0), cand("c", 2.0),
                     cand("d", 2.0), cand("e", 2.0), cand("跑得", 2.19) }, "跑的",
          { ["nova_context/text"] = "跑" })
eq(out, "跑的,a,b,c,d,e,跑得", "de_window keeps long tail in place")

-- 8) 边界：空候选 / 无配置异常
out = run("ji", {}, "")
eq(out, "", "empty candidate list")
out = run("ji", { cand("机", 2.2) }, "")
eq(out, "机", "single candidate")
out = run("nosuch", { cand("x", 0) }, "y")
eq(out, "x", "no nova top recorded")

return passed
'''.replace("LUA_BODY", LUA.read_text(encoding="utf-8-sig"))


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

    FREQ.write_text("", encoding="utf-8")
    source = HARNESS.replace(
        'local CFG = {}',
        'local CFG = {}\n'
        'local FREQ = "' + str(FREQ).replace("\\", "\\\\") + '"\n'
        'local LOG = "' + str(LOG).replace("\\", "\\\\") + '"\n'
        'local FREQ_WRITE = function(text)\n'
        '  local f = io.open(FREQ, "w")\n'
        '  assert(f, "cannot write " .. FREQ)\n'
        '  f:write(text); f:close()\n'
        'end')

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
    print("PASS nova_weight: scoring base/margin, single-syllable guard, user-word and "
          "freq overrides, freq_cap, idempotent re-entry, de-context 的/得/地 (single+multi), "
          "de_window, empty/none edge cases")


if __name__ == "__main__":
    main()
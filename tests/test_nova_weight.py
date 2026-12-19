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
package.path = "LUADIR\\?.lua;" .. package.path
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

-- ShadowCandidate stub：nova_weight 的幻觉字回退用它重建引擎原首候选
ShadowCandidate = function(c, typ, text, comment)
  return { text = text, quality = c.quality, comment = comment, type = typ }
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

-- 2b) 上文 bigram 胜出候选（predict_context/winner）在单音节时不能被推翻。
--     用户场景：上屏「一」后输入 ge，词典序是 各 个 哥 歌，上文说 个（P(个|一)=0.105）。
local WIN = { ["predict_context/winner"] = "个", ["predict_context/score"] = "0.10510" }
-- Nova 改写后的候选序：哥 各 个 歌（Nova 把 哥 提到第一，quality 仍是词典序的）
local GE = { cand("哥", 0.9), cand("各", 1.0), cand("个", 0.95), cand("歌", 0.85) }
out = run("ge", GE, "个", WIN)
eq(out, "个,各,哥,歌", "context winner outranks revived regular candidate")
-- 关掉开关回到旧行为（线上可一键回退）
out = run("ge", GE, "个", WIN, { ["nova_weight/context_win"] = false })
eq(out, "各,哥,个,歌", "context_win=false restores old order")
-- 未改写分支同样要兜住：引擎首候选已是上文胜出者，但常规 quality 更高时会把它挤下去
out = run("ge", { cand("个", 0.95), cand("各", 1.0), cand("哥", 0.9) }, "个", WIN)
eq(out, "个,各,哥", "context winner survives the no-rewrite branch")
-- 用户词（custom_phrase≈99.5）优先级更高，context_win 不能动它
out = run("ge", { cand("个", 0.95), cand("各", 99.5) }, "个", WIN)
eq(out, "各,个", "user word still outranks context winner")
-- 多音节不受影响（Nova 主导）
out = run("jintian", { cand("今天天气", 0), cand("今天", 2.29) }, "今天",
          { ["predict_context/winner"] = "今天天气" })
eq(out, "今天,今天天气", "multi syllable ignores context winner")
-- 幂等：同一个 ctx 连跑两次结果一致
local winprops = { ["predict_context/winner"] = "个", ["predict_context/score"] = "0.10510" }
eq(run("ge", GE, "个", winprops), "个,各,哥,歌", "context win first pass")
eq(run("ge", GE, "个", winprops), "个,各,哥,歌", "context win is idempotent")

-- C++ 重选会以同范围、零 quality 的 SimpleCandidate 覆盖原词，原词不在后续候选中。
local function repick(raw, pre, changed, props, rival_q, typ)
  props = props or {}
  props["nova_bridge/input"] = raw
  local top = cand(changed, 0)
  top.type, top.start, top._end = typ or "phrase", 0, #raw
  return run(raw, { top, cand("备选", rival_q or 2.2) }, pre, props)
end
local short_props = { ["nova_context/text"] = "-" }
eq(repick("yiyang", "一样", "易烊", short_props), "一样,易烊,备选", "restore lost phrase")
eq(repick("yiyang", "一样", "易烊", short_props), "一样,易烊,备选", "restore on re-entry")
eq(repick("ge", "个", "哥"), "个,备选,哥", "restore lost character")
eq(repick("yiyang", "一样", "易烊", { ["nova_context/text"] = "演员" }),
   "易烊,备选", "respect context")
eq(repick("yiyang", "一样", "易烊", { ["nova_pins"] = "0:6:h:易烊\n" }),
   "易烊,备选", "respect pinned text")
eq(repick("ge", "个", "哥", nil, 99.5), "备选,哥", "respect custom phrase")
eq(repick("xianxiazai", "向下", "先下载", nil, nil, "nova_bridge"),
   "先下载,备选", "keep full-span completion")
eq(repick("mingtianka", "明天卡", "明天咯"), "明天咯,备选", "leave longer phrases alone")
FREQ_WRITE("易烊\t100\n")
eq(repick("yiyang", "一样", "易烊"), "易烊,备选", "respect learned rewrite")
FREQ_WRITE("")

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

-- 7b) 防幻觉字：LM 在退化上下文里把首候选改写成候选池里根本不存在的字（如 多多→多茤），
--     整个改写必须回退为引擎原首候选（pre），幻觉字不许上屏。
--     场景来自实机：连续输入 多多多多… 后有一处变成 茤（茤 在 cn_dicts 不是 duo 候选）。
out = run("duoduo", { cand("多茤", 2.26), cand("朵朵", 2.0), cand("哆哆", 1.9) }, "多多")
eq(out, "多多,朵朵,哆哆", "hallucinated char reverts to engine top")
-- 单音节不走回退分支（guard 只拦多音节），但幻觉字同样上不了首位：
-- single_syllable_base=-1e9 把改写压到垫底，常规最高 quality 的 朵 被提为第一
out = run("duo", { cand("茤", 2.26), cand("朵", 2.2), cand("舵", 2.1) }, "多")
eq(out, "朵,茤,舵", "single syllable hallucination stays demoted")
-- 7c) 退化输入（同一音节重复 3 次以上）：LM 会拼出「很好了哦力度多多都铎多读多多」这类
--     全常用字的胡话，字符集守卫抓不住，按退化上下文整条回退为引擎原首候选。
out = run("duoduoduoduoduo", { cand("多多多多都铎多读", 2.26), cand("多多", 2.2), cand("朵朵", 2.1) }, "多做多读")
eq(out, "多做多读,多多,朵朵", "degenerate repetition reverts rewrite")
-- 两连不触发（曹操 / 多多 这类正常叠词仍按模型/词典顺序）
out = run("duoduo", { cand("多茤", 2.26), cand("多度", 2.0) }, "多多")
eq(out, "多多,多度", "double repetition keeps normal path")

-- 候选只有一条时不拦（真实场景 bridge 不会留下过期 top；此处保持原样放行）
out = run("nosuch", { cand("x", 0) }, "y")
eq(out, "x", "single candidate list skips guard")
-- 合法改写保留：改写用字都在候选池里（多 出现在 多度）→ 不回退
out = run("duoduo", { cand("多多", 2.26), cand("多度", 2.0), cand("哆哆", 1.9) }, "哆哆")
eq(out, "多多,多度,哆哆", "legit rewrite with pooled chars stays")
-- 回退后属性要写成未改写：第二次进入同一 ctx 不能把回退结果再当改写
local hprops = {}
local h1 = run("duoduo", { cand("多茤", 2.26), cand("朵朵", 2.0) }, "多多", hprops)
local h2 = run("duoduo", { cand("多茤", 2.26), cand("朵朵", 2.0) }, "多多", hprops)
eq(h1, "多多,朵朵", "hallucination revert first pass")
eq(h2, "多多,朵朵", "hallucination revert is idempotent")

-- 9) 翻页：第 2 页首候选不是引擎首候选，不能拿它做 Nova 纠偏，也不能污染首页缓存
-- C++ 重选后的首候选形状：同范围、phrase、quality=0（见上面 repick 用例）
local function zero_phrase(text, raw)
  local c = cand(text, 0)
  c.type, c.start, c._end = "phrase", 0, #raw
  return c
end
local pg = { ["nova_bridge/input"] = "yiyang" }
eq(run("yiyang", { zero_phrase("易烊", "yiyang"), cand("备选", 2.2) }, "一样", pg),
   "一样,易烊,备选", "page1 seeds first-page cache")
local pg_text, pg_rw = pg["nova_weight/text"], pg["nova_weight/rewritten"]
pg["nova_bridge/first_page"] = "0"
eq(run("yiyang", { cand("别的", 2.2), cand("候选", 2.1) }, "一样", pg),
   "别的,候选", "page2 passes through without reorder")
assert(pg["nova_weight/text"] == pg_text and pg["nova_weight/rewritten"] == pg_rw,
       "page2 must not rewrite first-page cache")
pg["nova_bridge/first_page"] = "1"
eq(run("yiyang", { zero_phrase("易烊", "yiyang"), cand("备选", 2.2) }, "一样", pg),
   "一样,易烊,备选", "page1 cache survives a page round-trip")
-- 第 2 页从冷状态进来也不许写首屏缓存
local cold = { ["nova_bridge/first_page"] = "0" }
eq(run("ceshi", { cand("测试点", 2.5), cand("测试", 2.2) }, "测试", cold),
   "测试点,测试", "cold page2 passes through")
assert(cold["nova_weight/input"] == nil and cold["nova_weight/text"] == nil,
       "cold page2 writes no first-page cache")

-- 10) 首页同 raw：首候选变了（C++ 重选 / 引擎候选换序）不得复用旧改写
local ch = {}
eq(run("ceshi", { cand("测试一下", 0), cand("测试", 2.29) }, "测试", ch),
   "测试,测试一下", "fresh rewrite seeds cache")
eq(run("ceshi", { cand("测试结果", 0), cand("测试点", 2.5), cand("测试一下", 2.29) }, "测试", ch),
   "测试点,测试结果,测试一下", "changed first candidate invalidates rewrite cache")

-- 11) 首页同 raw、同候选：上文变了必须重算。
-- 只改 nova_context 的生产者属性（nova_context/text），不动 nova_weight 的缓存键，
-- 确保测的是「真实上文变化」，而不是手工伪造缓存。
local cc = {}
cc["nova_context/text"] = "跑"
eq(run("de", { cand("的"), cand("得"), cand("地") }, "", cc),
   "得,的,地", "verb + de before context change")
assert(cc["nova_weight/ctx"] == "跑", "cache key records the context it scored")
cc["nova_context/text"] = "慢慢"   -- nova_context.lua:123 会这样写
eq(run("de", { cand("的"), cand("得"), cand("地") }, "", cc),
   "地,的,得", "adverb + de after context change")
assert(cc["nova_weight/ctx"] == "慢慢", "changed context rewrites the cache key")
assert(cc["nova_context/text"] == "慢慢", "producer property is not overwritten by nova_weight")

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
        'end').replace(
        'LUADIR', str(LUA.parent).replace("\\", "\\\\"))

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

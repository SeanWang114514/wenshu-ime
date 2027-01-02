"""prediction_capture / prediction_filter / nova_weight guard_only 的 mock Lua 测试。

用 ctypes 加载 rime.dll 里的 Lua，把 Lua 模块当普通模块跑：
- 注入 rime_api.get_user_data_dir()，指向临时目录；
- 覆写 package.loadlib，提供可控的 mock wenshu_neural 模块；
- 伪造 engine.context / config / 候选迭代器，只验证排序与属性发布，不启动输入法。

用法：python tests\\test_prediction_filter.py <rime.dll 路径> [仓库根目录]
"""
import ctypes
import re
import shutil
import sys
import tempfile
from pathlib import Path

DLL = Path(sys.argv[1])
ROOT = (Path(sys.argv[2]) if len(sys.argv) > 2 else Path(__file__).resolve().parents[1])
LUA_DIR = ROOT / "rime-sandbox" / "lua"
TMP = Path(tempfile.mkdtemp(prefix="prediction_filter_test_"))
SHARED = Path(tempfile.mkdtemp(prefix="prediction_filter_shared_"))
NW_FREQ = TMP / "user_freq.txt"
NW_LOG = TMP / "nova_weight.log"

HARNESS = r'''
package.preload.vmenu_core = nil
package.path = "__LUADIR__\\?.lua;" .. package.path

local CFG = {}
local NW_FREQ = "__NW_FREQ__"
local NW_LOG = "__NW_LOG__"

local USER_DIR = "__USER_DIR__"
local SHARED_DIR = "__SHARED_DIR__"
local MOCK = {
  missing = false, load_err = nil, score_err = nil,
  scores = nil, context = nil, texts = nil,
  load_calls = 0, score_calls = 0, path = nil,
  load_paths = {}, fail_user = false,
  score_by_context = nil, contexts = {},
  score_by_text = nil,
  real = false,
  info = { backend = "mock", max_candidates = 12, max_chars = 64 },
  version = "mock-neural-1",
}
local real_loadlib = package.loadlib
package.loadlib = function(path, sym)
  if sym == "luaopen_wenshu_neural" and not MOCK.real then
    if MOCK.missing then return nil, "mock missing" end
    return function()
      local m = {
        _VERSION = MOCK.version,
        -- 严格匹配真实 DLL 的 function-style 导出：没有 self 参数。
        load = function(p)
          MOCK.load_calls = MOCK.load_calls + 1
          MOCK.path = p
          MOCK.load_paths[#MOCK.load_paths + 1] = p
          if MOCK.fail_user and p:sub(1, #USER_DIR) == USER_DIR then
            return nil, "mock user path unavailable"
          end
          if MOCK.load_err then return nil, MOCK.load_err end
          return true
        end,
        score = function(context, texts)
          MOCK.score_calls = MOCK.score_calls + 1
          MOCK.context, MOCK.texts = context, texts
          MOCK.contexts[#MOCK.contexts + 1] = context
          if MOCK.score_err then return nil, MOCK.score_err end
          local src, out = MOCK.scores or {}, {}
          if MOCK.score_by_context and MOCK.score_by_context[context] then
            src = MOCK.score_by_context[context]
          end
          if MOCK.score_by_text and MOCK.score_by_text[context] then
            local by = MOCK.score_by_text[context]
            for i = 1, #texts do out[i] = by[texts[i]] or 0 end
            return out, 1.25
          end
          if MOCK.exact_scores then return src, 1.25 end
          for i = 1, #texts do out[i] = src[i] or 0 end
          return out, 1.25
        end,
        info = function() return MOCK.info end,
      }
      return m
    end
  end
  return real_loadlib(path, sym)
end
rime_api = {
  get_user_data_dir = function() return USER_DIR end,
  get_shared_data_dir = function() return SHARED_DIR end,
}

local function config()
  return {
    get_bool = function(_, k) local v = CFG[k]; if type(v) == "boolean" then return v end end,
    get_int = function(_, k) local v = CFG[k]; if type(v) == "number" then return math.floor(v) end end,
    get_double = function(_, k) local v = CFG[k]; if type(v) == "number" then return v end end,
    get_string = function(_, k) local v = CFG[k]; if type(v) == "string" then return v end end,
  }
end

local NW = (function()
__NOVA_WEIGHT_BODY__
end)()

local PF = (function()
__PREDICTION_FILTER_BODY__
end)()

local PC = (function()
__CAPTURE_BODY__
end)()

ShadowCandidate = function(c, typ, text, comment)
  return {
    text = text, quality = c.quality, comment = comment,
    type = typ, start = c.start, _end = c._end, preedit = c.preedit,
  }
end

local function reset_cfg(overrides)
  for k in pairs(CFG) do CFG[k] = nil end
  CFG["nova_weight/freq_path"] = NW_FREQ
  CFG["nova_weight/log_path"] = NW_LOG
  CFG["nova_weight/enabled"] = true
  CFG["nova_weight/guard_only"] = false
  CFG["nova_weight/global_pool"] = false
  CFG["prediction/enabled"] = true
  CFG["prediction/mode"] = "hybrid"
  CFG["prediction/max_candidates"] = 12
  CFG["prediction/strength"] = 0.65
  if overrides then for k, v in pairs(overrides) do CFG[k] = v end end
end

local function newctx(raw, props, opts)
  local p, o = props or {}, opts or {}
  return {
    input = raw,
    caret_pos = o.caret or 0,
    composition = o.range and { back = function()
      return { start = o.range[1], _end = o.range[2] }
    end } or nil,
    props = p,
    get_property = function(_, k) local v = p[k]; if v == nil then return "" end return tostring(v) end,
    set_property = function(_, k, v) p[k] = v == nil and "" or tostring(v) end,
    get_caret_pos = function(_) return o.caret or 0 end,
    get_option = function(_, k)
      if k == "ascii_mode" then return o.ascii == true end
      if k == "vmenu_page_1" then return o.page == 1 end
      if k == "vmenu_page_2" then return o.page == 2 end
      return false
    end,
  }
end

local function cand(text, q, typ, start, finish, comment, preedit)
  return {
    text = text, quality = q or 0, type = typ or "phrase",
    start = start or 0, _end = finish or #text,
    comment = comment or "", preedit = preedit or "",
  }
end

local function full(text, raw, q, typ, comment)
  return cand(text, q or 0, typ or "phrase", 0, #raw, comment or "", "")
end

local function run_filter(mod, raw, cands, props, cfg_overrides, opts)
  reset_cfg(cfg_overrides)
  local ctx = newctx(raw, props, opts)
  local env = { engine = { context = ctx, schema = { config = config() } } }
  local i, out = 0, {}
  local input = { iter = function()
    return function() i = i + 1; return cands[i] end
  end }
  yield = function(c) out[#out + 1] = c end
  mod.func(input, env)
  return out, ctx, env
end

local function texts(out)
  local t = {}
  for i, c in ipairs(out) do t[i] = tostring(c.text) end
  return table.concat(t, ",")
end

local function eq(got, want, label)
  local function hex(s)
    return (tostring(s):gsub(".", function(c) return string.format("%02X", c:byte()) end))
  end
  assert(got == want, label .. ": got [" .. hex(got) .. "] want [" .. hex(want) .. "]")
end

local function capture_props(raw, base)
  return {
    ["prediction/captured"] = "1",
    ["prediction/baseline_raw"] = raw,
    ["prediction/baseline_text"] = base,
    ["prediction/baseline_quality"] = "0",
    ["prediction/baseline_start"] = "0",
    ["prediction/baseline_end"] = tostring(#raw),
    ["prediction/baseline_type"] = "phrase",
    ["prediction/baseline_comment"] = "",
    ["prediction/baseline_preedit"] = "",
    ["prediction/baseline_key"] = "base-key",
    ["prediction/pre_native_top"] = base,
  }
end

__TEST_CODE__

'''

LIB = ctypes.CDLL(str(DLL))
LIB.luaL_newstate.restype = ctypes.c_void_p
LIB.luaL_openlibs.argtypes = [ctypes.c_void_p]
LIB.luaL_loadstring.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
LIB.lua_pcallk.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int,
                           ctypes.c_int, ctypes.c_ssize_t, ctypes.c_void_p]
LIB.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
LIB.lua_tolstring.restype = ctypes.c_char_p
LIB.lua_close.argtypes = [ctypes.c_void_p]


def run_lua(test_code: str):
    source = (HARNESS
              .replace("__LUADIR__", str(LUA_DIR).replace("\\", "\\\\"))
              .replace("__NW_FREQ__", str(NW_FREQ).replace("\\", "\\\\"))
              .replace("__NW_LOG__", str(NW_LOG).replace("\\", "\\\\"))
              .replace("__USER_DIR__", str(TMP).replace("\\", "\\\\"))
              .replace("__SHARED_DIR__", str(SHARED).replace("\\", "\\\\"))
              .replace("__NOVA_WEIGHT_BODY__",
                       (LUA_DIR / "nova_weight.lua").read_text(encoding="utf-8"))
              .replace("__PREDICTION_FILTER_BODY__",
                       (LUA_DIR / "prediction_filter.lua").read_text(encoding="utf-8"))
              .replace("__CAPTURE_BODY__",
                       (LUA_DIR / "prediction_capture.lua").read_text(encoding="utf-8"))
              .replace("__TEST_CODE__", test_code))
    state = LIB.luaL_newstate()
    LIB.luaL_openlibs(state)
    try:
        code = source.encode("utf-8")
        rc = LIB.luaL_loadstring(state, code)
        if rc != 0:
            raise RuntimeError(LIB.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
        rc = LIB.lua_pcallk(state, 0, 0, 0, 0, None)
        if rc != 0:
            raise AssertionError(LIB.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
    finally:
        LIB.lua_close(state)


TESTS = r'''
-- 1) 成功重排：模型 rank 压过基准 rank；quality/logprob 不相加。
do
  local raw = "jintian"
  local cs = { full("今天", raw), full("今天天", raw), full("今日", raw) }
  MOCK.scores = { -3, -2, -1 }  -- 归一化后 今日 > 今天天 > 今天
  local out, ctx = run_filter(PF, raw, cs)
  eq(texts(out), "今日,今天天,今天", "successful model rerank")
  eq(ctx.props["prediction/status"], "ok", "rerank status")
  eq(ctx.props["prediction/source"], "msime", "rerank source")
  eq(ctx.props["prediction/top"], "今日", "rerank top")
  local base = run_filter(PF, raw, cs, nil, { ["prediction/strength"] = 0 })
  eq(texts(base), "今天,今天天,今日", "zero strength")
end

-- 2) Nova 来源 + 原首选恢复：只补 capture 快照，不从 tree 造词。
do
  local raw = "jintian"
  local props = capture_props(raw, "今天")
  local cs = { full("今日", raw), full("备选", raw) }
  MOCK.scores = { -10, -20, -30 }
  local out, ctx = run_filter(PF, raw, cs, props)
  eq(texts(out), "今天,今日,备选", "restore captured baseline first")
  eq(ctx.props["prediction/source"], "rime", "restored baseline source")
  eq(ctx.props["prediction/nova_text"], "今日", "nova_text published")
end

-- 3) 同 range 保护：非完整覆盖的候选留在原位。
do
  local raw = "jintian"
  local cs = {
    full("今天", raw),
    cand("今", 0, "phrase", 0, 3, "", ""),
    full("今日", raw),
  }
  MOCK.scores = { -3, -1 }
  local out = run_filter(PF, raw, cs, nil, { ["prediction/strength"] = 1.0 })
  eq(texts(out), "今日,今,今天", "partial range candidate protected")
end

-- 4) 长短偏差：native 返回未归一化 logP 和；Lua 按字符数归一化后长句可胜出。
do
  local raw = "wenshudangqian"
  local cs = { full("文", raw), full("文书当前", raw) }
  MOCK.scores = { -1, -3 }  -- 总分偏爱短句，归一化后长句更高
  local out = run_filter(PF, raw, cs, nil, { ["prediction/strength"] = 1.0 })
  eq(texts(out), "文书当前,文", "length normalized model ranking")
end

-- 5) pins/sel 锁定：整段跳过，原序放行。
do
  local raw = "jintian"
  local cs = { full("今天", raw), full("今天天", raw), full("今日", raw) }
  MOCK.scores = { -3, -2, -1 }
  local out, ctx = run_filter(PF, raw, cs, { ["nova_pins"] = "0:7:h:今天\n" })
  eq(texts(out), "今天,今天天,今日", "pins passthrough")
  eq(ctx.props["prediction/status"], "pins_skipped", "pins status")
end

-- 6) 特殊输入 u/v/数字/英文态：不跑模型，原序放行。
do
  local raw = "u1234"
  local cs = { full("于", raw), full("与", raw) }
  MOCK.scores = { -10, -1 }
  local out, ctx = run_filter(PF, raw, cs)
  eq(texts(out), "于,与", "special input passthrough")
  eq(ctx.props["prediction/status"], "special_input", "special input status")
end

-- 7) 缺模型：原序放行 + fallback。
do
  local raw = "jintian"
  local cs = { full("今天", raw), full("今日", raw) }
  MOCK.missing = true
  local out, ctx = run_filter(PF, raw, cs)
  eq(texts(out), "今天,今日", "missing model passthrough")
  eq(ctx.props["prediction/status"], "no_model", "missing model status")
  eq(ctx.props["prediction/source"], "fallback", "missing model source")
  MOCK.missing = false
end

-- 8) 非 finite 分数：原序放行 + status。
do
  local raw = "jintian"
  local cs = { full("今天", raw), full("今天天", raw), full("今日", raw) }
  MOCK.scores = { 0, math.huge, 1 }
  local out, ctx = run_filter(PF, raw, cs)
  eq(texts(out), "今天,今天天,今日", "nonfinite passthrough")
  eq(ctx.props["prediction/status"], "nonfinite", "nonfinite status")
end

-- 9) count 不匹配：原序放行 + status。
do
  local raw = "jintian"
  local cs = { full("今天", raw), full("今天天", raw), full("今日", raw) }
  MOCK.scores = { 1, 2 }
  MOCK.exact_scores = true
  local out, ctx = run_filter(PF, raw, cs)
  eq(texts(out), "今天,今天天,今日", "count error passthrough")
  eq(ctx.props["prediction/status"], "count_error", "count error status")
end

-- 10) 两个 session 隔离：各自的 env cache，不互相污染。
do
  local raw = "jintian"
  local a = { full("甲一", raw), full("甲二", raw), full("甲三", raw) }
  MOCK.scores = { -3, -2, -1 }
  local oa = run_filter(PF, raw, a)
  eq(texts(oa), "甲三,甲二,甲一", "session A rerank")
  local b = { full("乙一", raw), full("乙二", raw), full("乙三", raw) }
  MOCK.scores = { -1, -2, -3 }
  local ob = run_filter(PF, raw, b)
  eq(texts(ob), "乙一,乙二,乙三", "session B isolated")
end

-- 11) guard 已回退：不重新引入被拦的 Nova 文本。
do
  local raw = "jintian"
  local props = capture_props(raw, "今天")
  props["prediction/guard_reverted"] = "1"
  props["prediction/guard_blocked_text"] = "今日"
  props["prediction/pre_native_top"] = "今日"  -- 模拟 Nova 已改写首候选，但 guard 已回退
  local cs = { full("今天", raw), full("今日", raw) }
  MOCK.scores = { -10, -1 }
  local out, ctx = run_filter(PF, raw, cs, props)
  eq(texts(out), "今天,今日", "guard reverted keeps blocked nova out of top")
  eq(ctx.props["prediction/top"], "今天", "guard reverted top")
  eq(ctx.props["prediction/source"], "rime", "guard reverted source is not nova")
end

-- 12) custom_phrase quality>=50 保护在首位。
do
  local raw = "jintian"
  local cs = {
    full("今天", raw, 99.5, "custom_phrase"),
    full("今日", raw),
  }
  MOCK.scores = { -10, -1 }
  local out = run_filter(PF, raw, cs)
  eq(texts(out), "今天,今日", "custom_phrase protected")
end

-- 13) off 只关本 filter；空候选清空属性。
do
  local raw = "jintian"
  local cs = { full("今天", raw), full("今日", raw) }
  local out, ctx = run_filter(PF, raw, cs, nil, { ["prediction/mode"] = "off" })
  eq(texts(out), "今天,今日", "off passthrough")
  eq(ctx.props["prediction/status"], "off", "off status")
  local out2, ctx2 = run_filter(PF, raw, {})
  eq(#out2, 0, "empty candidates")
  eq(ctx2.props["prediction/status"], "empty", "empty status")
end

-- 14) 全局跨 3 页顺序：prediction_filter 与页面无关。
do
  local raw = "jintian"
  local cs = { full("今天", raw), full("今天天", raw), full("今日", raw) }
  MOCK.scores = { -3, -2, -1 }
  local a = texts(run_filter(PF, raw, cs, nil, nil, { page = 0 }))
  local b = texts(run_filter(PF, raw, cs, nil, nil, { page = 1 }))
  local c = texts(run_filter(PF, raw, cs, nil, nil, { page = 2 }))
  eq(a, "今日,今天天,今天", "global page0")
  eq(b, a, "global page1")
  eq(c, a, "global page2")
end

-- 15) nova_weight guard_only + global_pool：三页都守卫，非首页旧模式仍放行。
do
  local raw = "duoduoduoduo"
  local cs = {}
  cs[1] = full("茤", raw)
  for i = 2, 36 do cs[i] = full("多多", raw) end
  local props = { ["nova_bridge/top"] = "多多" }
  local cfg = {
    ["nova_weight/guard_only"] = true,
    ["nova_weight/global_pool"] = true,
  }
  for page = 0, 2 do
    local out, ctx = run_filter(NW, raw, cs, props, cfg, { page = page })
    eq(texts(out):match("^[^,]+"), "多多", "guard_only global page" .. page)
    eq(#out, 36, "guard_only global page count" .. page)
    eq(ctx.props["prediction/guard_reverted"], "1", "guard flag page" .. page)
  end
  local old = run_filter(NW, raw, cs, props, {
    ["nova_weight/guard_only"] = true,
    ["nova_weight/global_pool"] = false,
  }, { page = 1 })
  eq(texts(old):match("^[^,]+"), "茤", "old non-first-page gate preserved")
end

-- 16) 尾部不丢：NW guard_only 与 PF 都只处理固定前缀。
do
  local raw = "jintian"
  local cs = {}
  for i = 1, 130 do cs[i] = full("c" .. i, raw) end
  MOCK.scores = {}
  local nw_out = run_filter(NW, raw, cs, nil, { ["nova_weight/guard_only"] = true })
  eq(#nw_out, 130, "guard_only tail count")
  eq(tostring(nw_out[130].text), "c130", "guard_only tail identity")
  local pf_out = run_filter(PF, raw, cs, nil, { ["prediction/strength"] = 0.65 })
  eq(#pf_out, 130, "prediction tail count")
  eq(tostring(pf_out[130].text), "c130", "prediction tail identity")
end

-- 17) nova_bridge global_pool 配置接线（只验 init 写入 env，不跑整棵树）。
do
  reset_cfg({ ["nova_bridge/global_pool"] = true, ["nova_bridge/enabled"] = false })
  local ctx = newctx("jintian", {}, {})
  local notifier = { connect = function() end }
  ctx.commit_notifier = { connect = function() end }
  ctx.update_notifier = { connect = function() end }
  local env = { engine = { context = ctx, schema = { config = config() } },
                global_pool = false }
  local ok, err = pcall(function() return require("nova_bridge").init(env) end)
  assert(ok, "nova_bridge init failed: " .. tostring(err))
  eq(tostring(env.global_pool), "true", "nova_bridge global_pool config")
end

-- 18) prediction_capture：写完整快照、空候选清空属性。
do
  local raw = "jintian"
  local cs = { full("今天", raw), full("今日", raw) }
  local out, ctx = run_filter(PC, raw, cs)
  eq(texts(out), "今天,今日", "capture passthrough")
  eq(ctx.props["prediction/captured"], "1", "capture flag")
  eq(ctx.props["prediction/baseline_text"], "今天", "capture baseline text")
  eq(ctx.props["prediction/pre_native_top"], "今天", "capture pre-native top")
  eq(ctx.props["prediction/baseline_end"], tostring(#raw), "capture range")
  local _, ctx2 = run_filter(PC, raw, {})
  eq(ctx2.props["prediction/captured"], "0", "capture clear on empty")
end

-- 19) 真实 DLL + 轻量模型端到端：function-style API，filter 真调 score 成功。
do
  MOCK.real = true
  local dll_path = USER_DIR .. "/lua/wenshu_neural.dll"
  local model_path = USER_DIR .. "/neural/sentence-model.safetensors"
  local opener = assert(real_loadlib(dll_path, "luaopen_wenshu_neural"))
  local rm = assert(opener())
  eq(rm._VERSION, "wenshu_neural 2.0", "real module version")
  local loaded, load_err = rm.load(model_path)
  eq(tostring(loaded), "true", "real model load: " .. tostring(load_err))

  -- 真模块直接打分：确认 function-style 调用成立，并给出期望首位。
  local context = "今天"
  local words = { "今天添气真不措", "今天天气真不错", "今天天气不错" }
  local scores, ms = rm.score(context, words)
  eq(tostring(type(scores)), "table", "real score returns table")
  eq(tostring(#scores), tostring(#words), "real score count matches")
  eq(tostring(type(ms)), "number", "real score returns elapsed_ms")
  local best, best_score = 1, scores[1]
  for i = 2, #scores do
    if scores[i] > best_score then best, best_score = i, scores[i] end
  end

  -- 同一批词走 filter：strength=1 时顺序应完全跟随真实模型 rank。
  local raw = "jintiantianqizhenbucuo"
  local cs = {}
  for i, w in ipairs(words) do cs[i] = full(w, raw, 100 - i) end
  local out, ctx = run_filter(PF, raw, cs,
    { ["nova_context/text"] = context },
    { ["prediction/strength"] = 1.0 })
  eq(ctx.props["prediction/status"], "ok", "real DLL filter status is ok")
  eq(tostring(#out), tostring(#words), "real DLL filter candidate count")
  local seen = {}
  for _, c in ipairs(out) do seen[tostring(c.text)] = true end
  for _, w in ipairs(words) do
    eq(tostring(seen[w] == true), "true", "real DLL filter keeps " .. w)
  end
  eq(ctx.props["prediction/top"], words[best], "real DLL filter top follows real score")
  local want_source = (best == 1) and "rime" or "msime"
  eq(ctx.props["prediction/source"], want_source, "real DLL filter source")
end

-- 20) 纯 ASCII / 翻译候选不参加神经重排，避免英文候选按字符数占便宜。
do
  local raw = "eryue"
  local cs = {
    full("二月", raw, 2.2, "phrase"),
    full("Feb.", raw, 2.2, "simplified"),
    full("February", raw, 2.2, "simplified"),
    full("而与", raw, 2.0, "phrase"),
  }
  MOCK.scores = { -14.9, -23.7 }
  MOCK.context, MOCK.texts = nil, nil
  local out, ctx = run_filter(PF, raw, cs, nil, { ["prediction/strength"] = 1.0 })
  eq(texts(out), "二月,Feb.,February,而与", "non-Han candidates excluded from model pool")
  eq(#(MOCK.texts or {}), 2, "model sees only Han candidates")
  eq(MOCK.texts[1], "二月", "model first Han candidate")
  eq(MOCK.texts[2], "而与", "model second Han candidate")
end

-- 21) 上下文存在时，Nova 改写候选按先验加分；重复文本去重。
do
  local raw = "liuqu"
  local props = capture_props(raw, "六区")
  props["prediction/pre_native_top"] = "六区"
  props["nova_context/text"] = "人生自古谁无死"
  local cs = {
    full("留取", raw, 0.0, "phrase"),
    full("流去", raw, 2.2, "phrase"),
    full("留取", raw, 2.2, "phrase"),
    full("溜去", raw, 2.2, "phrase"),
  }
  MOCK.scores = { -17.01, -17.07, -16.41, -18.73 }
  local out, ctx = run_filter(PF, raw, cs, props)
  eq(texts(out), "留取,六区,流去,溜去", "nova bonus + duplicate removal")
  eq(ctx.props["prediction/source"], "nova", "nova bonus source")
  eq(ctx.props["prediction/nova_text"], "留取", "nova text published")
  eq(tostring(#out), "4", "duplicate dropped")
end

-- 22) 无上文时降低模型占比，基准首候选守住首位，且不触发 Nova 奖励。
do
  local raw = "liuqu"
  local props = capture_props(raw, "六区")
  props["prediction/pre_native_top"] = "六区"
  local cs = {
    full("留取", raw, 0.0, "phrase"),
    full("流去", raw, 2.2, "phrase"),
    full("留取", raw, 2.2, "phrase"),
    full("溜去", raw, 2.2, "phrase"),
  }
  MOCK.scores = { -17.01, -17.07, -16.41, -18.73 }
  local out, ctx = run_filter(PF, raw, cs, props)
  eq(texts(out), "六区,流去,留取,溜去", "no-context baseline protection")
  eq(ctx.props["prediction/source"], "rime", "no-context source rime")
end

-- 23) Nova 候选落后模型最佳过远时，不授予先验奖励。
do
  local raw = "liuqu"
  local props = capture_props(raw, "六区")
  props["prediction/pre_native_top"] = "六区"
  props["nova_context/text"] = "人生自古谁无死"
  local cs = {
    full("留取", raw, 0.0, "phrase"),
    full("流去", raw, 2.2, "phrase"),
    full("溜去", raw, 2.2, "phrase"),
  }
  MOCK.scores = { -17.01, -34.0, -16.41, -18.73 }
  local out, ctx = run_filter(PF, raw, cs, props)
  eq(tostring(out[1].text), "六区", "nova bonus blocked by score gap")
  eq(ctx.props["prediction/source"], "rime", "blocked nova source rime")
end

-- 24) 完整范围 sentence 候选进入神经重排，基准首候选仅在成功重排时并入。
do
  local raw = "xianggefangan"
  local props = capture_props(raw, "像个方案")
  props["prediction/pre_native_top"] = "像个方案"
  props["nova_context/text"] = "我"
  local cs = {
    full("想个方案", raw, 0.0, "sentence"),
    cand("向各方", 2.04, "phrase", 0, 11),
  }
  MOCK.scores = { -30, -3 }  -- 像个方案, 想个方案；模型更偏好 想个方案
  local out, ctx = run_filter(PF, raw, cs, props)
  eq(texts(out), "想个方案,像个方案,向各方", "sentence candidate participates and baseline restored")
  eq(ctx.props["prediction/status"], "ok", "sentence rerank status")
  eq(ctx.props["prediction/source"], "nova", "sentence rerank keeps nova source")
  eq(ctx.props["prediction/top"], "想个方案", "sentence rerank top")
  eq(ctx.props["prediction/nova_text"], "想个方案", "sentence rerank nova_text")
end

-- 25) no_candidates 时保持原序与 Nova 首候选，绝不恢复基准。
do
  local raw = "xianggefangan"
  local props = capture_props(raw, "像个方案")
  props["prediction/pre_native_top"] = "像个方案"
  local cs = {
    full("想个方案", raw, 0.0, "completion"),
    cand("像个", 2.2, "phrase", 0, 7),
  }
  MOCK.scores = { -1, -2 }
  local out, ctx = run_filter(PF, raw, cs, props)
  eq(texts(out), "想个方案,像个", "no_candidates keeps Nova order without baseline restore")
  eq(ctx.props["prediction/status"], "no_candidates", "no_candidates status")
  eq(ctx.props["prediction/source"], "nova", "no_candidates top nova keeps source nova")
  eq(ctx.props["prediction/top"], "想个方案", "no_candidates top unchanged")
  eq(ctx.props["prediction/nova_text"], "想个方案", "no_candidates nova_text")
end

-- 26) 无模型时保持 Nova 改写顺序，不回填基准，来源仍标 nova。
do
  local raw = "xianggefangan"
  local props = capture_props(raw, "像个方案")
  props["prediction/pre_native_top"] = "像个方案"
  local cs = {
    full("想个方案", raw, 0.0, "sentence"),
    cand("像个", 2.2, "phrase", 0, 7),
  }
  MOCK.missing = true
  local out, ctx = run_filter(PF, raw, cs, props)
  MOCK.missing = false
  eq(texts(out), "想个方案,像个", "no_model keeps Nova order")
  eq(ctx.props["prediction/status"], "no_model", "no_model status")
  eq(ctx.props["prediction/source"], "nova", "no_model top nova source")
  eq(ctx.props["prediction/top"], "想个方案", "no_model top unchanged")
end

-- 27) 模型分数异常时原序返回，不把基准候选掺进输出列表。
do
  local raw = "xianggefangan"
  local props = capture_props(raw, "像个方案")
  props["prediction/pre_native_top"] = "像个方案"
  local cs = {
    full("想个方案", raw, 0.0, "sentence"),
    cand("向各方", 2.04, "phrase", 0, 11),
  }
  MOCK.scores = { math.huge, 0 }
  local out, ctx = run_filter(PF, raw, cs, props)
  eq(texts(out), "想个方案,向各方", "nonfinite keeps original list without baseline restore")
  eq(ctx.props["prediction/status"], "nonfinite", "nonfinite status with Nova")
  eq(ctx.props["prediction/source"], "nova", "nonfinite top nova source")
  eq(ctx.props["prediction/top"], "想个方案", "nonfinite top unchanged")
end

-- 28) 已选前缀后的候选按活动区间评分，不混入其它范围的候选。
do
  local raw = "youdian"
  local cs = { cand("电", 0, "phrase", 3, 7), cand("点", 0, "phrase", 3, 7),
               full("有电", raw), cand("的", 0, "phrase", 3, 5) }
  MOCK.scores = { -9, -1 }
  local out, ctx = run_filter(PF, raw, cs, { ["nova_context/text"] = "有" },
                              { ["prediction/strength"] = 1 }, { range = {3, 7} })
  eq(texts(out), "点,电,有电,的", "rerank selected suffix only")
  eq(ctx.props["prediction/status"], "ok", "selected suffix reaches neural model")
  eq(MOCK.context, "有", "selected suffix context")
  eq(table.concat(MOCK.texts, ","), "电,点", "only active-range texts are scored")
  eq(out[1].start, 3, "preserve selected prefix start")
  eq(out[1]._end, 7, "preserve selected prefix end")
end

-- 29) 活动区间的基准首候选仍可补回，且必须拒绝旧整串基准。
do
  local raw = "youdian"
  local props = capture_props(raw, "点")
  props["prediction/baseline_start"] = "3"
  props["nova_context/text"] = "有"
  local cs = { cand("电", 0, "phrase", 3, 7), cand("店", 0, "phrase", 3, 7) }
  MOCK.scores = { -1, -9, -8 }
  local out = run_filter(PF, raw, cs, props,
                         { ["prediction/strength"] = 1, ["prediction/nova_bonus"] = 0 },
                         { range = {3, 7} })
  eq(texts(out), "点,店,电", "restore suffix baseline without duplicating prefix")
  eq(out[1].start, 3, "restored baseline range")
  props["prediction/baseline_start"] = "0"
  props["prediction/baseline_text"] = "有点"
  props["prediction/pre_native_top"] = "电"
  MOCK.scores = { -1, -9 }
  out = run_filter(PF, raw, cs, props, nil, { range = {3, 7} })
  eq(texts(out), "电,店", "reject stale whole-input baseline")
end

-- 30) 光标在中间时仅重排当前范围，不读取右侧未确认文本。
do
  local raw = "dianhua"
  local cs = { cand("电", 0, "phrase", 0, 4), cand("点", 0, "phrase", 0, 4),
               full("电话", raw) }
  MOCK.scores = { -9, -1 }
  local out = run_filter(PF, raw, cs, { ["nova_context/text"] = "有" },
                         { ["prediction/strength"] = 1 }, { range = {0, 4} })
  eq(texts(out), "点,电,电话", "middle caret same-range rerank")
end

-- 31) 用户目录含非 ASCII 不可读时，默认模型回退到只读共享数据目录。
do
  local raw = "jintiantianqizhenbucuo"
  local cs = { full("今天天气真不错", raw), full("今天添气真不措", raw) }
  MOCK.fail_user = true
  MOCK.path = nil
  MOCK.load_paths = {}
  local out, ctx = run_filter(PF, raw, cs, { ["nova_context/text"] = "今天" },
    { ["prediction/strength"] = 1.0 })
  MOCK.fail_user = false
  eq(ctx.props["prediction/status"], "ok", "shared fallback status")
  eq(tostring(MOCK.path), SHARED_DIR .. "/neural/sentence-model.safetensors",
     "shared fallback path")
  eq(tostring(MOCK.load_paths[1]), USER_DIR .. "/neural/sentence-model.safetensors",
     "user path attempted first")
  eq(tostring(MOCK.path), tostring(MOCK.load_paths[2]), "shared path attempted second")
  eq(texts(out), "今天天气真不错,今天添气真不措", "shared fallback keeps rerank")
end

-- 32) 显式相对模型路径同样允许共享目录回退；绝对路径不走隐式回退。
do
  local raw = "jintiantianqizhenbucuo"
  local cs = { full("今天天气真不错", raw), full("今天添气真不措", raw) }
  MOCK.fail_user = true
  MOCK.path = nil
  MOCK.load_paths = {}
  local out, ctx = run_filter(PF, raw, cs, { ["nova_context/text"] = "今天" },
    { ["prediction/strength"] = 1.0, ["prediction/model"] = "neural/custom.safetensors" })
  MOCK.fail_user = false
  eq(ctx.props["prediction/status"], "ok", "relative shared fallback status")
  eq(tostring(MOCK.path), SHARED_DIR .. "/neural/custom.safetensors",
     "relative shared fallback path")
  local absolute = USER_DIR .. "/neural/absolute.safetensors"
  MOCK.fail_user = true
  MOCK.load_paths = {}
  out, ctx = run_filter(PF, raw, cs, { ["nova_context/text"] = "今天" },
    { ["prediction/strength"] = 1.0, ["prediction/model"] = absolute })
  MOCK.fail_user = false
  eq(ctx.props["prediction/status"], "mock user path unavailable",
     "absolute model failure is surfaced")
  eq(tostring(#MOCK.load_paths), "1", "absolute model does not fall back")
end

-- 33) 整句缺失时，从精确同音前缀候选补充有界整句组合，半串候选保留。
do
  local raw = "zhongzhihefasong"
  local cs = {
    cand("中止合发送", 0, "sentence", 0, #raw, "", "zhong zhi he fa song"),
    cand("种植", 0, "phrase", 0, 8, "", "zhong zhi"),
    cand("终止", 0, "phrase", 0, 8, "", "zhong zhi"),
    cand("中止", 0, "phrase", 0, 8, "", "zhong zhi"),
    cand("中指", 0, "phrase", 0, 8, "", "zhong zhi"),
    cand("中职", 0, "phrase", 0, 8, "", "zhong zhi"),
    cand("中置", 0, "phrase", 0, 8, "", "zhong zhi"),
    cand("中", 0, "phrase", 0, 5, "", "zhong"),
    cand("终值", 0, "phrase", 0, 8, "", "zhong zi"),
  }
  local props = capture_props(raw, "种植和发送")
  props["prediction/baseline_type"] = "sentence"
  props["prediction/baseline_preedit"] = "zhong zhi he fa song"
  props["prediction/pre_native_top"] = "种植和发送"
  props["nova_context/text"] = "请"
  MOCK.scores = { 0, 0, 0, 0, 0, 0, 0, 0 }
  local out, ctx = run_filter(PF, raw, cs, props,
    { ["prediction/strength"] = 0.65, ["prediction/nova_bonus"] = 0 })
  eq(texts(out), "种植和发送,中止合发送,终止和发送,中止和发送,中指和发送,中职和发送,"
    .. "种植,终止,中止,中指,中职,中置,中,终值", "whole-sentence expansion")
  eq(tostring(#out), "14", "expansion adds at most four sentences")
  eq(ctx.props["prediction/status"], "ok", "expansion status")
  eq(tostring(out[3].type), "sentence", "expanded candidate type")
  eq(tostring(out[3].start), "0", "expanded candidate start")
  eq(tostring(out[3]._end), tostring(#raw), "expanded candidate end")
  eq(tostring(out[3].preedit), "zhong zhi he fa song", "expanded candidate preedit")
  eq(table.concat(MOCK.texts, ","),
     "种植和发送,中止合发送,终止和发送,中止和发送,中指和发送,中职和发送",
     "expanded sentences enter the model pool")
end

-- 34) 组合守卫：模型失败、pins、被拦截文本与非法整句都不补候选。
do
  local raw = "zhongzhihefasong"
  local cs = {
    cand("中止合发送", 0, "sentence", 0, #raw, "", "zhong zhi he fa song"),
    cand("终止", 0, "phrase", 0, 8, "", "zhong zhi"),
  }
  MOCK.score_err = "boom"
  local out, ctx = run_filter(PF, raw, cs, nil, { ["prediction/strength"] = 0.65 })
  MOCK.score_err = nil
  eq(texts(out), "中止合发送,终止", "model failure returns original prefix")
  eq(ctx.props["prediction/status"], "count_error", "model failure status")
  MOCK.scores = { 0, 0 }
  out = run_filter(PF, raw, cs, { ["nova_pins"] = "1" },
    { ["prediction/strength"] = 0.65 })
  eq(texts(out), "中止合发送,终止", "pins skip expansion")
  out = run_filter(PF, raw, cs,
    { ["prediction/guard_reverted"] = "1", ["prediction/guard_blocked_text"] = "终止合发送" },
    { ["prediction/strength"] = 0.65 })
  eq(texts(out), "中止合发送,终止", "blocked combination not regenerated")
  local bad = {
    cand("中止合发送", 0, "sentence", 0, #raw, "", "zhong zhi he fa song"),
    cand("终止", 0, "phrase", 0, 8, "", "zhong zhi"),
  }
  out = run_filter(PF, raw, bad, nil, { ["prediction/strength"] = 0.65 },
    { range = { 0, 8 } })
  eq(texts(out), "中止合发送,终止", "non-whole active range does not expand")
end

-- 35) 上下文增益：模型强烈偏好且该候选确实因上下文变好时，允许纠正基准序。
do
  local raw = "wenti"
  local cs = { full("文体", raw), full("文替", raw), full("问题", raw) }
  MOCK.score_by_text = {
    [""] = { ["文体"] = -11.982852458954, ["文替"] = -17.486072063446,
             ["问题"] = -7.4299636483192 },
    ["讨论"] = { ["文体"] = -10.843134880066, ["文替"] = -16.546495914459,
                 ["问题"] = -5.8820807933807 },
  }
  local out, ctx = run_filter(PF, raw, cs, { ["nova_context/text"] = "讨论" },
    { ["prediction/strength"] = 0.65, ["prediction/nova_bonus"] = 0 })
  eq(texts(out), "问题,文体,文替", "context gain promotes supported candidate")
  eq(table.concat(MOCK.contexts, "|"), "讨论|", "only winner and challenger rescored")
  eq(table.concat(MOCK.texts, ","), "问题,文体", "empty-context probe pair")
  eq(ctx.props["prediction/top"], "问题", "context gain top")
end

-- 36) 负对照：模型有词义偏置但上下文没有提升该候选时，保留基准首选。
do
  local raw = "wenti"
  local cs = { full("文体", raw), full("文替", raw), full("问题", raw) }
  MOCK.score_by_text = {
    [""] = { ["文体"] = -11.982852458954, ["文替"] = -17.486072063446,
             ["问题"] = -7.4299636483192 },
    ["这是一种"] = { ["文体"] = -12.709132194519, ["文替"] = -18.884605407715,
                     ["问题"] = -7.8969602584839 },
  }
  local out = run_filter(PF, raw, cs, { ["nova_context/text"] = "这是一种" },
    { ["prediction/strength"] = 0.65, ["prediction/nova_bonus"] = 0 })
  eq(texts(out), "文体,问题,文替", "no context gain keeps baseline")
  eq(table.concat(MOCK.contexts, "|"), "这是一种|", "context gain probe ran once")
end

-- 37) 无上文或模型首选已是融合首选时不触发额外空上下文打分。
do
  local raw = "wenti"
  local cs = { full("文体", raw), full("问题", raw) }
  MOCK.score_by_text = {
    [""] = { ["文体"] = -11.98, ["问题"] = -7.43 },
    ["讨论"] = { ["文体"] = -10.84, ["问题"] = -5.88 },
  }
  local out = run_filter(PF, raw, cs, nil,
    { ["prediction/strength"] = 0.65, ["prediction/nova_bonus"] = 0 })
  eq(texts(out), "问题,文体", "no context uses model rank only")
  eq(tostring(MOCK.score_calls), "1", "no context skips extra probe")
  MOCK.score_calls = 0
  MOCK.contexts = {}
  out = run_filter(PF, raw, cs, { ["nova_context/text"] = "讨论" },
    { ["prediction/strength"] = 1.0, ["prediction/nova_bonus"] = 0 })
  eq(texts(out), "问题,文体", "model top wins at full strength")
  eq(tostring(MOCK.score_calls), "1", "model top already winner skips probe")
end

-- 38) Internal word-boundary alternatives repair suffixes without a word override.
do
  local raw = "zhongzhihefasong"
  local function translator(results)
    Component = { Translator = function()
      return { query = function(_, key)
        local values = results[key] or {}
        local index = 0
        return {iter = function() return function()
          index = index + 1
          return values[index]
        end end}
      end }
    end }
    Segment = function(start, finish) return {start=start, _end=finish} end
    Set = function(values) return values end
  end
  local cs = {
    cand("终止合法送", 0, "sentence", 0, #raw, "", "zhong zhi he fa song"),
    cand("中止", 0, "phrase", 0, 8, "", "zhong zhi"),
  }
  translator({["he fa song"]={
    cand("和发送", 0, "sentence", 0, 10, "", "he fa song"),
    cand("核发送", 0, "sentence", 0, 10, "", "hu fa song"),
  }})
  MOCK.score_by_text = {[""]={["终止合法送"]=-50, ["中止合法送"]=-50,
    ["终止和发送"]=-1, ["中止和发送"]=-40}}
  local out, ctx = run_filter(PF, raw, cs, capture_props(raw, "终止合法送"),
    {["prediction/nova_bonus"]=0})
  eq(out[1].text, "终止和发送", "repair suffix without external left context")
  eq(out[1].preedit, "zhong zhi he fa song", "retain original preedit")
  eq(tostring(out[1]._end), tostring(#raw), "complete input coverage")
  assert(texts(out):find("终止合法送", 1, true), "original sentence retained")
  assert(not texts(out):find("核发送", 1, true), "wrong reading rejected")
  assert(#MOCK.texts <= 12, "model pool bounded")
  translator({["he fa song"]={
    cand("和发送", 0, "completion", 0, 10, "", "he fa song"),
    cand("和发送", 0, "sentence", 0, 9, "", "he fa song"),
    cand("和发送", 0, "sentence", 0, 10, "", "he fa sheng"),
  }})
  out = run_filter(PF, raw, cs, nil, {["prediction/strength"]=1})
  assert(not texts(out):find("和发送", 1, true), "partial and fuzzy suffixes rejected")
  Component = {Translator=function() error("dictionary unavailable") end}
  out = run_filter(PF, raw, cs, nil, {["prediction/strength"]=1})
  assert(#out >= #cs, "dictionary error preserves existing hypotheses")
  MOCK.score_err = "failure"
  out = run_filter(PF, raw, cs, nil, {["prediction/strength"]=1})
  eq(texts(out), texts(cs), "model failure preserves original candidates")
end

-- 39) Generated sentences have equal arrival priors; a worse native result gets no group bonus.
do
  local raw = "zhongzhihefasong"
  local cs = {
    cand("中止合法送", 0, "sentence", 0, #raw, "", "zhong zhi he fa song"),
    cand("终止和发送", 0, "sentence", 0, #raw, "", "zhong zhi he fa song"),
    cand("中止和发送", 0, "sentence", 0, #raw, "", "zhong zhi he fa song"),
  }
  local props = capture_props(raw, "终止合法送")
  props["prediction/pre_native_top"] = "终止合法送"
  props["prediction/sentences_prepared"] = raw
  props["prediction/sentence_expanded"] = raw
  props["prediction/baseline_type"] = "sentence"
  MOCK.score_by_text = {[""]={
    ["终止合法送"]=-28.15, ["中止合法送"]=-29.41,
    ["终止和发送"]=-28.03, ["中止和发送"]=-27.26,
  }}
  local out = run_filter(PF, raw, cs, props)
  eq(out[1].text, "中止和发送", "late generated whole sentence not penalized by insertion index")
  assert(texts(out):find("终止合法送", 1, true), "baseline retained after group ranking")
  props["nova_pins"] = "locked"
  out = run_filter(PF, raw, cs, props)
  eq(texts(out), texts(cs), "locked input not subject to group ranking")
end
'''


def main():
    NW_FREQ.write_text("", encoding="utf-8")
    # 真实 DLL + 轻量模型只复制到临时目录，不碰仓库文件。
    (TMP / "lua").mkdir(parents=True, exist_ok=True)
    (TMP / "neural").mkdir(parents=True, exist_ok=True)
    (SHARED / "neural").mkdir(parents=True, exist_ok=True)
    shutil.copyfile(ROOT / "dev" / "temp" / "neural" / "wenshu_neural.dll",
                    TMP / "lua" / "wenshu_neural.dll")
    shutil.copyfile(ROOT / "packaging" / "assets" / "neural" / "sentence-model.safetensors",
                    TMP / "neural" / "sentence-model.safetensors")
    # 每个用例新建 Lua state：native 模块/模型缓存是进程级的，测试之间必须隔离。
    blocks = [b for b in re.split(r"(?m)^(?=-- \d+\))", TESTS) if b.strip()]
    for block in blocks:
        run_lua(block)
    print("PASS prediction filter: successful rerank, nova/msime source, baseline restore, "
          "same-range protection, length normalization, pins/special/off/empty passthrough, "
          "no-model/nonfinite/count fallback, two-session isolation, guard-revert source safety, "
          "capture snapshot, real DLL + model end-to-end, "
          "custom_phrase protection, global 3-page order, guard_only tail streaming, "
          "nova_bridge global_pool config, non-Han skip, Nova fusion, duplicate removal, "
          "no-context strength, Nova gap guard, sentence rerank, no_candidates safety, "
          "whole-sentence expansion bounds/guards, context-gain promotion and negative control")


if __name__ == "__main__":
    main()

-- nova_weight.lua — 融合 Nova（GPT-2 整句）候选与常规候选的权重
-- 位置：必须排在 nova_badge / wenshu_pin 之后，nova_probe / grid_guard 之前。
--
-- 规则（对应产品需求）：
--   1. Nova 改写后的首候选与常规首候选相同时，权重相加（同一词直接保留第一）。
--   2. 不同时比较权重：Nova 默认占主导（nova_weight/base），但可被
--      a) 常规权重明显更高的候选（quality > Nova 分数，例如 custom_phrase 99）；
--      b) 用户单字输入频率较高的候选（nova_lm/user_freq.txt 的计数加成）打破。
--   3. 只输入单字（一个音节）时，Nova 权重临时降到 single_syllable_base，
--      常规输入法的最高权重候选排第一。
--
-- 识别 Nova 是否改写：nova_bridge 在 C++ nova_lm_filter 之前把「交给引擎的首候选」
-- 写进 nova_bridge/top；改写后首候选文本会与它不同。与 nova_badge 同一判据。
--
-- 可调参数（rime_ice.custom.yaml 的 patch: 下）：
--   nova_weight/enabled: true
--   nova_weight/base: 2.28                 # 多音节时 Nova 的基础权重
--   nova_weight/margin: 0.0                # 常规候选要超过 Nova 多少才反超
--   nova_weight/single_syllable_base: -1e9 # 单音节时 Nova 权重（相当于禁用）
--   nova_weight/single_freq_weight: 0.08   # 单字用户频率加成系数
--   nova_weight/word_freq_weight: 0.02     # 多字词用户频率加成系数
--   nova_weight/debug: false               # 写 %APPDATA%\Wenshu\nova_weight.log

local M = {}

local APP = os.getenv("APPDATA") or os.getenv("HOME") or "."
local FREQ_PATH = APP .. "/Wenshu/nova_lm/user_freq.txt"
local LOG_PATH = APP .. "/Wenshu/nova_weight.log"
local LOG_MAX = 256 * 1024

local function cfg_num(config, key, default)
  local v = config:get_double("nova_weight/" .. key)
  if v == nil then return default end
  return v
end

local function cfg_bool(config, key, default)
  local v = config:get_bool("nova_weight/" .. key)
  if v == nil then return default end
  return v
end

local function read_cfg(env)
  local c = env.engine.schema.config
  return {
    enabled = cfg_bool(c, "enabled", true),
    base = cfg_num(c, "base", 2.28),
    margin = cfg_num(c, "margin", 0.0),
    single_base = cfg_num(c, "single_syllable_base", -1e9),
    single_freq = cfg_num(c, "single_freq_weight", 0.08),
    word_freq = cfg_num(c, "word_freq_weight", 0.02),
    debug = cfg_bool(c, "debug", false),
  }
end

-- 与 nova_bridge.is_special_input 保持一致：这些输入不是拼音整句，原样放过。
local function is_special(raw)
  if raw == nil or raw == "" then return true end
  if raw:match("^%d+$") then return true end
  if raw:byte(1) == 96 then return true end
  local a, b = raw:sub(1, 1), raw:sub(2, 2)
  if a == "u" or a == "U" or a == "R" or a == "N" then return true end
  if a == "c" and b == "C" then return true end
  if a == "v" then return true end
  return false
end

-- 音节数：按元音组计数。zhi/chi/shi/ri/zi/ci/si 都是一个元音组；
-- nihao = ni + hao = 2；jixu = ji + xu = 2；wenshu = wen + shu = 2。
local function syllable_count(raw)
  local s = raw:lower():gsub("[^a-z]", "")
  local n = 0
  for _ in s:gmatch("[aeiouv]+") do n = n + 1 end
  if n < 1 then n = 1 end
  return n
end

local function load_freq(env)
  local now = os.time()
  if env._nw_freq and (now - (env._nw_freq_at or 0)) < 5 then
    return env._nw_freq
  end
  local t = {}
  local f = io.open(FREQ_PATH, "r")
  if f then
    for line in f:lines() do
      local w, c = line:match("^([^\t#]+)\t(%d+)")
      if w then t[w] = tonumber(c) end
    end
    f:close()
  end
  env._nw_freq = t
  env._nw_freq_at = now
  return t
end

local function append_log(line)
  local f = io.open(LOG_PATH, "a")
  if not f then return end
  local size = f:seek("end") or 0
  if size > LOG_MAX then
    f:close()
    f = io.open(LOG_PATH, "w")
    if not f then return end
  end
  f:write(line)
  f:close()
end

function M.func(input, env)
  local ctx = env.engine.context
  local raw = ctx.input or ""
  local cfg = read_cfg(env)

  if not cfg.enabled or is_special(raw) then
    for cand in input:iter() do yield(cand) end
    return
  end

  local list = {}
  for cand in input:iter() do list[#list + 1] = cand end
  if #list == 0 then return end

  local pre = ctx:get_property("nova_bridge/top") or ""
  local stored_raw = ctx:get_property("nova_weight/input") or ""
  local stored_pre = ctx:get_property("nova_weight/pre") or ""
  local nova_text = nil
  local q_own = 0
  local rewritten = false

  if stored_raw == raw and stored_pre == pre then
    nova_text = ctx:get_property("nova_weight/text") or ""
    if nova_text == "" then nova_text = nil end
    rewritten = (nova_text ~= nil and nova_text ~= pre)
  else
    local first_text = list[1].text
    -- wenshu_pin 会在 wenshu 输入时插入「文枢」，不是 Nova 改写。
    local pinned = (raw == "wenshu" and first_text == "文枢")
    if pre ~= "" and first_text ~= pre and not pinned then
      nova_text = first_text
      rewritten = true
    end
    ctx:set_property("nova_weight/input", raw)
    ctx:set_property("nova_weight/pre", pre)
    ctx:set_property("nova_weight/text", nova_text or "")
  end

  local freq = load_freq(env)
  local function freq_bonus(text)
    local n = freq[text] or 0
    if n <= 0 then return 0 end
    local w = (#text == 1) and cfg.single_freq or cfg.word_freq
    return w * math.log(1 + n)
  end

  if not nova_text then
    -- 首候选一致：Nova 与常规指向同一个词，权重相加。
    -- 若首候选 quality > 0，说明没有改写（或原候选仍在），
    -- nova_score = base + q_own + freq，继续与其它候选比较，
    -- 以便 custom_phrase(99) 或高频词能打破。
    nova_text = list[1].text
    for _, cand in ipairs(list) do
      if cand.text == nova_text then
        local q = cand.quality or 0
        if q > q_own then q_own = q end
      end
    end
    if q_own <= 0 then
      -- 改写后首候选 quality 被清零且原候选被 nova_badge 去重：
      -- 取不回原权重，保持第一即可（相加后必然仍是第一）。
      for _, cand in ipairs(list) do yield(cand) end
      return
    end
  else
    for _, cand in ipairs(list) do
      if cand.text == nova_text then
        local q = cand.quality or 0
        if q > q_own then q_own = q end
      end
    end
  end

  -- 记录本次用于计分的文本，保证同一输入重入时幂等
  -- （首候选一致且 quality>0 时也要记录，否则重排后 list[1] 会变）。
  ctx:set_property("nova_weight/text", nova_text)

  local syl = syllable_count(raw)
  -- 改写候选是 Nova 自己的候选：单音节时加 single_base 把它压下去。
  -- 首候选一致时该词本身是常规候选：单音节不加 Nova 基础分（常规权重最大），
  -- 多音节才加 base，实现「两个权重相加」。
  local base
  if rewritten then
    base = (syl <= 1) and cfg.single_base or cfg.base
  else
    base = (syl <= 1) and 0 or cfg.base
  end
  local nova_score = base + q_own + freq_bonus(nova_text)

  local best, best_idx, best_score = nil, nil, -1e9
  for i, cand in ipairs(list) do
    if cand.text ~= nova_text then
      local s = (cand.quality or 0) + freq_bonus(cand.text)
      if s > best_score then
        best, best_idx, best_score = cand, i, s
      end
    end
  end

  local promote = best ~= nil and best_score > nova_score + cfg.margin

  if cfg.debug then
    append_log(string.format(
      "%s\traw=%s\tsyl=%d\tpre=%s\tnova=%s\tq_own=%.3f\tnova_score=%.3f\tbest=%s\tbest_score=%.3f\tpromote=%d\n",
      os.date("%H:%M:%S"), raw, syl, pre, nova_text, q_own, nova_score,
      best and best.text or "", best_score, promote and 1 or 0))
  end

  if promote then
    yield(best)
    for i, cand in ipairs(list) do
      if i ~= best_idx then yield(cand) end
    end
  else
    for _, cand in ipairs(list) do yield(cand) end
  end
end

return M

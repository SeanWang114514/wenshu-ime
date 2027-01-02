-- prediction_filter.lua — 第二代神经候选rerank：模型 rank + 基准 rank 融合。
-- 位置：nova_weight(guard_only) 之后、menu_filter 之前。
-- 同范围候选重排；整句可从精确同音前缀候选补充有界组合假设，不自动上屏。
--
-- 配置（rime_ice.custom.yaml patch:）：
--   prediction/enabled: true
--   prediction/mode: hybrid        # hybrid | msime | off
--   prediction/model: ""          # 空=用户目录/neural/sentence-model.safetensors
--   prediction/max_candidates: 12 # <=12
--   prediction/strength: 0.65     # 模型 rank 占比；0=纯基准序，1=纯模型序
--   prediction/nova_bonus: 3.0    # Nova 改写候选在上下文一致性检查通过后的名次奖励
--   prediction/nova_max_gap: 2.5  # Nova 候选相对模型最佳的归一化分数落后上限
--   prediction/no_context_strength: 0.35 # 无左上文时模型占比，避免压过引擎基准序
-- `off` 只关闭本滤镜；Nova 自己的 nova_lm/enabled、nova_bridge/enabled 等开关不受影响。
--
-- 为什么按字符归一化：native score_sentences 返回的是逐字符 logP 之和（未归一化，
-- sentence_model.h:147-157 / sentence_model.cpp:1189-1198）。直接用总分会让短句恒压长句。
-- 这里以 score / max(1, 汉字数) 给模型排序，再与基准 rank 融合；纯 ASCII/翻译候选
-- 没有汉字，不参加中文神经重排（避免 "Feb." 这类 4 字符候选靠长度优势压制中文词）。
-- 绝不把 librime quality 与 logprob 相加。
local M = {}
local composition_context = require("composition_context")
local pinyin_correction = require("pinyin_correction")

local MODEL_LIMIT = 12
local MAX_TEXT_CHARS = 64
local MAX_CONTEXT_BYTES = 192

local SKIP_TYPES = {
  raw = true, nova_hold = true, vact = true, vfav = true,
  completion = true, nova_block = true,
}

local NEURAL, MODEL_PATH, MODEL_OK, MODEL_VERSION = nil, nil, false, ""

local function call(obj, method, ...)
  local f = obj and obj[method]
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, obj, ...)
  if ok then return v end
  return nil
end

local function field(c, key)
  local ok, v = pcall(function() return c[key] end)
  if ok then return v end
  return nil
end

local function get(ctx, key)
  local v = call(ctx, "get_property", key)
  if v == nil then return "" end
  return tostring(v)
end

local function set(ctx, key, value)
  call(ctx, "set_property", key, value == nil and "" or tostring(value))
end

local function cfg(config, getter, key, default)
  local v = call(config, getter, "prediction/" .. key)
  if v == nil then return default end
  return v
end

local function read_cfg(env)
  local c = env.engine.schema.config
  local mode = cfg(c, "get_string", "mode", "hybrid")
  if mode ~= "hybrid" and mode ~= "msime" and mode ~= "off" then mode = "hybrid" end
  local model = cfg(c, "get_string", "model", "")
  local n = math.floor(cfg(c, "get_double", "max_candidates", MODEL_LIMIT))
  if n < 1 or n > MODEL_LIMIT then n = MODEL_LIMIT end
  local strength = cfg(c, "get_double", "strength", 0.65)
  if strength < 0 then strength = 0 elseif strength > 1 then strength = 1 end
  local no_context_strength = cfg(c, "get_double", "no_context_strength", 0.35)
  if no_context_strength < 0 then no_context_strength = 0
  elseif no_context_strength > 1 then no_context_strength = 1 end
  local nova_bonus = cfg(c, "get_double", "nova_bonus", 3.0)
  if nova_bonus < 0 then nova_bonus = 0 end
  local nova_max_gap = cfg(c, "get_double", "nova_max_gap", 2.5)
  if nova_max_gap < 0 then nova_max_gap = 0 end
  return {
    enabled = cfg(c, "get_bool", "enabled", true),
    mode = mode,
    model = model,
    max_candidates = n,
    strength = strength,
    no_context_strength = no_context_strength,
    nova_bonus = nova_bonus,
    nova_max_gap = nova_max_gap,
    transpose_correction = cfg(c, "get_bool", "transpose_correction", true),
  }
end

local function user_dir()
  local ok, d = pcall(rime_api.get_user_data_dir)
  if ok and type(d) == "string" and d ~= "" then return d end
  return "."
end

local function shared_dir()
  local ok, d = pcall(rime_api.get_shared_data_dir)
  if ok and type(d) == "string" and d ~= "" then return d end
  return nil
end

local function model_paths(configured)
  local paths = {}
  local function add(path)
    if not path or path == "" then return end
    for _, existing in ipairs(paths) do
      if existing == path then return end
    end
    paths[#paths + 1] = path
  end
  if configured == "" then
    add(user_dir() .. "/neural/sentence-model.safetensors")
    local shared = shared_dir()
    if shared then add(shared .. "/neural/sentence-model.safetensors") end
  elseif not configured:match('^%a:') and not configured:match('^[/\\]') then
    add(user_dir() .. '/' .. configured)
    local shared = shared_dir()
    if shared then add(shared .. '/' .. configured) end
  else
    add(configured)
  end
  return paths
end

local function neural_module()
  if NEURAL == false then return nil end
  if NEURAL then return NEURAL end
  local dll = user_dir() .. "/lua/wenshu_neural.dll"
  local ok, opener, err = pcall(package.loadlib, dll, "luaopen_wenshu_neural")
  if not ok or type(opener) ~= "function" then NEURAL = false; return nil end
  local ok2, m = pcall(opener)
  if not ok2 or type(m) ~= "table" or type(m.score) ~= "function" then
    NEURAL = false
    return nil
  end
  NEURAL = m
  return m
end

local function load_model(m, model_path)
  if MODEL_OK and MODEL_PATH == model_path then return true end
  -- 原生模块是 function-style 导出，不能传 self。
  local ok, res, err = pcall(m.load, model_path)
  if not ok or res ~= true then return false, err or "load_failed" end
  MODEL_OK, MODEL_PATH = true, model_path
  local info = {}
  pcall(function() info = m.info() or {} end)
  MODEL_VERSION = table.concat({
    tostring(m._VERSION or ""), tostring(info.backend or ""),
    tostring(info.max_candidates or ""), tostring(info.max_chars or ""),
  }, "|")
  return true
end

local function utf8_chars(s)
  local out, i, n = {}, 1, #s
  while i <= n do
    local b = s:byte(i)
    local len = 1
    if b >= 0xF0 then len = 4 elseif b >= 0xE0 then len = 3 elseif b >= 0xC0 then len = 2 end
    if i + len - 1 > n then len = 1 end
    out[#out + 1] = s:sub(i, i + len - 1)
    i = i + len
  end
  return out
end

local function char_count(s)
  return #utf8_chars(s or "")
end

local function is_han_cp(cp)
  return (cp >= 0x3400 and cp <= 0x4DBF)
      or (cp >= 0x4E00 and cp <= 0x9FFF)
      or (cp >= 0xF900 and cp <= 0xFAFF)
      or (cp >= 0x20000 and cp <= 0x2FA1F)
end

local function han_count(s)
  local n = 0
  for _, ch in ipairs(utf8_chars(s or "")) do
    local a = ch:byte(1) or 0
    local cp = a
    if a >= 0xF0 then
      cp = ((a % 16) * 262144) + ((ch:byte(2) or 128) % 64) * 4096
         + ((ch:byte(3) or 128) % 64) * 64 + ((ch:byte(4) or 128) % 64)
    elseif a >= 0xE0 then
      cp = ((a % 16) * 4096) + ((ch:byte(2) or 128) % 64) * 64
         + ((ch:byte(3) or 128) % 64)
    elseif a >= 0xC0 then
      cp = ((a % 32) * 64) + ((ch:byte(2) or 128) % 64)
    end
    if is_han_cp(cp) then n = n + 1 end
  end
  return n
end

local function all_han(s)
  return s ~= "" and han_count(s) == char_count(s)
end

local function truncate_bytes(s, max)
  s = s or ""
  if #s <= max then return s end
  local start = #s - max + 1
  while start <= #s and s:byte(start) >= 128 and s:byte(start) < 192 do start = start + 1 end
  return s:sub(start)
end

local function is_special(raw, ctx)
  if raw == nil or raw == "" then return true end
  if raw == "wenshu" then return true end  -- 品牌词由 wenshu_pin 置顶，神经层不得挤掉
  if raw:match("^%d+$") or raw:byte(1) == 96 then return true end
  local a, b = raw:sub(1, 1), raw:sub(2, 2)
  if a == "u" or a == "U" or a == "R" or a == "N" or a == "v" then return true end
  if a == "c" and b == "C" then return true end
  if raw:match("[^a-z]") then return true end
  local ok, ascii = pcall(function() return ctx:get_option("ascii_mode") end)
  return ok and ascii == true
end

local function esc(v)
  return (tostring(v or ""):gsub("\31", "\\31"):gsub("|", "\\124"))
end

local function key_of(c)
  return table.concat({
    esc(field(c, "text")), esc(field(c, "quality")), esc(field(c, "start")),
    esc(field(c, "_end")), esc(field(c, "type")), esc(field(c, "comment")),
    esc(field(c, "preedit")),
  }, "|")
end

local function shadow(c, typ, text, comment)
  local out
  if type(ShadowCandidate) == "function" then
    out = ShadowCandidate(c, typ, text, comment)
  else
    out = {
      text = text, quality = field(c, "quality"), start = field(c, "start"),
      _end = field(c, "_end"), type = typ, comment = comment, preedit = field(c, "preedit"),
    }
  end
  pcall(function()
    out.quality = field(c, "quality")
    out.start = field(c, "start")
    out._end = field(c, "_end")
    out.preedit = field(c, "preedit")
  end)
  return out
end

-- 只构造 prediction_capture 留下的基准首候选，不改传入列表；
-- 真正进入神经重排时才并入工作列表，无候选/模型失败时绝不覆盖 Nova 改写。
local function baseline_candidate(list, ctx, raw, range_start, range_end)
  if get(ctx, "prediction/captured") ~= "1" then return nil end
  if get(ctx, "prediction/baseline_raw") ~= raw then return nil end
  local text = get(ctx, "prediction/baseline_text")
  if text == "" then return nil end
  local guard = get(ctx, "prediction/guard_reverted") == "1"
      or get(ctx, "nova_weight/guard_reverted") == "1"
  if guard then return nil end
  local start = tonumber(get(ctx, "prediction/baseline_start")) or 0
  local finish = tonumber(get(ctx, "prediction/baseline_end")) or 0
  if start ~= range_start or finish ~= range_end then return nil end
  local key = table.concat({
    esc(text), esc(get(ctx, "prediction/baseline_quality")), esc(start), esc(finish),
    esc(get(ctx, "prediction/baseline_type")), esc(get(ctx, "prediction/baseline_comment")),
    esc(get(ctx, "prediction/baseline_preedit")),
  }, "|")
  local first = list[1]
  if not first or tostring(field(first, "text") or "") == text then return nil end
  for _, c in ipairs(list) do
    if key_of(c) == key then return nil end
  end
  return shadow(first, get(ctx, "prediction/baseline_type"), text,
                get(ctx, "prediction/baseline_comment"))
end

local function eligible(c, range_start, range_end, blocked)
  local text = field(c, "text")
  if type(text) ~= "string" or text == "" then return false end
  if han_count(text) == 0 then return false end
  if blocked ~= "" and text == blocked then return false end
  if field(c, "start") ~= range_start or field(c, "_end") ~= range_end then return false end
  local typ = tostring(field(c, "type") or "")
  if SKIP_TYPES[typ] then return false end
  if typ == "custom_phrase" and (tonumber(field(c, "quality")) or 0) >= 50 then return false end
  return char_count(text) <= MAX_TEXT_CHARS
end

local function collect_eligible(prefix, range_start, range_end, blocked, limit)
  local positions, texts, dropped, seen = {}, {}, {}, {}
  for i = 1, limit do
    local c = prefix[i]
    if c and eligible(c, range_start, range_end, blocked) then
      local text = tostring(field(c, "text"))
      if seen[text] then
        dropped[i] = true
      else
        seen[text] = true
        positions[#positions + 1] = i
        texts[#texts + 1] = text
      end
    end
  end
  return positions, texts, dropped
end

local function syllables(candidate)
  local preedit = tostring(field(candidate, "preedit") or "")
  if preedit == "" or preedit:find("[^a-z '%s]") then return nil end
  local parts = {}
  for part in preedit:gmatch("[a-z]+") do parts[#parts + 1] = part end
  return parts
end

local function suffix_candidates(env, parts, first)
  local key = table.concat(parts, " ", first)
  local cached = env._pf_suffix_cache or {}
  if cached[key] then return cached[key] end
  if not Component or not Component.Translator or not Segment or not Set then return {} end
  env._pf_suffix_translator = env._pf_suffix_translator or
      Component.Translator(env.engine, env.engine.schema, "translator", "script_translator")
  local segment = Segment(0, #key)
  segment.tags = Set { "abc" }
  local translation = env._pf_suffix_translator:query(key, segment)
  local result, seen, examined = {}, {}, 0
  if translation then
    for candidate in translation:iter() do
      examined = examined + 1
      if examined > 24 or #result >= 2 then break end
      local text = tostring(field(candidate, "text") or "")
      local reading = syllables(candidate)
      local count = #parts - first + 1
      local exact = reading and #reading == count
      if exact then
        for index, part in ipairs(reading) do
          if part ~= parts[first + index - 1] then exact = false; break end
        end
      end
      local typ = field(candidate, "type")
      if exact and (typ == "phrase" or typ == "sentence")
          and field(candidate, "start") == 0 and field(candidate, "_end") == #key
          and char_count(text) == count and all_han(text) and not seen[text] then
        result[#result + 1] = text
        seen[text] = true
      end
    end
  end
  env._pf_suffix_count = (env._pf_suffix_count or 0) + 1
  if env._pf_suffix_count > 32 then cached = {}; env._pf_suffix_count = 1 end
  cached[key] = result
  env._pf_suffix_cache = cached
  return result
end

local function expand_sentences(work, raw, range_start, range_end, blocked, limit, env)
  local base = work[1]
  if not base or field(base, "type") ~= "sentence"
      or field(base, "start") ~= range_start or field(base, "_end") ~= range_end then
    return work
  end
  local parts = syllables(base)
  local base_text = tostring(field(base, "text") or "")
  local chars = utf8_chars(base_text)
  if not parts or #parts < 3 or #parts ~= #chars or not all_han(base_text)
      or table.concat(parts) ~= raw:sub(range_start + 1, range_end) then return work end
  local seen, extra = {}, {}
  local full_count = 0
  for _, candidate in ipairs(work) do
    seen[tostring(field(candidate, "text") or "")] = true
    if eligible(candidate, range_start, range_end, blocked) then full_count = full_count + 1 end
  end
  for _, candidate in ipairs(work) do
    if #extra >= math.min(4, math.max(0, limit - full_count)) then break end
    local prefix = syllables(candidate)
    local text = tostring(field(candidate, "text") or "")
    if prefix and #prefix >= 2 and #prefix < #parts
        and field(candidate, "type") == "phrase"
        and field(candidate, "start") == range_start and all_han(text) and #prefix == char_count(text)
        and field(candidate, "_end") == range_start + #table.concat(prefix) then
      local exact = true
      for index, part in ipairs(prefix) do
        if part ~= parts[index] then exact = false; break end
      end
      if exact then
        local combined = text .. table.concat(chars, "", #prefix + 1)
        if not seen[combined] and combined ~= blocked then
          seen[combined] = true
          extra[#extra + 1] = shadow(base, "sentence", combined, "")
        end
      end
    end
  end
  if #parts <= 12 then
    local budget = math.min(8, math.max(0, limit - full_count))
    for first = math.max(2, #parts - 2), #parts - 1 do
      if #extra >= budget then break end
      local prefixes = { table.concat(chars, "", 1, first - 1) }
      for _, candidate in ipairs(work) do
        local reading = syllables(candidate)
        local text = tostring(field(candidate, "text") or "")
        if reading and #reading == first - 1 and char_count(text) == #reading
            and all_han(text) and field(candidate, "type") == "phrase"
            and field(candidate, "start") == range_start
            and field(candidate, "_end") == range_start + #table.concat(reading) then
          local exact = true
          for index, part in ipairs(reading) do
            if part ~= parts[index] then exact = false; break end
          end
          if exact then prefixes[#prefixes + 1] = text end
        end
      end
      local ok, tails = pcall(suffix_candidates, env, parts, first)
      if ok then
        for _, tail in ipairs(tails) do
          for _, prefix in ipairs(prefixes) do
            local combined = prefix .. tail
            if tail ~= table.concat(chars, "", first) and #extra < budget
                and not seen[combined] and combined ~= blocked then
              seen[combined] = true
              extra[#extra + 1] = shadow(base, "sentence", combined, "")
            end
          end
        end
      end
    end
  end
  if #extra == 0 then return work end
  local expanded, inserted = {}, false
  for _, candidate in ipairs(work) do
    if not inserted and field(candidate, "_end") ~= range_end then
      for _, item in ipairs(extra) do expanded[#expanded + 1] = item end
      inserted = true
    end
    expanded[#expanded + 1] = candidate
  end
  if not inserted then
    for _, item in ipairs(extra) do expanded[#expanded + 1] = item end
  end
  return expanded
end

local function model_scores(m, context, texts)
  local ok, scores = pcall(m.score, context, texts)
  if not ok or type(scores) ~= "table" or #scores ~= #texts then
    return nil, "count_error"
  end
  for _, v in ipairs(scores) do
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
      return nil, "nonfinite"
    end
  end
  return scores, "ok"
end

local function compute(prefix, ctx, raw, cfg, env)
  local entry_top = prefix[1] and tostring(field(prefix[1], "text") or "") or ""
  if not cfg.enabled or cfg.mode == "off" then
    return prefix, "off", "off", entry_top, ""
  end
  local range_start, range_end = composition_context.range(ctx, raw)
  if is_special(raw:sub(range_start + 1, range_end), ctx) then
    return prefix, "special_input", "rime", entry_top, ""
  end
  if get(ctx, "nova_pins") ~= "" or get(ctx, "nova_sel") ~= "" then
    return prefix, "pins_skipped", "rime", entry_top, ""
  end

  local pre = get(ctx, "prediction/pre_native_top")
  local nova_text = (cfg.mode == "hybrid" and pre ~= "" and entry_top ~= "" and entry_top ~= pre)
      and entry_top or ""
  -- guard 已把幻觉首候选换回基准时，不能再把它标成 Nova 来源。
  if get(ctx, "prediction/guard_reverted") == "1"
      or get(ctx, "nova_weight/guard_reverted") == "1" then
    nova_text = ""
  end
  local function fallback_source()
    if nova_text ~= "" and entry_top == nova_text then return "nova" end
    return "fallback"
  end
  if cfg.strength == 0 then
    return prefix, "ok", nova_text ~= "" and "nova" or "rime", entry_top, nova_text
  end

  local context = get(ctx, "nova_context/text")
  if context == "-" then context = "" end
  context = truncate_bytes(context, MAX_CONTEXT_BYTES)
  local blocked = (get(ctx, "prediction/guard_reverted") == "1")
      and get(ctx, "prediction/guard_blocked_text") or ""
  local limit = math.min(#prefix, cfg.max_candidates)
  local positions, texts, dropped = collect_eligible(prefix, range_start, range_end, blocked, limit)
  if #positions == 0 then
    -- 没有可重排候选时绝不回填基准：否则会把 Nova 整句改写压回引擎原位。
    local source = (nova_text ~= "" and entry_top == nova_text) and "nova" or "rime"
    return prefix, "no_candidates", source, entry_top, nova_text
  end

  local m = neural_module()
  if not m then return prefix, "no_model", fallback_source(), entry_top, nova_text end
  local model_path, loaded, reason = nil, false, nil
  for _, candidate in ipairs(model_paths(cfg.model)) do
    local ok, why = load_model(m, candidate)
    if ok then
      model_path, loaded, reason = candidate, true, nil
      break
    end
    model_path = candidate
    reason = why or reason
  end
  if not loaded then
    return prefix, reason or "load_failed", fallback_source(), entry_top, nova_text
  end

  -- 只有确认进入神经重排，才把基准首候选并入工作副本；模型失败时原序返回。
  local work = prefix
  local rerank_top = entry_top
  local extra = baseline_candidate(prefix, ctx, raw, range_start, range_end)
  if extra then
    work = { extra }
    for i = 1, #prefix do work[i + 1] = prefix[i] end
    rerank_top = tostring(field(extra, "text") or "")
    limit = math.min(#work, cfg.max_candidates)
    positions, texts, dropped = collect_eligible(work, range_start, range_end, blocked, limit)
    if #positions == 0 then
      return prefix, "no_candidates", fallback_source(), entry_top, nova_text
    end
  end
  local sentence_expanded = get(ctx, "prediction/sentence_expanded") == raw
  if get(ctx, "prediction/sentences_prepared") ~= raw then
    local expanded = expand_sentences(work, raw, range_start, range_end, blocked, cfg.max_candidates, env)
    sentence_expanded = expanded ~= work
    work = expanded
  end
  limit = math.min(#work, cfg.max_candidates)
  positions, texts, dropped = collect_eligible(work, range_start, range_end, blocked, limit)

  -- 仅缓存推理结果，翻页时用当前候选对象和当前强度重新融合。
  local key = table.concat({model_path, MODEL_VERSION, context, table.concat(texts, "\0")}, "\0")
  local cache = env._pf_cache
  local scores, status = nil, "ok"
  if cache and cache.key == key then
    scores = cache.scores
  else
    scores, status = model_scores(m, context, texts)
    if scores then env._pf_cache = {key = key, scores = scores} end
  end
  if not scores then return prefix, status, fallback_source(), entry_top, nova_text end

  local ranked = {}
  for j, pos in ipairs(positions) do
    ranked[#ranked + 1] = {
      pos = pos, base = j,
      score = scores[j] / math.max(1, han_count(texts[j])),
    }
  end
  local best_score = -math.huge
  for _, item in ipairs(ranked) do
    if item.score > best_score then best_score = item.score end
  end
  local by_score = {}
  for j, item in ipairs(ranked) do by_score[j] = item end
  table.sort(by_score, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.base < b.base
  end)
  for j, item in ipairs(by_score) do item.rank = j end
  local has_context = context ~= ""
  local use_strength = cfg.strength
  local full_sentence = field(work[1], "type") == "sentence"
      and han_count(tostring(field(work[1], "text") or "")) >= 3
  if not has_context and not full_sentence and get(ctx, "prediction/captured") == "1" then
    use_strength = cfg.no_context_strength
  end
  if use_strength == 0 then
    local plain = {}
    for i, c in ipairs(work) do plain[i] = c end
    return plain, "ok", "rime", rerank_top, nova_text
  end
  local sentence_prior, sentence_best = nil, -math.huge
  for _, item in ipairs(ranked) do
    if sentence_expanded and full_sentence and field(work[item.pos], "type") == "sentence"
        and han_count(texts[item.base]) == han_count(texts[1]) then
      sentence_prior = sentence_prior or item.base
      item.prior = sentence_prior
      item.sentence_group = true
      sentence_best = math.max(sentence_best, item.score)
    end
    item.fused = (1 - use_strength) * (item.prior or item.base) + use_strength * item.rank
  end
  if (has_context or full_sentence) and nova_text ~= "" and cfg.nova_bonus > 0 then
    local nova_item = nil
    for _, item in ipairs(ranked) do
      if texts[item.base] == nova_text then nova_item = item; break end
    end
    if nova_item and (best_score - nova_item.score) <= cfg.nova_max_gap
        and (not nova_item.sentence_group or nova_item.score >= sentence_best) then
      nova_item.fused = nova_item.fused - cfg.nova_bonus
    end
  end
  table.sort(ranked, function(a, b)
    if a.fused ~= b.fused then return a.fused < b.fused end
    if a.rank ~= b.rank then return a.rank < b.rank end
    return a.base < b.base
  end)
  local confident = by_score[1]
  if confident and by_score[2] and use_strength > 0 and has_context then
    local winner = ranked[1]
    local margin = confident.score - by_score[2].score
    if confident.pos ~= winner.pos and margin >= 1.0
        and han_count(texts[confident.base]) == han_count(texts[winner.base]) then
      local empty_scores = model_scores(m, "", { texts[confident.base], texts[winner.base] })
      if empty_scores then
        local scale = math.max(1, han_count(texts[confident.base]))
        local gain = confident.score - empty_scores[1] / scale
        local winner_gain = winner.score - empty_scores[2] / scale
        if gain >= 0.25 and gain - winner_gain >= 0.05 then
          for index, item in ipairs(ranked) do
            if item == confident then table.remove(ranked, index); break end
          end
          table.insert(ranked, 1, confident)
        end
      end
    end
  end

  local out = {}
  local slot = {}
  for j, pos in ipairs(positions) do slot[pos] = j end
  for i = 1, #work do
    if not dropped[i] then
      local j = slot[i]
      if j then
        local item = ranked[j]
        out[#out + 1] = work[item.pos]
      else
        out[#out + 1] = work[i]
      end
    end
  end
  local winner = tostring(field(out[1], "text") or "")
  local source = (nova_text ~= "" and winner == nova_text) and "nova"
      or (winner ~= rerank_top and "msime" or "rime")
  return out, status, source, winner, nova_text
end

function M.prepare_sentences(prefix, ctx, raw, env)
  set(ctx, "prediction/sentences_prepared", "")
  set(ctx, "prediction/sentence_expanded", "")
  local cfg = read_cfg(env)
  if not cfg.enabled or cfg.mode == "off" or cfg.strength == 0
      or get(ctx, "nova_pins") ~= "" or get(ctx, "nova_sel") ~= "" then return prefix end
  local start, finish = composition_context.range(ctx, raw)
  if is_special(raw:sub(start + 1, finish), ctx) then return prefix end
  local ok, expanded = pcall(expand_sentences, prefix, raw, start, finish, "", cfg.max_candidates, env)
  if not ok then return prefix end
  set(ctx, "prediction/sentences_prepared", raw)
  if expanded ~= prefix then set(ctx, "prediction/sentence_expanded", raw) end
  return expanded
end

function M.func(input, env)
  local ctx = env and env.engine and env.engine.context
  if not ctx then
    for cand in input:iter() do yield(cand) end
    return
  end
  local raw = call(ctx, "get_input") or ctx.input or ""
  local cfg = read_cfg(env)
  local it, state, ctrl = input:iter()
  local prefix = {}
  for i = 1, cfg.max_candidates do
    local c = it(state, ctrl)
    if not c then break end
    prefix[i] = c
    ctrl = c
  end
  if #prefix == 0 then
    set(ctx, "prediction/source", cfg.mode == "off" and "off" or "rime")
    set(ctx, "prediction/status", "empty")
    set(ctx, "prediction/top", "")
    set(ctx, "prediction/nova_text", "")
    return
  end

  local ok, out, status, source, top, nova_text = pcall(compute, prefix, ctx, raw, cfg, env)
  if not ok then
    out, status, source = prefix, "error", "fallback"
    top = tostring(field(prefix[1], "text") or "")
    nova_text = ""
    env._pf_cache = nil
  end
  local correction = ""
  set(ctx, "prediction/correction", "")
  if ok and cfg.enabled and cfg.mode ~= "off" and cfg.strength > 0 and cfg.transpose_correction then
    local correction_ok, corrected, spelling = pcall(pinyin_correction.apply, out, ctx, raw, env, nova_text)
    if correction_ok then
      out, correction = corrected, spelling
      if correction ~= "" then
        source, status, top, nova_text = "dictionary", "corrected", out[1].text, ""
      end
    end
  end
  set(ctx, "prediction/correction", correction)
  -- 必须在 yield 之前发布：下游 badge 会在拿到候选时立即读这些属性。
  set(ctx, "prediction/source", source)
  set(ctx, "prediction/status", status)
  set(ctx, "prediction/top", top)
  set(ctx, "prediction/nova_text", nova_text)
  for _, cand in ipairs(out) do yield(cand) end
  -- 尾部：只透传，不进模型、不进缓存，也不缓存 Candidate 对象。
  while true do
    local c = it(state, ctrl)
    if not c then break end
    yield(c)
    ctrl = c
  end
end

return M

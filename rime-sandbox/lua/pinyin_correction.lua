-- pinyin_correction.lua — 相邻字母换位（typo）纠错。
-- 在 prediction_filter 的 compute 之后运行：如果当前拼音串本身不是合法拼写
-- （查不到逐字读音完全匹配的候选），或换位后的词是明显更常见的词典词，
-- 则把换位词提到候选首位。原拼写本身是合法词典词且不输给换位词时保持不动。
local M = {}
local composition_context = require("composition_context")

local EPS = 1e-9
-- 原拼写是合法拼音句子（非词典词）时，只接受足够常见的换位词典词（约词频 >= 40000）。
local SENTENCE_ORIG_MIN_QUALITY = 2.2004
-- 原拼写是词典词、且 Nova 已按上下文改写首候选时，换位词需明显更常见（约词频差 >= 40000）。
local REWRITTEN_MIN_DELTA = 0.0004
local MAX_LOOKAHEAD = 16

local PHRASE_TYPES = {
  phrase = true, user_phrase = true, custom_phrase = true,
}
-- 判断「原拼写本身是否合法」时允许整句候选：合法拼音但不是词典词时也需要知道。
local ORIG_TYPES = {
  phrase = true, user_phrase = true, custom_phrase = true, sentence = true,
}
local BASE_TYPES = {
  phrase = true, sentence = true, user_phrase = true, custom_phrase = true,
  nova_weight = true, corrected = true, pinyin_correction = true,
}

local function normalize(reading)
  return reading:lower():gsub("ü", "v"):gsub("u:", "v")
    :gsub("^([jqxy])ve", "%1ue"):gsub("^([jqxy])v", "%1u"):gsub("^([nl])ue", "%1ve")
end

local function is_phrase_type(kind)
  return kind == "phrase" or kind == "user_phrase" or kind == "custom_phrase"
end

local function exact(candidate, spelling, database, allowed)
  if not allowed[candidate.type] then return false end
  if candidate.start ~= 0 or candidate._end ~= #spelling then return false end
  local preedit = candidate.preedit or ""
  if preedit:find("[^a-z '%s]") then return false end
  local parts = {}
  for part in preedit:gmatch("[a-z]+") do parts[#parts + 1] = part end
  if #parts < 2 or #parts > 6 or table.concat(parts) ~= spelling then return false end
  local index = 0
  for _, code in utf8.codes(candidate.text) do
    index = index + 1
    if not parts[index] then return false end
    local matched = false
    for reading in database:lookup(utf8.char(code)):gmatch("%S+") do
      if normalize(reading) == normalize(parts[index]) then matched = true; break end
    end
    if not matched then return false end
  end
  return index == #parts
end

-- 一次 translation 里挑最好的精确词典词：质量（≈词频）更高者优先。
local function best_exact(translation, spelling, database, allowed)
  local best = nil
  local texts = {}
  local count = 0
  for candidate in translation:iter() do
    count = count + 1
    if count > MAX_LOOKAHEAD then break end
    if exact(candidate, spelling, database, allowed) then
      texts[candidate.text] = true
      local quality = tonumber(candidate.quality) or 0
      if not best or quality > best.quality then
        best = {
          text = candidate.text, spelling = spelling, preedit = candidate.preedit,
          quality = quality, ctype = candidate.type,
        }
      end
    end
  end
  if best then best.texts = texts end
  return best
end

local function query_best(env, spelling, allowed)
  local segment = Segment(0, #spelling)
  segment.tags = Set { "abc" }
  local translation = env._correction_translator:query(spelling, segment)
  if not translation then return nil end
  return best_exact(translation, spelling, env._correction_reverse, allowed)
end

function M.apply(list, ctx, raw, env, nova_hint)
  local function get(key) return ctx:get_property(key) or "" end
  if #list == 0 or ctx:get_option("ascii_mode") or get("nova_pins") ~= "" or get("nova_sel") ~= "" then
    return list, ""
  end
  local start, finish = composition_context.range(ctx, raw)
  local active = raw:sub(start + 1, finish)
  local base = list[1]
  local baseline_type = get("prediction/baseline_type")
  local baseline_end = tonumber(get("prediction/baseline_end"))
  if #active < 4 or #active > 18 or finish ~= #raw
      or (ctx.caret_pos and ctx.caret_pos ~= #raw)
      or active:find("[^a-z]") or active:match("^[uv]")
      or base.start ~= start or not base._end or base._end > finish or base._end <= start
      or not BASE_TYPES[base.type] then return list, "" end
  if get("prediction/captured") ~= "1" or get("prediction/baseline_raw") ~= raw
      or not ORIG_TYPES[baseline_type]
      or tonumber(get("prediction/baseline_start")) ~= start
      or not baseline_end or baseline_end <= start or baseline_end > finish then return list, "" end
  if not env._correction_translator then
    local translator = Component.Translator(env.engine, "", "script_translator@translator")
    local reverse = ReverseLookup("rime_ice")
    if not translator or not reverse then return list, "" end
    env._correction_translator, env._correction_reverse = translator, reverse
  end
  local signature = table.concat({raw, start, finish, get("prediction/baseline_text")}, "|")
  local cached = env._correction_cache
  if not cached or cached.signature ~= signature then
    local orig = query_best(env, active, ORIG_TYPES)
    if orig then orig.rank = is_phrase_type(orig.ctype) and 1 or 0 end
    local found, seen = {}, {}
    for position = 1, #active - 1 do
      local left, right = active:sub(position, position), active:sub(position + 1, position + 1)
      if left ~= right then
        local spelling = active:sub(1, position - 1) .. right .. left .. active:sub(position + 2)
        if not seen[spelling] then
          seen[spelling] = true
          local item = query_best(env, spelling, PHRASE_TYPES)
          if item then found[#found + 1] = item end
        end
      end
    end
    table.sort(found, function(a, b)
      if a.quality ~= b.quality then return a.quality > b.quality end
      return a.spelling < b.spelling
    end)
    cached = { signature = signature, orig = orig, found = found }
    env._correction_cache = cached
  end
  local orig, found = cached.orig, cached.found
  if #found == 0 then return list, "" end
  local best = found[1]
  if orig and best.text == orig.text then return list, "" end
  if best.text == tostring(base.text or "") then return list, "" end
  if #found > 1 and math.abs(found[2].quality - best.quality) < EPS then
    return list, ""
  end
  -- Nova 已按上下文改写首候选时：若它改写的词本身就是纠错拼写下的合法词典词，
  -- 不要用「退回原首候选」的纠错把它顶掉；否则纠错仍可纠正 Nova 的错误改写。
  local pre_top = get("prediction/pre_native_top")
  local nova_text = nova_hint
  if nova_text == nil then nova_text = get("prediction/nova_text") end
  local base_text = tostring(base.text or "")
  local rewritten = nova_text ~= "" and nova_text ~= pre_top and base_text == nova_text
  if rewritten and best.text == pre_top and best.texts and best.texts[nova_text] then
    return list, ""
  end
  local apply = false
  if not orig then
    apply = true
  elseif orig.rank == 1 then
    -- 原拼写已是词典词：只有更常见的换位词典词才能顶掉它。
    local delta = best.quality - orig.quality
    if rewritten then
      apply = delta + EPS >= REWRITTEN_MIN_DELTA
    else
      apply = delta > EPS
    end
  else
    -- 原拼写是合法拼音但不是词典词：2 字整句可能是词典未收的专名/生僻词，需要足够常见的
    -- 换位词典词才替换；3 字及以上整句基本是引擎拼凑的碎片，接受任意换位词典词。
    local orig_len = utf8.len(orig.text) or 1
    apply = orig_len >= 3 or best.quality >= SENTENCE_ORIG_MIN_QUALITY
  end
  if not apply then return list, "" end
  local corrected = Candidate("pinyin_correction", start, finish, best.text, "纠错→" .. best.spelling)
  corrected.preedit = base._end == finish and base.preedit or active
  corrected.quality = base.quality
  local result = { corrected }
  for _, candidate in ipairs(list) do
    if candidate.text ~= best.text or candidate.start ~= start or candidate._end ~= finish then
      result[#result + 1] = candidate
    end
  end
  return result, best.spelling
end

return M

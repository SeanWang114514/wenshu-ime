-- nova_bridge.lua
-- 全拼 -> nova_tree（词块树），给 nova_lm_filter 的 GPT-2 打分用。
-- 结构照搬 nova-macos/nova-lua/nova_sentences.lua 的解码层：
--   words_from（按段查询、按音节数分桶、每桶留 6 个）-> 束搜索整句 -> 最长词切块 -> 每块备选
-- 与 Nova 的差别只有两处：音节是全拼切出来的（不是双拼 2 字母码），
-- 且整句结果不作为候选放出去（只写进 nova_tree），面板仍用引擎自己的候选。
-- 必须排在 engine/filters 里的 nova_lm_filter 之前。

local T = require("nova_bridge_table")
local composition_context = require("composition_context")
local CODE, FREQ = T.code, T.freq

local MAX_WORD_SYLLABLES = 6   -- 一次查询覆盖的最长词（nova_sentences:8）
local WORDS_PER_SPAN = 6       -- 每段每个音节数保留几个词（:9）
local BEAM = 8                 -- 每个位置保留几条路径（:10）
local QUERY_CAP = 120          -- 一次查询最多看多少候选（:219）
local MAX_BLOCK_SYLLABLES = 3  -- 词块最多几个音节（:413）
local MAX_ALTS = 6             -- 每块备选上限（:414）
local MAX_SAME_LENGTH_ALTS = 4 -- 同长度备选先留几个（:415）
local CACHE_CAP = 2000
local MAX_INPUT = 60
local DEFAULT_PENALTY = 0.5    -- nova_bridge/word_penalty，每多一个词罚一点，压住过度切分

local M = {}

local cache, cache_n = {}, 0

-- ---------------------------------------------------------------- 特殊输入直通
-- u/U（拆字反查、Unicode）、R（数字大写）、cC（计算器）、N（农历）、v+数字（标点）
-- 以及反查引导符，都是 recognizer 模式的特殊功能。它们不是拼音整句，
-- 不能写 nova_tree：否则后面的 nova_lm_filter 会对着空/错的树调 GPT-2
-- （旧版 rime.dll 甚至会在这里崩）。这里清空树并原样放过候选，让 GPT-2 完全不参与。
local function is_special_input(raw)
  if raw == nil or raw == "" then return false end
  if raw:match("^%d+$") then return true end
  if raw:byte(1) == 96 then return true end
  local a, b = raw:sub(1, 1), raw:sub(2, 2)
  if a == "u" or a == "U" then return true end
  if a == "R" or a == "N" then return true end
  if a == "c" and b == "C" then return true end
  if a == "v" then return true end                 -- v 菜单/标点（rime_ice 里 v 优先于拼音 ü）
  return false
end

-- 数字处理器用等长零宽串显示收藏词候选；该 composition 不是拼音，不参与 GPT-2。
local function is_num_live_ghost(raw, ctx)
  local buf = ctx:get_property("num_live_buf") or ""
  if buf == "" or not buf:match("^%d+$") then return false end
  return raw:match("^[\226\128\139]+$") ~= nil and #raw == #buf * 3
end

local function pass_through(input, env, raw)
  local ctx = env.engine.context
  ctx:set_property("nova_bridge/top", "")
  ctx:set_property("nova_tree", "")
  ctx:set_property("nova_tree_groups", "")
  ctx:set_property("nova_tree_input", raw)
  ctx:set_property("nova_lm", "")
  ctx:set_property("nova_pins", "")
  ctx:set_property("nova_sel", "")
  env._last_sig = nil
  env._last_input = raw
  for c in input:iter() do
    -- 纯数字由 processor 已直接提交；过滤引擎的 raw/“原始输入”回显，
    -- 但保留真实数字 translator 候选。
    local numeric_raw = raw:match("^%d+$") ~= nil
    local placeholder = numeric_raw and
      (c.text == raw or c.type == "raw" or c.type == "nova_hold" or
       (c.comment or ""):find("原始输入", 1, true) ~= nil)
    if not placeholder then yield(c) end
  end
end

-- ---------------------------------------------------------------- 工具
local function code_of(syl)
  local c = CODE[syl]
  if c then return c end
  local alt
  if syl:find("^[jqxy]ve") then
    alt = syl:gsub("^([jqxy])ve", "%1ue")
  elseif syl:find("^[jqxy]v") then
    alt = syl:gsub("^([jqxy])v", "%1u")
  elseif syl:find("^[nl]ue") then
    alt = syl:gsub("^([nl]ue)", "%1" .. "ve")
  end
  if alt then return CODE[alt] end
  return nil
end

local function chars_of(text)
  local out, i = {}, 1
  while i <= #text do
    local b = text:byte(i)
    local len = 1
    if b >= 0xF0 then len = 4
    elseif b >= 0xE0 then len = 3
    elseif b >= 0xC0 then len = 2 end
    out[#out + 1] = text:sub(i, i + len - 1)
    i = i + len
  end
  return out
end

local function char_count(text)
  return #chars_of(text)
end

local function is_cjk(ch)
  local b = ch:byte(1)
  if not b or b < 0xE0 then return false end
  return b >= 0xE3 and b <= 0xE9
end

local function all_cjk(text)
  for _, ch in ipairs(chars_of(text)) do
    if not is_cjk(ch) then return false end
  end
  return true
end

-- ---------------------------------------------------------------- 音节切分
-- 全拼：1~6 个字母，按音节词频做 DP，要求正好铺满整个输入。
-- 每个音节扣 SYL_PEN：词频是 1e6~2e8（log 14~19），扣 20 后「多切一个音节」必然亏，
-- 于是 DP 等价于「音节数最少的切法里取词频乘积最大」，不会把 tian 拆成 ti+an。
local SYL_PEN = 20.0

-- 照 Nova 的三件事，全部折进音节 DP（每个候选音节带一个罚分）：
--   1. 末音节只打一半 -> 按前缀词频猜完（nova_quanpin.lua 的末尾半音节处理）
--   2. 简拼（n / h / zh / ch / sh 这种只有声母）-> 展成几个最可能的完整音节，
--      由后面的词层 DP 自己挑（Nova 用 'V' 通配 + 声母二元词频，这里等价地交给词层）
--   3. 近似音（zh/z、ang/an…）-> 默认关（用户方案里已有 fuzzy_filter），配置打开才参与
local FUZZY_PEN = 1.2
local PARTIAL_PEN = 7.0
local SHORT_PEN = 3.5
local SHORT_TOP = 12
local SEG_BEAM = 8
local prefix_top, prefix_best

local function build_prefix()
  prefix_top, prefix_best = {}, {}
  for syl, f in pairs(FREQ) do
    for len = 1, #syl - 1 do
      local pre = syl:sub(1, len)
      local list = prefix_top[pre]
      if not list then list = {}; prefix_top[pre] = list end
      list[#list + 1] = { syl = syl, f = f }
      local cur = prefix_best[pre]
      if not cur or f > cur.f then prefix_best[pre] = { syl = syl, f = f } end
    end
  end
  for _, list in pairs(prefix_top) do
    table.sort(list, function(a, b) return a.f > b.f end)
  end
end

local FUZZY_RULES = {
  { "^zh", "z" }, { "^z", "zh" },
  { "^ch", "c" }, { "^c", "ch" },
  { "^sh", "s" }, { "^s", "sh" },
  { "ang$", "an" }, { "an$", "ang" },
  { "eng$", "en" }, { "en$", "eng" },
  { "ing$", "in" }, { "in$", "ing" },
  { "^n", "l" }, { "^l", "n" },
}

local function syllable_options(sub, is_last, fuzzy_on)
  local out = {}
  if code_of(sub) then out[#out + 1] = { syl = sub, pen = 0 } end
  -- 近似音：只对「打错但仍是合法拼音」输入有意义，而用户方案里本来就有 fuzzy_filter，
  -- 所以默认关闭，只在配置显式打开时参与。
  for _, rule in ipairs(fuzzy_on and FUZZY_RULES or {}) do
    local v = sub:gsub(rule[1], rule[2])
    if v ~= sub and code_of(v) then
      local dup = false
      for _, o in ipairs(out) do if o.syl == v then dup = true end end
      if not dup then out[#out + 1] = { syl = v, pen = FUZZY_PEN } end
    end
  end
  -- 前缀展开：末音节用「只猜一个最可能的」（打一半），中间音节用简拼展开 top N。
  if #out == 0 or (not is_last) then
    if not prefix_top then build_prefix() end
    local list = prefix_top[sub]
    if list then
      local limit = is_last and 1 or SHORT_TOP
      local pen = is_last and PARTIAL_PEN or SHORT_PEN
      for i = 1, math.min(limit, #list) do
        local syl = list[i].syl
        if syl ~= sub then
          local dup = false
          for _, o in ipairs(out) do if o.syl == syl then dup = true end end
          if not dup then out[#out + 1] = { syl = syl, pen = pen } end
        end
      end
    end
  end
  return out
end

-- 返回最多 SEG_BEAM 条切分假设（纯全拼时通常只有 1 条）。
local function segment(raw, raw_fuzzy)
  local n = #raw
  if n == 0 then return nil end
  if not prefix_top then build_prefix() end
  local states = { [0] = { { score = 0, pen = 0, syls = {} } } }
  for pos = 0, n - 1 do
    local cur = states[pos]
    if cur then
      for _, st in ipairs(cur) do
        for len = 1, 6 do
          local stop = pos + len
          if stop > n then break end
          local sub = raw:sub(pos + 1, stop)
          for _, o in ipairs(syllable_options(sub, stop == n, raw_fuzzy)) do
            local f = FREQ[o.syl] or 1
            local bucket = states[stop]
            if not bucket or (#bucket < SEG_BEAM * 4) then
              if not bucket then bucket = {}; states[stop] = bucket end
              local syls = { table.unpack(st.syls) }
              syls[#syls + 1] = {
                syl = o.syl, code = code_of(o.syl), s = pos + 1, e = stop, pen = o.pen,
              }
              bucket[#bucket + 1] = {
                score = st.score + math.log(f) - SYL_PEN - o.pen,
                pen = st.pen + o.pen,
                syls = syls,
              }
            end
          end
        end
      end
      for k = 1, 6 do
        local b = states[pos + k]
        if b and #b > SEG_BEAM then
          table.sort(b, function(x, y) return x.score > y.score end)
          for i = #b, SEG_BEAM + 1, -1 do b[i] = nil end
        end
      end
    end
  end
  local final = states[n]
  if not final or #final == 0 then return nil end
  table.sort(final, function(x, y) return x.score > y.score end)
  local out = {}
  for i = 1, math.min(SEG_BEAM, #final) do
    local seg = final[i].syls
    seg.score, seg.pen = final[i].score, final[i].pen
    out[i] = seg
  end
  return out
end

-- ---------------------------------------------------------------- 段查询
local function translator_of(env)
  if not env._tr then
    env._tr = Component.Translator(env.engine, "", "script_translator@translator")
  end
  return env._tr
end

-- 从 first 这个音节开始，一次查 MAX_WORD_SYLLABLES 个音节，
-- 返回 by_len[音节数] = { {text=, q=, lq=}, ... }（照 nova_sentences.words_from）
local function norm_syllable(s)
  s = tostring(s or ""):lower():gsub("ü", "v"):gsub("u:", "v"):gsub("['’]", "")
  s = s:gsub("^([jqxy])ve", "%1ue"):gsub("^([jqxy])v", "%1u")
  s = s:gsub("^([nl])ue", "%1ve")
  return s
end

local function comment_syllables(comment)
  local hint = comment:match("^［(.-)］$") or comment:match("［([^］]*)］")
  if not hint then
    hint = comment:match("^%[(.-)%]$") or comment:match("%[([^%]]*)%]")
  end
  if not hint then return nil end
  local out = {}
  for tok in hint:gmatch("%S+") do
    tok = norm_syllable(tok)
    if tok == "" or not tok:match("^[a-z]+$") then return {} end
    out[#out + 1] = tok
  end
  return out
end

-- script_translator 的 query 会把模糊派生词（如 xiang ge -> 献歌［xian ge］）一起返回；
-- 只保留注释读音与目标音节逐位精确一致的词，避免错误读音混进 GPT-2 词树。
local function exact_reading_matches(comment, sy, first, count)
  if type(comment) ~= "string" or comment == "" then return true end
  local syls = comment_syllables(comment)
  if syls == nil then return true end
  if #syls ~= count then return false end
  for i = 1, count do
    local expected = sy[first + i - 1]
    if not expected or norm_syllable(expected.syl) ~= syls[i] then
      return false
    end
  end
  return true
end

local function words_from(env, sy, first)
  local last = math.min(#sy, first + MAX_WORD_SYLLABLES - 1)
  local key = {}
  for i = first, last do key[#key + 1] = sy[i].syl end
  -- 必须用空格分隔音节：词库 code 形如 "ren he"；直接拼成 "renghe"
  -- 会让 script_translator 把 reng+he 误读成 ren+he（吞掉 g，得到「任何」）。
  key = table.concat(key, " ")

  local hit = cache[key]
  if hit then return hit end

  local by_len, seen_txt = {}, {}
  local ok, err = pcall(function()
    local seg = Segment(0, #key)
    seg.tags = Set { "abc" }
    local tr = translator_of(env):query(key, seg)
    if not tr then return end
    local nxt, this = tr:iter()
    local seen_n = 0
    while seen_n < QUERY_CAP do
      local cand = nxt(this)
      if not cand then break end
      seen_n = seen_n + 1
      if cand.type ~= "sentence" and cand.type ~= "completion"
         and all_cjk(cand.text) then
        local count = char_count(cand.text)
        if count >= 1 and count <= last - first + 1
           and exact_reading_matches(cand.comment, sy, first, count) then
          local out = by_len[count]
          if not out then out = {}; by_len[count] = out; seen_txt[count] = {} end
          local q = cand.quality or 0
          if q > 0 and #out < WORDS_PER_SPAN and not seen_txt[count][cand.text] then
            seen_txt[count][cand.text] = true
            out[#out + 1] = { text = cand.text, q = q, lq = math.log(q) }
          end
        end
      end
    end
  end)
  if not ok then
    if env.debug then
      local f = io.open((os.getenv("APPDATA") or ".") .. "/Wenshu/nova_lm/bridge.log", "a")
      if f then
        f:write(string.format("%s  QUERY-ERR key=%s %s\n", os.date("%H:%M:%S"), key, tostring(err)))
        f:close()
      end
    end
    by_len = {}
  end
  if cache_n >= CACHE_CAP then cache, cache_n = {}, 0 end
  cache[key] = by_len
  cache_n = cache_n + 1
  return by_len
end

local function best_paths(ext, beam)
  table.sort(ext, function(a, b) return a[2] > b[2] end)
  local seen, out = {}, {}
  for _, p in ipairs(ext) do
    if not seen[p[1]] then
      seen[p[1]] = true
      out[#out + 1] = p
      if #out >= (beam or BEAM) then break end
    end
  end
  return out
end

-- 与 nova_sentences.sentences 同构：位置 i 保留 BEAM 条路径
local function decode(env, sy)
  local penalty = env.penalty or DEFAULT_PENALTY
  local n = #sy
  local pend = {}
  for i = 1, n do pend[i] = {} end
  local paths = { [0] = { { "", 0, {} } } }
  for first = 1, n do
    local starts = paths[first - 1]
    if starts then
      for count, words in pairs(words_from(env, sy, first)) do
        local bucket = pend[first + count - 1]
        if bucket then
          for _, w in ipairs(words) do
            for _, p in ipairs(starts) do
              local spans = { table.unpack(p[3]) }
              spans[#spans + 1] = { first = first, last = first + count - 1, text = w.text }
              bucket[#bucket + 1] = { p[1] .. w.text, p[2] + w.lq - penalty, spans }
            end
          end
        end
      end
    end
    if #pend[first] > 0 then paths[first] = best_paths(pend[first], BEAM) end
  end
  local top = paths[n]
  local best = top and top[1]
  if not best then return nil end
  -- 与第二名的差距（log 质量单位）：太小说明解码器自己也没把握
  local margin = 0
  for k = 2, #top do
    if top[k][1] ~= best[1] then margin = best[2] - top[k][2]; break end
  end
  if env.debug then env._paths = #top end
  return best[1], best[3], margin, best[2]
end

-- ---------------------------------------------------------------- 切块
-- 照 nova_sentences.split_blocks：先试最长（3 音节）的已知词，命中就成块，否则单字
local function split_blocks(env, sy, text, spans)
  local chars = chars_of(text)
  if #chars ~= #sy then return nil end
  local blocks, i = {}, 1
  local function emit(from, to)
    blocks[#blocks + 1] = {
      first = from, last = to, text = table.concat(chars, "", from, to),
    }
  end
  -- 先按解码器自己选出的词切（nova_sentences.build_blocks 的 decoder_spans），
  -- 太长的块再在内部按「最长已知词」拆到 MAX_BLOCK_SYLLABLES。
  local spans = spans or {}
  local si = 1
  while i <= #sy do
    local span = spans[si]
    if span and span.first == i then
      si = si + 1
      local from = i
      while from <= span.last do
        local len = 1
        for try = math.min(MAX_BLOCK_SYLLABLES, span.last - from + 1), 2, -1 do
          local piece = table.concat(chars, "", from, from + try - 1)
          for _, w in ipairs(words_from(env, sy, from)[try] or {}) do
            if w.text == piece then len = try; break end
          end
          if len > 1 then break end
        end
        emit(from, from + len - 1)
        from = from + len
      end
      i = span.last + 1
    else
      emit(i, i)
      i = i + 1
    end
  end
  return blocks
end

-- 每块备选：同长度先来 4 个，别的长度各来 1 个（改得了切分错误），比例=该词在本段的质量占比
local function alternatives(env, sy, block, by_len)
  local out, seen = {}, { [block.text] = true }
  local len = block.last - block.first + 1
  local function add(try, limit)
    local last = block.first + try - 1
    if last > #sy then return end
    local sum = 0
    for _, w in ipairs(by_len[try] or {}) do sum = sum + w.q end
    local added = 0
    for _, w in ipairs(by_len[try] or {}) do
      if added >= limit or #out >= MAX_ALTS then return end
      if not seen[w.text] then
        seen[w.text] = true
        out[#out + 1] = { text = w.text, share = sum > 0 and math.floor(w.q / sum * 100) or 0, to = nil }
        added = added + 1
      end
    end
  end
  add(len, MAX_SAME_LENGTH_ALTS)
  for other = len - 1, 1, -1 do add(other, 1) end
  for other = len + 1, MAX_BLOCK_SYLLABLES do add(other, 1) end
  add(len, MAX_ALTS)
  return out
end

-- ---------------------------------------------------------------- 建树
-- 1) 纯全拼能精确切分时，用我们自己的解码器（Nova 同构）；
-- 2) 简拼 / 半音节 / 近似音 / 解码失败时，改用「引擎已经给出的第一候选」反查音节建树
--    （引擎处理简拼比自己猜声母准得多，Nova 在双拼层也是把简拼交给它自己的编码层）。
local C2C = T.char
local REV
local SINGLE_COST = -6.0

local function rev_code()
  if REV then return REV end
  REV = {}
  for syl, c in pairs(CODE) do
    local cur = REV[c]
    if not cur or (FREQ[syl] or 0) > (FREQ[cur] or 0) then REV[c] = syl end
  end
  return REV
end

local function sy_of_text(text)
  local rev = rev_code()
  local chars = chars_of(text)
  local sy, at = {}, 0
  for i, ch in ipairs(chars) do
    local c = C2C and C2C[ch]
    if not c then return nil end
    local syl = rev[c]
    if not syl then return nil end
    -- s/e 是 raw 里的字节位置（1 基、含尾），跟 segment() 出来的音节保持一致
    sy[i] = { syl = syl, code = c, s = at + 1, e = at + #syl }
    at = at + #syl
  end
  return sy
end

-- 引擎句子 -> 词块：按「候选质量」做位置 DP，单字块给固定罚分（= 早期版本的词块划分）
local function blocks_by_word(env, sy, text)
  local chars = chars_of(text)
  if #chars ~= #sy then return nil end
  local n = #sy
  local best = { [0] = { score = 0, prev = nil, len = 0 } }
  for pos = 0, n - 1 do
    local cur = best[pos]
    if cur then
      for len = 1, math.min(MAX_BLOCK_SYLLABLES, n - pos) do
        local piece = table.concat(chars, "", pos + 1, pos + len)
        local q = 0
        local by_len = (len > 1) and words_from(env, sy, pos + 1)[len] or nil
        for _, w in ipairs(by_len or {}) do
          if w.text == piece then q = w.lq; break end
        end
        local sc = cur.score + ((len == 1) and SINGLE_COST or q)
        local nx = best[pos + len]
        if not nx or sc > nx.score then
          best[pos + len] = { score = sc, prev = pos, len = len }
        end
      end
    end
  end
  if not best[n] then return nil end
  local blocks, pos = {}, n
  while pos > 0 do
    local st = best[pos]
    table.insert(blocks, 1, {
      first = pos - st.len + 1, last = pos,
      text = table.concat(chars, "", pos - st.len + 1, pos),
    })
    pos = st.prev
  end
  return blocks
end

-- ---------------------------------------------------------------- 上一次的树 / 稳定度
-- 照 nova_sentences.previous_blocks：读 C++ 写回来的 nova_tree（里面已有 'a<年龄>'、's'、'o'、'u'）。
local function previous_blocks(prev)
  local out = {}
  for line in (prev or ""):gmatch("[^\n]+") do
    local f = {}
    for v in line:gmatch("[^\t]+") do f[#f + 1] = v end
    if #f >= 5 then
      local flags = f[1]
      local at = flags:find("a")
      out[#out + 1] = {
        from = tonumber(f[2]) or 0, to = tonumber(f[3]) or 0, key = f[4],
        text = f[5]:match("^([^\31]*)") or "",
        age = tonumber(flags:match("a(%d+)")) or 0,
        frozen = at ~= nil and flags:sub(1, at - 1):find("s") ~= nil,
        -- 'u' = GPT-2 上一键就没把握（橙色）：这种块不能钉住，否则错字会被永久锁死
        unsure = at ~= nil and flags:sub(1, at - 1):find("u") ~= nil,
      }
    end
  end
  return out
end

-- 新树里每块稳定了几个音节（nova_sentences.block_ages：同 from:to:text 就接着数）。
local function block_ages(prev, step)
  local ages = {}
  for _, b in ipairs(prev) do
    ages[b.from .. ":" .. b.to .. ":" .. b.text] = b.age + (step or 0)
  end
  return ages
end

-- 上一次树里能当「固定段」用的前缀块：字节区间和编码都对得上当前音节，才认。
-- Nova 的 frozen_lines 是 same_input / 学到的边界 / 用户选过的块；这里多认一条
-- age>=2 且两字以上的非末块——它已经稳定两个音节了，再让 GPT-2 翻它没有意义。
local function frozen_prefix(prev, sy, raw)
  local fix, end_byte = {}, 0
  for i, b in ipairs(prev) do
    if b.from ~= end_byte or b.to > #raw then break end
    local lo, hi
    for k = 1, #sy do
      if sy[k].s - 1 == b.from then lo = k end
      if sy[k].e == b.to then hi = k end
    end
    if not (lo and hi) or hi < lo then break end
    local code = {}
    for k = lo, hi do code[#code + 1] = sy[k].code end
    if table.concat(code) ~= b.key then break end
    if #chars_of(b.text) ~= hi - lo + 1 then break end
    -- 末块（还没稳定）不钉住
    local last = (i == #prev) or (b.to == #raw)
    if last and b.age < 2 then break end
    local stable = (b.frozen or b.age >= 2) and not b.unsure
    if not stable then break end
    fix[#fix + 1] = { first = lo, last = hi, text = b.text, from = b.from, to = b.to, key = b.key }
    end_byte = b.to
  end
  return fix
end

-- ---------------------------------------------------------------- 用户定的段（pins）
-- 格式沿用 nova_tree_keys 的 `from:to:kind:text`（每行一个，from/to 是 raw 的字节偏移）：
--   h = 用户在块里选定的写法，s = 前面冻结的。和 Nova 一样，pin 只覆盖它那几个音节，
-- 其余音节照常由解码器给字；字数和音节数对不上的（选了更长的词）这条 pin 不认。
local function parse_pins(str)
  local out = {}
  for from, to, kind, text in (str or ""):gmatch("(%d+):(%d+):([hs]):([^\n]*)\n") do
    out[#out + 1] = { from = tonumber(from), to = tonumber(to), kind = kind, text = text }
  end
  return out
end

local function pins_text(list)
  local out = {}
  for _, p in ipairs(list or {}) do
    out[#out + 1] = string.format("%d:%d:%s:%s\n", p.from, p.to, p.kind, p.text)
  end
  return table.concat(out)
end

local function char_slice(text, a, b)
  if b < a then return nil end
  local s = utf8.offset(text, a)
  local e = utf8.offset(text, b + 1)
  if not s or not e then return nil end
  return text:sub(s, e - 1)
end

-- 输入变长（往后接着打）时 pin 的字节偏移不用动；变短时落在输入之外的作废；
-- 中间改了字母就全丢掉 —— 和 shift_properties 的取舍一致，只是不做平移。
local function pins_after(old, new, pins)
  if #pins == 0 or old == new then return pins end
  if new:sub(1, #old) == old then return pins end
  if old:sub(1, #new) == new then
    local out = {}
    for _, p in ipairs(pins) do if p.to <= #new then out[#out + 1] = p end end
    return out
  end
  return {}
end

-- 把 pins 盖到解码出来的块上：pin 的音节范围整体换成 pin 的文字；
-- 和它部分重叠的块（一个词里只选了其中一个字）按剩下的字切开，其余块原样。
local function apply_pins(sy, blocks, pins)
  if #pins == 0 then return blocks end
  local spans = {}
  for _, p in ipairs(pins) do
    local lo, hi
    for k = 1, #sy do
      if sy[k].s - 1 == p.from then lo = k end
      if sy[k].e == p.to then hi = k end
    end
    if lo and hi and hi >= lo and char_count(p.text) == hi - lo + 1 then
      spans[#spans + 1] = { lo = lo, hi = hi, text = p.text, kind = p.kind }
    end
  end
  if #spans == 0 then return blocks end
  table.sort(spans, function(a, b) return a.lo < b.lo end)
  local cover = {}
  for _, sp in ipairs(spans) do
    for k = sp.lo, sp.hi do cover[k] = sp end
  end
  local owner, at = {}, {}
  for _, b in ipairs(blocks) do
    for k = b.first, b.last do owner[k] = b; at[k] = k - b.first + 1 end
  end
  local out, i = {}, 1
  while i <= #sy do
    local sp = cover[i]
    if sp then
      out[#out + 1] = { first = sp.lo, last = sp.hi, text = sp.text, chosen = sp.kind == "h" }
      i = sp.hi + 1
    else
      local b = owner[i]
      if not b then return nil end
      local stop = b.last
      for k = i + 1, b.last do
        if cover[k] then stop = k - 1 break end
      end
      local t = char_slice(b.text, at[i], at[i] + (stop - i))
      if not t or t == "" then return nil end
      out[#out + 1] = { first = i, last = stop, text = t, chosen = b.chosen }
      i = stop + 1
    end
  end
  return out
end

local function serialize(env, sy, blocks, ages, frozen, sel)
  local lines, dbg = {}, {}
  for index, block in ipairs(blocks) do
    local by_len = words_from(env, sy, block.first)
    local lo, hi = block.first, block.last
    local code = {}
    for q = lo, hi do code[#code + 1] = sy[q].code end
    local key = table.concat(code)
    local from, to = sy[lo].s - 1, sy[hi].e
    local age = (ages and ages[from .. ":" .. to .. ":" .. block.text]) or block.age or 0
    local head = block.chosen and "1" or "0"
    if sel == index then head = head .. "f" end  -- 焦点块：面板高亮它，nova_lm 也不 repick 它
    local flags = head .. (((frozen and frozen[from .. ":" .. to .. ":" .. key]) and "s") or "") .. "a" .. age
    local fields = {
      flags, from, to, key,
      block.text .. "\x1f0",
    }
    for _, alt in ipairs(alternatives(env, sy, block, by_len)) do
      fields[#fields + 1] = string.format("%s\x1f%d", alt.text, alt.share)
    end
    lines[#lines + 1] = table.concat(fields, "\t")
    dbg[#dbg + 1] = string.format("%s[%d]%s", block.text, hi - lo + 1, flags)
  end
  local last = blocks[#blocks]
  return table.concat(lines, "\n"),
         (sy[last.first].s - 1) .. ":" .. sy[last.last].e,
         table.concat(dbg, " ")
end

local function log_line(env, fmt, ...)
  if not env.debug then return end
  local f = io.open((os.getenv("APPDATA") or ".") .. "/Wenshu/nova_lm/bridge.log", "a")
  if f then f:write(string.format(fmt, ...)) f:close() end
end

local function best_pos(env, sy, chars, first, maxl)
  -- 最长已知词优先（nova_sentences.split_blocks 同策略）
  for len = math.min(maxl, #sy - first + 1), 1, -1 do
    local piece = table.concat(chars, "", first, first + len - 1)
    for _, w in ipairs(words_from(env, sy, first)[len] or {}) do
      if w.text == piece then return len end
    end
  end
  return nil
end

local function engine_blocks(env, sy, text)
  local chars = chars_of(text)
  if #chars ~= #sy then return nil end
  local blocks, i = {}, 1
  while i <= #sy do
    local len = best_pos(env, sy, chars, i, MAX_BLOCK_SYLLABLES)
    if not len then
      -- 当前位置不是一个 3 音节以内的词：先独占一个字，
      -- 但如果它是更长词的前缀（如 3 音节块里的首音节），尽量把词块凑够。
      len = 1
      for l = MAX_BLOCK_SYLLABLES, 2, -1 do
        if i + l - 1 <= #sy then
          local piece = table.concat(chars, "", i, i + l - 1)
          local q = 0
          for _, w in ipairs(words_from(env, sy, i)[l] or {}) do
            if w.text == piece then q = w.lq; break end
          end
          if q < 0 then len = l end
        end
      end
    end
    blocks[#blocks + 1] = {
      first = i, last = i + len - 1, text = table.concat(chars, "", i, i + len - 1),
    }
    i = i + len
  end
  return blocks
end

local function frozen_blocks(env, sy, raw, prev)
  local fix = frozen_prefix(prev, sy, raw)
  if #fix == 0 then return nil end
  local k = fix[#fix].last
  local sub = {}
  for i = k + 1, #sy do sub[#sub + 1] = sy[i] end
  local nb, frozen, okfix = {}, {}, true
  for _, b in ipairs(fix) do
    nb[#nb + 1] = { first = b.first, last = b.last, text = b.text }
    frozen[b.from .. ":" .. b.to .. ":" .. b.key] = true
  end
  local margin = 0
  if #sub > 0 then
    local t2, sp2, m2 = decode(env, sub)
    local tail = t2 and (blocks_by_word(env, sub, t2) or split_blocks(env, sub, t2, nil))
    if tail and #chars_of(t2) == #sub then
      for _, b in ipairs(tail) do
        nb[#nb + 1] = { first = b.first + k, last = b.last + k, text = b.text }
      end
      margin = m2 or 0
    else
      okfix = false
    end
  end
  local covered = 0
  for _, b in ipairs(nb) do covered = covered + (b.last - b.first + 1) end
  if not okfix or covered ~= #sy then return nil end
  local out = {}
  for _, b in ipairs(nb) do out[#out + 1] = b.text end
  return nb, table.concat(out, ""), frozen, margin, #fix
end

local function build_tree(env, raw, first_text, prev_tree, pins, sel)
  if #raw == 0 or #raw > MAX_INPUT then return nil end
  if not raw:match("^[a-z]+$") then return nil end
  local prev = previous_blocks(prev_tree)
  local segs = segment(raw, env and env.fuzzy)
  local min_n = math.huge
  for _, cand_seg in ipairs(segs or {}) do
    if #cand_seg < min_n then min_n = #cand_seg end
  end
  local cands = {}
  for _, cand_seg in ipairs(segs or {}) do
    if #cand_seg == min_n then cands[#cands + 1] = cand_seg end
  end

  -- 多条切分假设时，先按音节数取最少，再在同音节数的切分之间用「音节分 + 词层解码分」比较。
  -- 不能跨音节数直接相加：词层 decode 每个词都加一份 log q（约 +10~15），
  -- 多切一个音节（如 chan|ju|an 相对 chan|juan）多拿一份词分，会压过 segment 的
  -- SYL_PEN=20 设计意图，导致「产居安」这类错误切分顶掉正确整词「婵娟」。
  local sy, text, spans, margin, best = nil, nil, nil, 0, -math.huge
  local blocks, frozen, nfix = nil, nil, 0
  if #cands == 1 then
    local fb, ft, ff, fm, fn = frozen_blocks(env, cands[1], raw, prev)
    if fb then
      sy, blocks, text, frozen, margin, nfix = cands[1], fb, ft, ff, fm, fn
    end
  end
  if not sy then
    local function choose(list)
      for _, cand_seg in ipairs(list) do
        local t, sp, m, dscore = decode(env, cand_seg)
        if t then
          local total = cand_seg.score + (dscore or 0)
          if total > best then
            best, sy, text, spans, margin = total, cand_seg, t, sp, m or 0
          end
        end
      end
    end
    choose(cands)
    if not sy then
      local rest = {}
      for _, cand_seg in ipairs(segs or {}) do
        if #cand_seg ~= min_n then rest[#rest + 1] = cand_seg end
      end
      choose(rest)
    end
  end
  local fuzzy = false
  if sy then fuzzy = (sy.pen or 0) > 0 end

  -- 简拼 / 半音节 / 解码失败：改用引擎已经定好的第一候选反查音节建树。
  if (not text) or fuzzy then
    local et = first_text
    if et and et ~= "" and all_cjk(et) then
      local esy = sy_of_text(et)
      -- 块划分交给「候选质量 DP」：单字块固定罚分，所以 我们|一起 会赢过 我们一|起。
      local eblocks = esy and (blocks_by_word(env, esy, et) or engine_blocks(env, esy, et))
      if eblocks then
        eblocks = apply_pins(esy, eblocks, pins) or eblocks
        local etext = {}
        for _, b in ipairs(eblocks) do etext[#etext + 1] = b.text end
        et = table.concat(etext, "")
        local t2, g2, d2 = serialize(env, esy, eblocks, nil, nil, sel)
        log_line(env, "%s  ENGINE raw=%s syl=%d text=%s blocks=%s\n",
          os.date("%H:%M:%S"), raw, #esy, et, d2)
        return t2, g2, et, d2, 0, #eblocks, true, #esy
      end
    end
  end

  if not text then return nil end
  -- 块划分统一走「候选质量 DP」（单字块有固定罚分），比按解码 span 硬切更稳：
  -- 解码 span 会把 我们一起去 切成 我们一|起，DP 会给 我们|一起|去。
  if not blocks then
    blocks = blocks_by_word(env, sy, text) or split_blocks(env, sy, text, spans)
    if not blocks then return nil end
  end

  -- 稳定段：上一次的树里已经稳了两个音节的块（且字节/编码都对得上）钉住，
  -- 只重解它后面的音节（nova_sentences 的 frozen_lines + parse_pins 的等价物）。
  -- 好处是「已定的词不会被后面的字重新拼走」，长串还能少查几次。
  local ages = block_ages(prev, 1)
  if not frozen then
    local fb, ft, ff, fm, fn = frozen_blocks(env, sy, raw, prev)
    if fb then
      blocks, text, frozen, margin, nfix = fb, ft, ff, fm, fn
      log_line(env, "%s  FROZEN raw=%s frozen=%d syl=%d text=%s\n",
        os.date("%H:%M:%S"), raw, nfix, #sy, tostring(text))
    end
  end

  -- 用户定过的段盖上去（块级选词 / 上下键换词），它盖住的块整体换成用户要的字。
  local pinned = apply_pins(sy, blocks, pins)
  if pinned then
    blocks = pinned
    local pt = {}
    for _, b in ipairs(blocks) do pt[#pt + 1] = b.text end
    text = table.concat(pt, "")
  end

  log_line(env, "%s  DECODE raw=%s syl=%d text=%s blocks=%d%s\n",
    os.date("%H:%M:%S"), raw, #sy, tostring(text), blocks and #blocks or -1,
    (#pins > 0) and (" pins=" .. #pins) or "")
  local t, g, d = serialize(env, sy, blocks, ages, frozen, sel)
  return t, g, text, d, margin or 0, #blocks, fuzzy, #sy
end

-- ---------------------------------------------------------------- filter
local function clear_pins(ctx)
  ctx:set_property("nova_pins", "")
  ctx:set_property("nova_sel", "")
end

function M.init(env)
  local cfg = env.engine.schema.config
  env.enabled = cfg:get_bool("nova_bridge/enabled")
  if env.enabled == nil then env.enabled = true end
  env.debug = cfg:get_bool("nova_bridge/debug") or false
  env.hold = cfg:get_bool("nova_bridge/hold_raw")
  if env.hold == nil then env.hold = true end
  local p = cfg:get_double("nova_bridge/word_penalty")
  env.penalty = (p and p > 0) and p or DEFAULT_PENALTY
  -- 把解码结果提到首位（=用户要的「GPT-2 那套词以最高权重排上去」），
  -- 只是不额外造 Nova 的多条整句候选：首位一条，其余仍是引擎原候选（去重）。
  env.fuzzy = cfg:get_bool("nova_bridge/fuzzy") or false
  -- 新链把 menu_filter 后置；翻页时本滤镜仍看到全量候选。
  -- global_pool=true 时取消“非首页不放行”的旧闸门，让 1/2/3 页共用同一棵全局树。
  -- 默认 false，旧链（menu_filter 在 Nova 前）行为不变。
  local gp = cfg:get_bool("nova_bridge/global_pool")
  env.global_pool = (gp == true)
  -- 默认不自己插候选：C++ 的 repick 已经会把 GPT-2 选中的词写进第一条候选文本，
  -- 再插一条会出重复项（面板出现两条几乎一样的候选）。需要时 nova_bridge/promote: true 打开。
  env.promote = cfg:get_bool("nova_bridge/promote") or false
  local pm = cfg:get_double("nova_bridge/promote_margin")
  env.promote_margin = pm or 0.0   -- 0 = 解码器出来就抢首位（保留可调阈值）
  local ps = cfg:get_int("nova_bridge/promote_min_syllables")
  env.promote_min = (ps and ps > 0) and ps or 2
  local pb = cfg:get_int("nova_bridge/promote_min_blocks")
  env.promote_min_blocks = (pb and pb > 0) and pb or 2
  local ctx = env.engine.context
  -- 上屏 / 取消后，块级选词留下的 pin 和焦点都作废（nova_tree_keys.clear 的等价物）
  ctx.commit_notifier:connect(function(c)
    cache, cache_n = {}, 0
    clear_pins(c)
    -- 落笔日志：测「打出来的是什么」时不用去读宿主窗口的文字。
    if env.debug then
      local text = c:get_commit_text()
      if text and text ~= "" then
        local f = io.open((os.getenv("APPDATA") or ".") .. "/Wenshu/nova_lm/bridge.log", "a")
        if f then
          f:write(string.format("%s  COMMIT %s\n", os.date("%H:%M:%S"), text))
          f:close()
        end
      end
    end
  end)
  ctx.update_notifier:connect(function(c)
    if not c:is_composing() then clear_pins(c) end
  end)
end

-- 候选首页判定：menu_filter 按页切片后，第 2 页起的首候选不是引擎首候选。
-- 非首页只做原样放行，既不重建树，也不改写 nova_bridge/top，避免污染首屏缓存。
local PROP_FIRST_PAGE = "nova_bridge/first_page"
local function on_first_page(ctx, env)
  if env and env.global_pool then return true end
  for i = 1, 15 do
    local ok, on = pcall(function() return ctx:get_option("vmenu_page_" .. i) end)
    if ok and on then return false end
  end
  return true
end

local function shift_tree(tree, offset)
  if offset == 0 then return tree end
  return (tree:gsub("[^\n]+", function(line)
    return (line:gsub("^([^\t]+\t)(%d+)\t(%d+)\t", function(flags, start, finish)
      return flags .. (tonumber(start) + offset) .. "\t" .. (tonumber(finish) + offset) .. "\t"
    end))
  end))
end

local function shift_groups(groups, offset)
  if offset == 0 then return groups end
  return (groups:gsub("(%d+):(%d+)", function(start, finish)
    return (tonumber(start) + offset) .. ":" .. (tonumber(finish) + offset)
  end))
end

local function input_signature(raw, pins, sel, start, finish)
  local sig = raw .. "|" .. pins .. "|" .. tostring(sel)
  if start ~= 0 or finish ~= #raw then sig = sig .. "|" .. start .. ":" .. finish end
  return sig
end

function M.func(input, env)
  local ctx = env.engine.context
  local raw = ctx.input or ""
  local range_start, range_end = composition_context.range(ctx, raw)
  local active_raw = raw:sub(range_start + 1, range_end)
  -- 数字处理器只把真实收藏词放进零宽 composition；数字自身已逐键直接上屏。
  -- 直通候选，避免 GPT-2 改序或 nova_hold「原始输入」占位候选挤掉收藏词。
  if is_num_live_ghost(raw, ctx) then
    pass_through(input, env, raw)
    return
  end
  -- 特殊功能（含纯数字）不调用 GPT-2：清空树并原样放过上游候选。
  if is_special_input(active_raw) then
    pass_through(input, env, raw)
    return
  end
  local first_page = on_first_page(ctx, env)
  ctx:set_property(PROP_FIRST_PAGE, first_page and "1" or "0")
  if not first_page then
    -- 非首页不能把首屏树留给下游 C++：nova_lm_filter 无条件读 nova_tree/
    -- nova_redecode 并据此改本页首候选。清掉这三个只对首屏有效的输入，
    -- 但保留 nova_bridge/top、nova_pins/nova_sel 和 bridge 自身缓存。
    -- 回到首页时 nova_tree 为空，下面 same_input 的 tree ~= "" 短路失效，
    -- 必然走 build_tree 重建，不会拿旧缓存冒充本页。
    ctx:set_property("nova_tree", "")
    ctx:set_property("nova_tree_groups", "")
    ctx:set_property("nova_redecode", "")
    for c in input:iter() do yield(c) end
    return
  end
  local it, state, ctrl = input:iter()
  local function next_cand()
    local c = it(state, ctrl)
    ctrl = c
    return c
  end

  -- 块级选词：nova_bridge_keys 写的 nova_pins（用户定过的段）和 nova_sel（焦点块）。
  -- pin 的字节偏移在输入变长时不用挪，变短/改中间就作废，见 pins_after。
  local pins = parse_pins(ctx:get_property("nova_pins") or "")
  if raw ~= (env._last_input or raw) then
    local kept = pins_after(env._last_input or "", raw, pins)
    if #kept ~= #pins then
      pins = kept
      ctx:set_property("nova_pins", pins_text(pins))
    end
  end
  local pins_str = pins_text(pins)
  local sel = tonumber(ctx:get_property("nova_sel") or "") or 0
  -- same_input 的签名带上 pin 和焦点：只有它们都没变，才真的原样放过候选。
  local sig = input_signature(raw, pins_str, sel, range_start, range_end)

  -- 输入没变（翻页、移动高亮、选词后刷新）：整棵树原样保留，候选也原样放过。
  -- 这就是 nova_sentences 的 same_input 分支——同一个输入不能来回跳。
  if raw ~= "" and sig == (env._last_sig or "") and (ctx:get_property("nova_tree") or "") ~= "" then
    local any = false
    while true do
      local c = next_cand()
      if not c then break end
      any = true
      yield(c)
    end
    if any then return end
  end

  local first = next_cand()
  if not first then
    -- nova_badge 靠这个 property 判断「首候选是不是被 GPT-2 改写过」，无候选时清空
    ctx:set_property("nova_bridge/top", "")
    ctx:set_property("nova_tree", "")
    ctx:set_property("nova_tree_groups", "")
    ctx:set_property("nova_tree_input", raw)
    -- 空 translation 是安全的；数字零宽 composition 已在入口直通，
    -- 没有匹配收藏词时保持无候选，不伪造“原始输入”候选。
    return
  end

  -- 交给引擎之前的首候选文本：C++ 的 nova_lm_filter 只在 retexted_ 时替换它，
  -- 所以 nova_badge（排在 nova_lm_filter 之后）拿它和现在的首候选比就知道有没有改写。
  ctx:set_property("nova_bridge/top", first.text)
  ctx:set_property("nova_bridge/input", raw)

  local tree, groups, top, dbg, margin, nblocks, fuzzy, nsy = nil, nil, nil, nil, 0, 0, false, 0
  local t0 = os.clock()
  -- 上一次的树（C++ 写回来的版本，带 a 年龄 / s / o / u）是稳定段的依据
  local prev_tree = ctx:get_property("nova_tree") or ""
  if range_start ~= (env._last_start or 0)
      or (raw == env._last_input and range_end ~= (env._last_end or #raw)) then
    prev_tree = ""
    ctx:set_property("nova_redecode", range_start .. ":" .. range_end .. ":" .. raw)
  else
    prev_tree = shift_tree(prev_tree, -range_start)
  end
  local active_pins = {}
  for _, pin in ipairs(pins) do
    if pin.from >= range_start and pin.to <= range_end then
      active_pins[#active_pins + 1] = {
        from = pin.from - range_start, to = pin.to - range_start, kind = pin.kind, text = pin.text,
      }
    end
  end
  if env.enabled then
    local ok, t, g, s, d, m, nb, fz, ns = pcall(build_tree, env, active_raw, first.text, prev_tree, active_pins, sel)
    if ok then
      tree, groups, top, dbg, margin, nblocks, fuzzy, nsy =
        t, g, s, d, m or 0, nb or 0, fz or false, ns or 0
    end
  end
  tree = tree and shift_tree(tree, range_start)
  groups = groups and shift_groups(groups, range_start)
  local ms = (os.clock() - t0) * 1000
  -- 焦点指到不存在的块（块数变少）就取消焦点
  if sel > (nblocks or 0) then ctx:set_property("nova_sel", "") sel = 0 end
  ctx:set_property("nova_tree", tree or "")
  ctx:set_property("nova_tree_groups", groups or "")
  ctx:set_property("nova_tree_input", raw)
  env._last_input = raw
  env._last_sig = input_signature(raw, pins_str, sel, range_start, range_end)
  env._last_start, env._last_end = range_start, range_end
  if env.debug then
    local f = io.open((os.getenv("APPDATA") or ".") .. "/Wenshu/nova_lm/bridge.log", "a")
    if f then
      f:write(string.format("%s  input=%s engine=%s nova=%s paths=%d margin=%.2f ms=%.1f blocks=%s\n",
        os.date("%H:%M:%S"), raw, tostring(first.text), tostring(top), env._paths or 0, margin or 0, ms, dbg or "-"))
      f:close()
    end
  end

  -- 竞位：只有解码器足够自信（差距 ≥ promote_margin 且音节数够）才抢首位，
  -- 抢的时候把引擎原本的首候选挪到第二位，不丢任何候选。
  -- 只在「切分没用近似音/半音节猜」时抢位：模糊音猜出来的句子（如 nih -> 你会）
  -- 不可靠，宁可让引擎候选在前，也只把树交给 GPT-2 打分。
  -- 有焦点块时面板换成这一块的候选：1 = 当前的字，2.. = 同字数的备选。
  -- 按数字就换词（nova_bridge_keys 接键并写 nova_pins），句子的其余部分不动。
  if sel > 0 then
    local rows = {}
    for line in (tree or ""):gmatch("[^\n]+") do
      local f = {}
      for v in line:gmatch("[^\t]+") do f[#f + 1] = v end
      if #f >= 5 then rows[#rows + 1] = f end
    end
    local f = rows[sel]
    if f then
      local from, to = tonumber(f[2]), tonumber(f[3])
      local cur = (f[5]:gsub("\31.*", ""))
      local want = char_count(cur)
      local c0 = Candidate("nova_block", from, to, cur, "块" .. sel)
      c0.quality = 300
      yield(c0)
      local seen = { [cur] = true }
      for i = 6, #f do
        local t = f[i]:gsub("\31.*", "")
        if t ~= "" and not seen[t] and char_count(t) == want then
          seen[t] = true
          yield(Candidate("nova_block", from, to, t, "块" .. sel))
        end
      end
      if env.debug then
        local fh = io.open((os.getenv("APPDATA") or ".") .. "/Wenshu/nova_lm/bridge.log", "a")
        if fh then
          fh:write(string.format("%s  FOCUS sel=%d range=%d:%d cur=%s alts=%d\n",
            os.date("%H:%M:%S"), sel, from, to, cur, (function() local n = 0 for k in pairs(seen) do n = n + 1 end return n - 1 end)()))
          fh:close()
        end
      end
      return
    end
  end

  local promoted = nil
  if env.promote and top and nsy >= env.promote_min and not fuzzy
     and nblocks >= env.promote_min_blocks and margin >= env.promote_margin
     and top ~= first.text then
    promoted = top
    local c = Candidate("nova_bridge", range_start, range_end, top, "Nova")
    c.quality = 100
    yield(c)
  end
  -- 引擎偶尔把整串拼音读成「一个字的词 + 缩写尾巴」，例如 renghe -> 人（he 成了尾巴）。
  -- 这时解码器覆盖了全部音节、引擎首候选却只占一个音节：整词更可信，直接抢首位。
  local first_end = tonumber(first._end or #raw) or #raw
  local first_start = tonumber(first.start or 0) or 0
  local first_partial = (first_start > range_start) or (first_end < range_end)
  if not promoted and top and nsy >= 2 and not fuzzy and top ~= first.text
     and first_partial
     and char_count(first.text) < nsy and char_count(top) >= nsy then
    promoted = top
    local c = Candidate("nova_bridge", range_start, range_end, top, "Nova")
    c.quality = 100
    yield(c)
  end
  if not (promoted and first.text == promoted) then yield(first) end
  while true do
    local cand = next_cand()
    if not cand then break end
    if not (promoted and cand.text == promoted) then yield(cand) end
  end
end

return M

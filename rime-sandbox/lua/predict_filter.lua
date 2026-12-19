-- predict_filter —— 下一个候选词预测（最近词块 + 字级 bigram）
--
-- 场景（用户原话）：上屏「太」后输入 yang，把「阳」提到候选第 1 位；
--   输入长段文字时同样有效：上屏「眼睛」后输入 jing，把第 6 位的「睛」提到第 1 位。
--   语料实测：P(阳|太)=0.132、P(睛|眼)=0.110、P(京|北)=0.099。
--
-- 机制（全部在内存里完成：不碰磁盘、不 set_option、不起子进程、pcall 兜底）：
--   1) 上下文优先取「当前组合里已锁定的词块」（长句逐段选词时也能跟上），
--      再从 commit_history 的最近几个上屏词块（thru / raw 除外）取完整文本和末字。
--   2) 合并最近 4 个词块末字的条件概率，越近权重越高；
--      再按词内字符 bigram 连贯度提升多字候选；显式词块关联由 predict-phrases.txt 补足。

--      达到 STRONG_P 的候选按分数降序提到最前（最多 MAX_PROMOTE 个），
--      其余候选保持原相对顺序；没有候选过线则整个原样放行（不改 quality）。
--   3) 只按新顺序 yield 候选，不修改 quality，避免单字权重被抬高。
--
-- 数据文件：UTF-8 无 BOM、**LF 换行**的按行文本（用 rb 读，字节偏移才对得上）：
--     RIMEBI1 <n>
--     <字>\t<bucket 偏移 010 位>\t<bucket 长度 06 位>     （n 行索引）
--     ... bucket 区：<总次数>\t<字>=<次数> <字>=<次数> ...
--   可选 predict-phrases.txt 每行：完整上屏词块<TAB>候选词<TAB>权重 0..1；随 init 一次读入。

--   词内续字概率来自同一 bigram 表；仓库只含预构建模型，不含源语料或生成脚本。

--
-- 挂载位置：engine/filters 里 v_filter 之后、pin_cand_filter 之前
--   （pin 置顶、长词提升、收藏固定第 2 位都在它后面，行为不受影响）。
--
-- 约束对照（AGENT-HANDOFF §2）：1 不起子进程；2 全链 pcall 兜底、出错原样放行；
--   3 打字路径零磁盘 IO（init 一次性读入）；4 yield 顺序、不修改候选 quality；
--   33 不调 set_option。
local M = {}

local STRONG_P = 0.001  -- 衰减合成 P(首字|最近词块) 达到此概率才提到前面；20 个留出种子 top1 72.79%→72.40%（0.0→0.001），降级 44→31；相对 0.003 的 70.24% 高约 2.2 点
local MAX_PROMOTE = 3   -- 最多往前提几个
local CONTEXT_CAP = 4   -- 当前锁定字 + 最近词块，最多取几个上下文
local RECENCY_DECAY = 0.1 -- 小型留出集调参后采用保守衰减，避免旧上下文压过当前词块
local BUFFER_CAP = 32   -- 重排时最多缓冲多少条候选（原 100，卡顿优化下调）
local CACHE_CAP = 256   -- bucket 解析缓存上限（原 48；调大避免反复解析同一首字）
-- 【卡顿优化】每次调用 t:match("^"..utf8.charpattern) 都会重新编译一次 Lua 模式，
-- 每个候选一次、每键上百次，是 predict_filter 的主要开销。这里预先编译成常量。
local FIRST_PAT = "^" .. utf8.charpattern

local PHRASE_BOOST = 0.95 -- 按词内字符 bigram 连贯度提升完整词，最高约 1.95 倍

-- 上文胜出候选的落点：链尾 nova_weight 会读它，避免单音节时被常规高频候选推翻。
local PROP_WINNER = "predict_context/winner"
local PROP_SCORE = "predict_context/score"

local data = nil        -- 文件全文（init 读一次）
local boff, blen = {}, {} -- 字 -> bucket 字节偏移 / 长度
local buckets = {}      -- 字 -> { total=, map= } 解析缓存
local bucket_n = 0
local phrase_data = {}
local initialized = false


local function user_dir()
  local ok, d = pcall(rime_api.get_user_data_dir)
  if ok and type(d) == "string" and d ~= "" then return d end
  return "."
end

-- 一次性读入 + 建行索引（init 阶段执行，不在打字路径上）
local function load_data()
  local f = io.open(user_dir() .. "/predict-bigram.txt", "rb")
  if not f then return false end
  local all = f:read("*a")
  f:close()
  if type(all) ~= "string" or #all < 16 then return false end
  local nl1 = all:find("\n", 1, true)
  if not nl1 then return false end
  local magic, n = all:sub(1, nl1 - 1):match("^(%S+)%s+(%d+)$")
  if magic ~= "RIMEBI1" or not n then return false end
  n = tonumber(n) or 0
  local o, l = {}, {}
  local pos = nl1 + 1
  for _ = 1, n do
    local nl = all:find("\n", pos, true)
    if not nl then break end
    local ch, off, len = all:sub(pos, nl - 1):match("^(.-)\t(%d+)\t(%d+)$")
    if ch then
      o[ch] = tonumber(off)
      l[ch] = tonumber(len)
    end
    pos = nl + 1
  end
  if next(o) == nil then return false end
  data = all
  boff, blen = o, l
  return true
end

local function load_phrase_data()
  local f = io.open(user_dir() .. "/predict-phrases.txt", "rb")
  if not f then return false end
  local all = f:read("*a")
  f:close()
  if type(all) ~= "string" then return false end
  local loaded = {}
  for line in all:gmatch("[^\r\n]+") do
    local context, candidate, weight = line:match("^([^\t]+)\t([^\t]+)\t([%d%.]+)$")
    local value = tonumber(weight)
    if context and candidate and value and value > 0 and value <= 1 then
      local group = loaded[context] or {}
      group[candidate] = value
      loaded[context] = group
    end
  end
  phrase_data = loaded
  return true
end

function M.init(env)
  if initialized then return end
  initialized = true
  pcall(load_data)
  pcall(load_phrase_data)
end

-- 取某个上文字的二元表（解析一次后进小缓存）
local function bucket_of(ch)
  local b = buckets[ch]
  if b then return b end
  local off = boff[ch]
  if not off or data == nil then return nil end
  -- 文件里是 0 基字节偏移，Lua string.sub 是 1 基 → +1；长度给出边界
  local blob = data:sub(off + 1, off + blen[ch])
  local total_s, rest = blob:match("^(%d+)\t(.*)$")
  if not total_s then return nil end
  local total = tonumber(total_s)
  if not total or total <= 0 then return nil end
  local map = {}
  for s, c in rest:gmatch("([^ =]+)=(%d+)") do
    map[s] = tonumber(c) or 0
  end
  b = { total = total, map = map }
  if bucket_n >= CACHE_CAP then
    buckets = {}
    bucket_n = 0
  end
  buckets[ch] = b
  bucket_n = bucket_n + 1
  return b
end

-- 使用同一个二元表评估候选内部的续字连贯度，让整词可暂时胜过同首字单字。
local function phrase_continuation(chars)
  if #chars < 2 then return 0 end
  local sum = 0
  for i = 2, #chars do
    local b = bucket_of(chars[i - 1])
    local count = b and b.map[chars[i]]
    if count and b.total > 0 then sum = sum + count / b.total end
  end
  return sum / (#chars - 1)
end


-- 句界会截断历史；只取最近标点/空白之后的当前分句。
local BOUNDARIES = {}
for _, cp in utf8.codes("。！？；，、…,.!?;:") do BOUNDARIES[cp] = true end

local function after_last_boundary(s)
  if type(s) ~= "string" or s == "" then return "", false end
  local start = 1
  for i, cp in utf8.codes(s) do
    if cp <= 0x20 or BOUNDARIES[cp] then start = i + #utf8.char(cp) end
  end
  return s:sub(start), start > 1
end

local function is_cjk(cp)
  return (cp >= 0x4E00 and cp <= 0x9FFF) or (cp >= 0x3400 and cp <= 0x4DBF)
end

local function last_cjk(s)
  if type(s) ~= "string" or s == "" then return nil end
  local i = utf8.offset(s, -1)
  if not i then return nil end
  local cp = utf8.codepoint(s, i)
  if is_cjk(cp) then return s:sub(i) end
  return nil
end

local function candidate_chars(s)
  local chars = {}
  for i, cp in utf8.codes(s) do
    if not is_cjk(cp) then return nil end
    local ch = utf8.char(cp)
    chars[#chars + 1] = s:sub(i, i + #ch - 1)
  end
  return chars
end

local function add_context(contexts, seen, text)
  local ch = last_cjk(text)
  if ch and not seen[ch] and #contexts < CONTEXT_CAP then
    contexts[#contexts + 1] = ch
    seen[ch] = true
  end
end

local function get_contexts(ctx)
  local contexts, seen = {}, {}
  local phrase_context, history_blocked = nil, false

  -- 1) 当前组合内锁定的内容优先于历史；标点/空白之后的旧历史不跨句回退。
  local okp, pe = pcall(function() return ctx:get_preedit().text end)
  if okp and type(pe) == "string" and pe ~= "" then
    local stem = pe:gsub("[a-z%s']+$", "")
    if stem ~= "" and not stem:match("^[%a]+$") then
      local segment, boundary = after_last_boundary(stem)
      add_context(contexts, seen, segment)
      if last_cjk(segment) then phrase_context = segment end
      history_blocked = boundary
    end
  end

  -- 2) 最近的已上屏词块提供完整短语上下文和末字 bigram；遇到句界即停止。
  local walked = history_blocked
  if not history_blocked then
    pcall(function()
      if not ctx.commit_history or type(ctx.commit_history.iter) ~= "function" then return end
      for _, rec in ctx.commit_history:iter() do
        walked = true
        if #contexts >= CONTEXT_CAP then break end
        if rec and type(rec.text) == "string" and rec.text ~= "" then
          local segment, boundary = after_last_boundary(rec.text)
          if rec.type ~= "thru" and rec.type ~= "raw" then
            add_context(contexts, seen, segment)
            if not phrase_context and last_cjk(segment) then phrase_context = segment end
          end
          if boundary or not last_cjk(segment) then break end
        end
      end
    end)
  end
  -- 精简测试桩或旧引擎可能只有 back()，保持单条历史兼容。
  if not walked and not history_blocked then
    pcall(function()
      local rec = ctx.commit_history:back()
      if rec and rec.type ~= "thru" and rec.type ~= "raw" then
        local segment = after_last_boundary(rec.text)
        add_context(contexts, seen, segment)
        if last_cjk(segment) then phrase_context = segment end
      end
    end)
  end

  if #contexts == 0 and not phrase_context then return nil end
  return contexts, phrase_context
end

-- 与 vmenu_core.mode_of 同步（独立内联，避免跨组件 require 的模块副本差异）
local function is_vmenu(code)
  if code == "v" then return true end
  if code:sub(1, 5) == "vclip" then return true end
  if code:sub(1, 4) == "vfav" then return true end
  if code:sub(1, 3) == "vqi" then return true end
  if code:sub(1, 4) == "vset" then return true end
  return false
end

-- 属性读写一律 pcall：测试桩或旧引擎可能没有这两个方法，缺了就当没发布。
local function call(obj, method, ...)
  local f = obj and obj[method]
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, obj, ...)
  if ok then return v end
  return nil
end

-- 只有真的把某个候选顶到第 1 位（order[1] ~= 1）才算「上文胜出」；
-- 其它情况一律清空，避免上一次输入的上文残留到下一次。
local function publish_winner(ctx, winner, score)
  local want = winner or ""
  if call(ctx, "get_property", PROP_WINNER) == want then return end
  call(ctx, "set_property", PROP_WINNER, want)
  if want == "" then
    call(ctx, "set_property", PROP_SCORE, "")
  else
    call(ctx, "set_property", PROP_SCORE, string.format("%.5f", score or 0))
  end
end

-- 分析阶段：全部包在 pcall 里；缓冲结果放在外部 st 里，出错也能原样放出
local function analyze(next_candidate, env, st)
  if data == nil then return nil end
  local ok, code = pcall(function() return env.engine.context.input end)
  if not ok or type(code) ~= "string" or not code:match("^[a-z][a-z']*$")
      or code:sub(-1) == "'" or code:find("''", 1, true) then
    return nil
  end
  if is_vmenu(code) or code:sub(1, 1) == "u" then return nil end -- v 菜单 / 部件反查不掺和
  local ok_a, ascii = pcall(function()
    return env.engine.context:get_option("ascii_mode")
  end)
  if ok_a and ascii then return nil end

  local ok_c, contexts, phrase_context = pcall(get_contexts, env.engine.context)
  if not ok_c or contexts == nil then return nil end
  local phrase_candidates = phrase_data[phrase_context]

  -- 较新的词块权重更高；缺失 bucket 的上下文不拖低已知上下文的总权重。
  local context_buckets, weight_total = {}, 0
  for i, ch in ipairs(contexts) do
    local ok_b, bucket = pcall(bucket_of, ch)
    if ok_b and bucket ~= nil then
      local weight = RECENCY_DECAY ^ (i - 1)
      context_buckets[#context_buckets + 1] = { bucket = bucket, weight = weight }
      weight_total = weight_total + weight
    end
  end
  if (#context_buckets == 0 or weight_total <= 0) and not phrase_candidates then return nil end
  if weight_total > 0 then
    for _, item in ipairs(context_buckets) do
      item.weight = item.weight / weight_total
    end
  end

  -- 缓冲候选（够 BUFFER_CAP 就停，后面的走原样透传）
  for cand in next_candidate do
    st.n = st.n + 1
    st.buf[st.n] = cand
    if st.n >= BUFFER_CAP then break end
  end
  if st.n == 0 then return { promote = false } end

  -- 联想只在与原首选覆盖相同拼音区间的候选之间重排。
  local first = st.buf[1]
  local start, finish = first.start, first._end
  if type(start) ~= "number" or type(finish) ~= "number" or finish <= start then
    return { promote = false }
  end
  local strong = {}
  for i = 1, st.n do
    local cand = st.buf[i]
    local t = cand.start == start and cand._end == finish and cand.text
    local score = type(t) == "string" and phrase_candidates and (phrase_candidates[t] or 0) or 0
    if type(t) == "string" and t ~= "" then
      local fc = t:match(FIRST_PAT)
      if fc then
        for _, item in ipairs(context_buckets) do
          local cnt = item.bucket.map[fc]
          if cnt then
            score = score + item.weight * cnt / item.bucket.total
          end
        end
        local chars = candidate_chars(t)
        if chars and #chars > 1 then
          score = score * (1 + PHRASE_BOOST * phrase_continuation(chars))
        end
      end
    end
    if score >= STRONG_P then
      strong[#strong + 1] = { i = i, p = score }
    end
  end
  if #strong == 0 then return { promote = false } end

  table.sort(strong, function(a, b)
    if a.p ~= b.p then return a.p > b.p end
    return a.i < b.i
  end)
  local picked = {}
  local order = {}
  local np = #strong
  if np > MAX_PROMOTE then np = MAX_PROMOTE end
  for k = 1, np do
    local idx = strong[k].i
    picked[idx] = true
    order[#order + 1] = idx
  end
  for i = 1, st.n do
    if not picked[i] then order[#order + 1] = i end
  end
  local top = order[1]
  return { promote = true, order = order,
           winner = (top ~= 1) and st.buf[top].text or nil,
           p = strong[1].p }
end

function M.func(input, env)
  local iter, state, current = input:iter()
  local function next_candidate()
    if not iter then return nil end
    current = iter(state, current)
    if current == nil then iter = nil end
    return current
  end
  local st = { buf = {}, n = 0 }
  local ok, plan = pcall(analyze, next_candidate, env, st)
  local ctx = env.engine and env.engine.context
  if not ok or plan == nil or not plan.promote then
    pcall(publish_winner, ctx, nil)
    -- 无上下文 / 无数据 / 没有候选过线 / 中途出错：缓冲的按原顺序放，再放后续
    for i = 1, st.n do
      yield(st.buf[i])
    end
    for cand in next_candidate do
      yield(cand)
    end
    return
  end

  pcall(publish_winner, ctx, plan.winner, plan.p)
  for _, idx in ipairs(plan.order) do
    local c = st.buf[idx]
    if c ~= nil then
      yield(c)
    end
  end
  for cand in next_candidate do
    yield(cand)
  end
end

return M

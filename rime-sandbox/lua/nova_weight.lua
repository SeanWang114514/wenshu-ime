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
--   3b. 例外：predict_filter 用上文 bigram 顶到第一的那个字（context_win）。
--      单音节时它代表「读上文」的结论（例：上屏「一」后输入 ge → 个），
--      不再被常规最高权重候选推翻；用户词（custom_phrase≈99.5）仍优先。
--   4. 末尾音节是 de 时按左侧上下文给 的/得/地 排序（de_context）。
--
-- 识别 Nova 是否改写：nova_bridge 在 C++ nova_lm_filter 之前把「交给引擎的首候选」
-- 写进 nova_bridge/top；改写后首候选文本会与它不同。与 nova_badge 同一判据。
-- 缓存里额外记住 rewritten 标志：只看 text 无法区分「没改写」和「改写结果为空」，
-- 那会让重入时把上一轮被提上来的候选误当成 Nova 候选（幂等性 bug）。
--
-- 可调参数（rime_ice.custom.yaml 的 patch: 下）：
--   nova_weight/enabled: true
--   nova_weight/base: 2.28                 # 多音节时 Nova 的基础权重
--   nova_weight/margin: 0.0                # 常规候选要超过 Nova 多少才反超
--   nova_weight/single_syllable_base: -1e9 # 单音节时 Nova 权重（相当于禁用）
--   nova_weight/single_freq_weight: 0.08   # 单字用户频率加成系数
--   nova_weight/word_freq_weight: 0.02     # 多字词用户频率加成系数
--   nova_weight/freq_cap: 5.0              # 单条频率加成上限（防刷词霸榜）
--   nova_weight/freq_ttl: 5                # user_freq.txt 缓存秒数
--   nova_weight/de_context: true           # de 按左上下文排序
--   nova_weight/de_window: 6               # de 改序只看前 N 个候选
--   nova_weight/context_win: true          # 单音节尊重 predict_filter 的上文胜出候选
--   nova_weight/context_win_user_quality: 50 # 该分数以上的候选（用户词）不受影响
--   nova_weight/context_win_window: 10     # 只在最前面 N 个候选里找上文胜出候选
--   nova_weight/debug: false               # 写 %APPDATA%\Wenshu\nova_weight.log
--   nova_weight/freq_path: ""              # 覆盖 user_freq.txt 路径（空=用默认）
--   nova_weight/log_path: ""               # 覆盖日志路径（空=用默认）
--   nova_weight/guard_only: false          # true=只保留幻觉/退化守卫，不做旧权重融合
--   nova_weight/global_pool: false         # true=翻页时仍按全量候选做守卫（menu_filter 后置）

local M = {}

local GUARD_WINDOW = 128  -- 守卫只看固定前缀；尾部原样流式放行，绝不吞候选

local APP = os.getenv("APPDATA") or os.getenv("HOME") or "."
local DEFAULT_FREQ = APP .. "/Wenshu/nova_lm/user_freq.txt"
local DEFAULT_LOG = APP .. "/Wenshu/nova_weight.log"
local LOG_MAX = 256 * 1024
local LOG_KEEP = 64 * 1024

local PROP_TEXT = "nova_weight/text"
local PROP_REWRITTEN = "nova_weight/rewritten"
local PROP_INPUT = "nova_weight/input"
local PROP_PRE = "nova_weight/pre"
local PROP_CTX = "nova_context/text"
local PROP_CTX_CACHE = "nova_weight/ctx"   -- 写入缓存那一次的上文，不能与生产者共用键
local PROP_FIRST_PAGE = "nova_bridge/first_page"
local PROP_CTX_WIN = "predict_context/winner"
local PROP_CTX_SCORE = "predict_context/score"

-- 配置/属性访问一律走 pcall：配置写错或宿主没实现某个 getter 时，
-- 过滤器退化成「原样放行」，绝不能因为读配置把整条输入链抛异常。
local function call(obj, method, ...)
  local f = obj and obj[method]
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, obj, ...)
  if ok then return v end
  return nil
end

local function cfg(config, getter, key, default)
  local v = call(config, getter, "nova_weight/" .. key)
  if v == nil then return default end
  return v
end

local function read_cfg(env)
  local c = env.engine.schema.config
  local freq = cfg(c, "get_string", "freq_path", "")
  local log = cfg(c, "get_string", "log_path", "")
  return {
    enabled = cfg(c, "get_bool", "enabled", true),
    base = cfg(c, "get_double", "base", 2.28),
    margin = cfg(c, "get_double", "margin", 0.0),
    single_base = cfg(c, "get_double", "single_syllable_base", -1e9),
    single_freq = cfg(c, "get_double", "single_freq_weight", 0.08),
    word_freq = cfg(c, "get_double", "word_freq_weight", 0.02),
    freq_cap = math.max(0, cfg(c, "get_double", "freq_cap", 5.0)),
    freq_ttl = math.max(0, math.floor(cfg(c, "get_double", "freq_ttl", 5))),
      de_context = cfg(c, "get_bool", "de_context", true),
      de_window = math.max(1, math.floor(cfg(c, "get_double", "de_window", 6))),
      context_win = cfg(c, "get_bool", "context_win", true),
      context_win_q = cfg(c, "get_double", "context_win_user_quality", 50.0),
      context_win_window = math.max(1, math.floor(cfg(c, "get_double", "context_win_window", 10))),
      debug = cfg(c, "get_bool", "debug", false),
      guard_only = cfg(c, "get_bool", "guard_only", false),
      global_pool = cfg(c, "get_bool", "global_pool", false),
    freq_path = (freq ~= "" and freq) or DEFAULT_FREQ,
    log_path = (log ~= "" and log) or DEFAULT_LOG,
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
-- nihao = ni + hao = 2；jixu = ji + xu = 2；wenshu = wen + shu = 2；
-- xi'an / xi an 的分隔符按音节边界处理，各段单独计数。
local function syllable_count(raw)
  local total = 0
  for seg in raw:lower():gmatch("[a-z]+") do
    local n = 0
    for _ in seg:gmatch("[aeiouv]+") do n = n + 1 end
    if n < 1 then n = 1 end
    total = total + n
  end
  if total < 1 then total = 1 end
  return total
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

local function ends_with(s, suf)
  return #s >= #suf and s:sub(-#suf) == suf
end

-- 退化输入：同一个音节（1-6 字节）在尾部连续出现 3 次以上，例如 duoduoduoduo…。
-- 小模型在这种上下文里只会拼出「很好了哦力度多多都铎多读多多」这类胡话（用字全在
-- 常用字表里，靠字符集守卫抓不住），所以直接不采用它的任何改写/造句结果。
local function degenerate_tail(raw)
  local n = #raw
  for u = 1, 6 do
    if n >= u * 3 then
      local unit = raw:sub(n - u + 1)
      local cnt, i = 0, n - u
      while i - u + 1 >= 1 and raw:sub(i - u + 1, i) == unit do
        cnt = cnt + 1
        i = i - u
      end
      if cnt >= 2 then return true end
    end
  end
  return false
end

-- 常见单字动词：它们后面接 de 时优先「得」（跑得快 / 说得好）
local DE_VERBS = {}
for _, ch in ipairs({
  "跑","走","说","做","写","唱","跳","笑","哭","吃","喝","睡","看","听","想",
  "学","干","办","弄","搞","变","长","生","活","忙","累","来","去","起","站",
  "坐","躺","飞","游","打","画","读","讲","问","答","等","找","买","卖","拿",
  "开","关","用","记得","睡","疼","冷","热","急","气","吓","冻","饿","渴",
}) do DE_VERBS[ch] = true end

-- 双字副词：后面接 de 时优先「地」（认真地写 / 高兴地说）
local DE_ADV = {
  "慢慢","快快","轻轻","重重","认真","仔细","努力","用力","大声","小声",
  "悄悄","静静","默默","渐渐","突然","立刻","马上","高兴","开心","耐心",
  "迅速","缓慢","自然","安静","小心","轻松","紧张","兴奋","生气","愉快",
}

local DE_PRON = {}
for _, ch in ipairs({
  "我","你","他","她","它","们","这","那","哪","谁","啥","您","咱",
}) do DE_PRON[ch] = true end

local PARTICLES = { "的", "得", "地" }

local function prop_str(ctx, key)
  local v = call(ctx, "get_property", key)
  if type(v) ~= "string" then return "" end
  return v
end

-- 是否停在候选首页。menu_filter 先把候选按页切片再交给过滤器，第 2 页起的
-- 首候选不是引擎首候选；拿它去判「Nova 是否改写」会污染首屏缓存。
-- 优先读 nova_bridge 写下的判定；单独跑本模块时退回扫 vmenu 的页开关。
local function on_first_page(ctx, cfg_now)
  if cfg_now and cfg_now.global_pool then return true end
  local v = prop_str(ctx, PROP_FIRST_PAGE)
  if v ~= "" then return v ~= "0" end
  for i = 1, 15 do
    local ok, on = pcall(function() return ctx:get_option("vmenu_page_" .. i) end)
    if ok and on then return false end
  end
  return true
end

-- 常用字集合（rime-sandbox/lua/nova_common_chars.lua，由 base.dict.yaml 生成）。
-- 缺模块时退化为空表：幻觉字回退只剩「候选池」一道判定，不会让过滤器挂掉。
local COMMON_CHARS
local function common_chars()
  if COMMON_CHARS == nil then
    local ok, m = pcall(function() return require("nova_common_chars") end)
    COMMON_CHARS = (ok and type(m) == "table") and m or {}
  end
  return COMMON_CHARS
end

local function clause_history(ctx)
  -- nova_lm_filter 会清空 nova_lm_history（nova_lm.cc:546），
  -- 这里优先读 nova_context 另存的副本。
  local h = prop_str(ctx, "nova_context/text")
  if h == "" then h = prop_str(ctx, "nova_lm_history") end
  if h == "-" then return "" end
  return (h:gsub("%s+$", ""))
end

-- 根据已经上屏的当前分句判断 de 该写哪个字。只有能判断时才返回，
-- 拿不准就返回 nil（保持引擎原顺序，不乱改）。
local function de_preference(ctx)
  local h = clause_history(ctx)
  if h == "" then return nil end

  local chars = utf8_chars(h)
  local n = #chars
  local tail = chars[n]
  -- 上一个词已经带了助词，说明这是「xx 的 de」，不再改。
  for _, p in ipairs(PARTICLES) do
    if tail == p then return nil end
  end
  -- AA 叠词（慢慢 / 悄悄）当状语
  if n >= 2 and chars[n] == chars[n - 1] then return "地" end
  for _, w in ipairs(DE_ADV) do
    if ends_with(h, w) then return "地" end
  end
  if DE_VERBS[tail] then return "得" end
  if DE_PRON[tail] then return "的" end
  return nil
end

-- de 排序：只动顺序，不删候选。
--   单音节 de：候选中就有 的/得/地，把想要的那个提到首位。
--   多音节 ……de：候选本身以 的/得/地 结尾，把第一个想要的提到首位。
-- 只看前 de_window 个候选，避免把长尾里的怪词顶上来。
local function de_rank(list, ctx, raw, cfg)
  if not cfg.de_context or #list < 2 then return list end
  if not ends_with(raw, "de") then return list end
  local want = de_preference(ctx)
  if not want then return list end

  local single = (raw == "de")
  local limit = single and #list or math.min(#list, cfg.de_window)
  local idx
  for i = 1, limit do
    local text = list[i].text
    if single then
      if text == want then idx = i; break end
    elseif ends_with(text, want) then
      idx = i; break
    end
  end
  if not idx or idx == 1 then return list end
  local out = { list[idx] }
  for i, cand in ipairs(list) do
    if i ~= idx then out[#out + 1] = cand end
  end
  return out
end

local function load_freq(env, cfg)
  if cfg.freq_path == "" then return {} end
  local now = os.time()
  if env._nw_freq and (now - (env._nw_freq_at or 0)) < cfg.freq_ttl then
    return env._nw_freq
  end
  local t = {}
  local f = io.open(cfg.freq_path, "r")
  if f then
    for line in f:lines() do
      local w, c = line:match("^([^\t#]+)\t(%d+)")
      if w and tonumber(c) then t[w] = tonumber(c) end
    end
    f:close()
  end
  env._nw_freq = t
  env._nw_freq_at = now
  return t
end

local function append_log(cfg, line)
  if cfg.log_path == "" then return end
  local f = io.open(cfg.log_path, "a")
  if not f then return end
  local size = f:seek("end") or 0
  if size > LOG_MAX then
    f:close()
    local src = io.open(cfg.log_path, "r")
    local keep = ""
    if src then
      keep = src:read("*a"):sub(-LOG_KEEP)
      src:close()
    end
    f = io.open(cfg.log_path, "w")
    if not f then return end
    f:write(keep)
  end
  f:write(line)
  f:close()
end

-- 幻觉守卫：Nova 原地覆盖 taken[0] 后，若新首候选的用字既不在候选池也不在常用字表
-- （或输入是退化叠字），回退到引擎原首候选 pre。只改顺序/文本，不造新候选。
local function guard_first(list, ctx, raw, pre, syl, deg)
  local first_now = list[1] and list[1].text or ""
  if pre == "" or first_now == "" or first_now == pre or raw == "wenshu"
      or not (deg or syl >= 2) or #list < 2 then
    return false
  end
  local pool = {}
  for i = 2, #list do
    for _, ch in ipairs(utf8_chars(list[i].text)) do pool[ch] = true end
  end
  local ok_all, cm = true, common_chars()
  for _, ch in ipairs(utf8_chars(first_now)) do
    if not pool[ch] and not cm[ch] then ok_all = false; break end
  end
  if not (deg or not ok_all) then return false end
  list[1] = ShadowCandidate(list[1], "nova_weight", pre, list[1].comment)
  call(ctx, "set_property", PROP_REWRITTEN, "0")
  call(ctx, "set_property", PROP_TEXT, "")
  call(ctx, "set_property", "prediction/guard_reverted", "1")
  call(ctx, "set_property", "prediction/guard_blocked_text", first_now)
  return true
end

-- 新融合链专用：只做守卫，不碰 base / quality / 旧 bigram / 的得地。
-- 固定前缀参与守卫，前缀之后的候选原样流式放行（不进缓存、不进排序）。
local function guard_only_func(input, env, cfg)
  local ctx = env.engine.context
  local raw = call(ctx, "get_input") or ctx.input or ""
  if not cfg.enabled or is_special(raw) then
    for cand in input:iter() do yield(cand) end
    return
  end
  if not on_first_page(ctx, cfg) then
    for cand in input:iter() do yield(cand) end
    return
  end
  local it, state, ctrl = input:iter()
  local list = {}
  for i = 1, GUARD_WINDOW do
    local c = it(state, ctrl)
    if not c then break end
    list[i] = c
    ctrl = c
  end
  if #list > 0 then
    -- 新链里 prediction_capture 在 C++ 改写前记录基准首候选；优先用它，
    -- 老链没有这个属性时回退到 nova_bridge/top。
    local pre = prop_str(ctx, "prediction/pre_native_top")
    if pre == "" then pre = prop_str(ctx, "nova_bridge/top") end
    local blocked = guard_first(list, ctx, raw, pre, syllable_count(raw), degenerate_tail(raw))
    call(ctx, "set_property", "prediction/guard_status", blocked and "reverted" or "ok")
    for _, cand in ipairs(list) do yield(cand) end
  end
  -- 尾部：拿到一个就放一个，不缓存 Candidate 对象。
  while true do
    local c = it(state, ctrl)
    if not c then break end
    yield(c)
    ctrl = c
  end
end

function M.func(input, env)
  local cfg_now = read_cfg(env)
  local ctx = env.engine.context
  local raw = call(ctx, "get_input") or ctx.input or ""

  if cfg_now.guard_only then
    guard_only_func(input, env, cfg_now)
    return
  end

  if not cfg_now.enabled or is_special(raw) then
    for cand in input:iter() do yield(cand) end
    return
  end

  -- 第 2 页起只做原样放行：不改候选、不读写首屏缓存。
  if not on_first_page(ctx, cfg_now) then
    for cand in input:iter() do yield(cand) end
    return
  end

  local list = {}
  for cand in input:iter() do list[#list + 1] = cand end
  if #list == 0 then return end

  local pre = prop_str(ctx, "nova_bridge/top")
  local ctx_text = prop_str(ctx, PROP_CTX)
  local first = list[1].text
  local cached = (prop_str(ctx, PROP_INPUT) == raw
                  and prop_str(ctx, PROP_PRE) == pre
                  and prop_str(ctx, PROP_CTX_CACHE) == ctx_text
                  and prop_str(ctx, PROP_REWRITTEN) ~= "")
  -- 缓存只认「同一输入 + 同一首候选 + 同一上文」：翻页回来、C++ 重选换掉首候选、
  -- 上屏后上文变了，都不能复用上一轮的首屏结论。
  if cached then
    local c_rw = prop_str(ctx, PROP_REWRITTEN) == "1"
    local c_text = prop_str(ctx, PROP_TEXT)
    if c_rw then
      if c_text == "" or first ~= c_text then cached = false end
    elseif pre ~= "" and first ~= pre then
      cached = false
    end
  end
  local rewritten, nova_text

  if cached then
    rewritten = prop_str(ctx, PROP_REWRITTEN) == "1"
    nova_text = prop_str(ctx, PROP_TEXT)
    if nova_text == "" then nova_text = nil end
  else
    -- wenshu_pin 会在 wenshu 输入时插入「文枢」，不是 Nova 改写。
    local pinned = (raw == "wenshu" and first == "文枢")
    rewritten = (pre ~= "" and first ~= pre and not pinned)
    nova_text = rewritten and first or nil
    call(ctx, "set_property", PROP_INPUT, raw)
    call(ctx, "set_property", PROP_PRE, pre)
    -- 只写自己的缓存副本；nova_context/text 是 nova_context 的生产者属性，不能覆写。
    call(ctx, "set_property", PROP_CTX_CACHE, ctx_text)
    call(ctx, "set_property", PROP_REWRITTEN, rewritten and "1" or "0")
    call(ctx, "set_property", PROP_TEXT, nova_text or "")
  end
  -- 缓存被清掉但 rewritten=1 没有文本时，退回「未改写」语义，避免把 nil 当候选。
  if rewritten and not nova_text then rewritten = false end

  -- 防御（幻觉字回退）：GPT-2 在退化上下文（长串叠字等）里可能「发明」词典里根本没有的字，
  -- 例如 多多多多… 之后把首候选改写成 茤（茤 在 cn_dicts 里根本不是 duo 的候选）。
  -- C++ 的 nova_lm_filter 是「原地替换 taken[0]」：合法改写用字通常还留在候选池里
  -- （词典原位），所以「改写文本的字全部不在候选池」= 幻觉。此时整个改写回退为
  -- 引擎原首候选（pre），不让 LM 的幻觉字上屏。
  -- 只拦多音节：单音节的改写本来就被 single_syllable_base 压到垫底，到不了首位；
  -- 只看当前流而不是缓存标志：C++ 每次迭代都会重新改写，重入也必须拦得住。
  local syl = syllable_count(raw)
  local deg = degenerate_tail(raw)
  do
    local first_now = list[1] and list[1].text or ""
    if guard_first(list, ctx, raw, pre, syl, deg) then
        if nova_text == first_now then
          rewritten = false
          nova_text = nil
        end
    end
  end

  -- 参与计分的锚点文本：改写时是 Nova 的候选，未改写时是引擎首候选（pre）。
  local anchor = nova_text or pre
  if anchor == "" then anchor = list[1].text end

  local q_own, has_pre = 0, false
  for _, cand in ipairs(list) do
    if cand.text == pre then has_pre = true end
    if cand.text == anchor then
      local q = cand.quality or 0
      if q > q_own then q_own = q end
    end
  end

  local freq = load_freq(env, cfg_now)
  local function freq_bonus(text)
    local n = freq[text] or 0
    if n <= 0 then return 0 end
    -- 注意：单个汉字在 UTF-8 里是 3 字节，不能用 #text == 1 判断单字
    local w = (#utf8_chars(text) == 1) and cfg_now.single_freq or cfg_now.word_freq
    local v = w * math.log(1 + n)
    if v > cfg_now.freq_cap then return cfg_now.freq_cap end
    return v
  end

  local base
  if rewritten then
    base = (syl <= 1) and cfg_now.single_base or cfg_now.base
  else
    -- 未改写时该词本身是常规候选：单音节不加 Nova 基础分（常规权重最大），
    -- 多音节才加 base，实现「两个权重相加」。
    base = (syl <= 1) and 0 or cfg_now.base
  end
  local nova_score = base + q_own + freq_bonus(anchor)

  local best, best_idx, best_score = nil, nil, -1e9
  for i, cand in ipairs(list) do
    if cand.text ~= anchor then
      local s = (cand.quality or 0) + freq_bonus(cand.text)
      if s > best_score then
        best, best_idx, best_score = cand, i, s
      end
    end
  end

  local promote = best ~= nil and best_score > nova_score + cfg_now.margin
  local out = list
  if promote then
    out = { best }
    for i, cand in ipairs(list) do
      if i ~= best_idx then out[#out + 1] = cand end
    end
  end

  -- 上文 bigram 已经把某个候选顶到第 1 位（predict_filter 写入 predict_context/winner）：
  -- 单音节时它就是「读上文」的结论，不能被上面这轮「常规 quality 复活」推翻，
  -- 否则「一 + ge」会从 个 退回词典默认的 各。用户词优先级更高，不参与。
  local ctx_win
  if cfg_now.context_win and syl <= 1 then
    local want = prop_str(ctx, PROP_CTX_WIN)
    local top = out[1]
    if want ~= "" and top and want ~= top.text
        and (top.quality or 0) < cfg_now.context_win_q then
      local limit = math.min(#out, cfg_now.context_win_window)
      for i = 2, limit do
        if out[i] and out[i].text == want then
          local moved = { out[i] }
          for j, cand in ipairs(out) do
            if j ~= i then moved[#moved + 1] = cand end
          end
          out = moved
          local p = prop_str(ctx, PROP_CTX_SCORE)
          ctx_win = want .. (p ~= "" and ("@" .. p) or "")
          break
        end
      end
    end
  end

  -- C++ 重选把原词换成同范围、quality=0 的 SimpleCandidate，原首选可能已不在池里。
  -- 只补回无上文的完整一、二字词；不改整句、补全、用户选词及有学习依据的排序。
  local first = list[1]
  if rewritten and not has_pre and syl <= 2 and first.text == nova_text and first.type == "phrase"
      and first.quality == 0 and first.start == 0 and first._end == #raw
      and utf8.len(pre) == syl and utf8.len(nova_text) == syl
      and prop_str(ctx, "nova_bridge/input") == raw and clause_history(ctx) == ""
      and prop_str(ctx, "nova_pins") == "" and prop_str(ctx, "nova_sel") == ""
      and prop_str(ctx, PROP_CTX_WIN) == "" and best_score < cfg_now.context_win_q
      and math.max(freq_bonus(nova_text), freq_bonus(out[1].text)) <= freq_bonus(pre) then
    table.insert(out, 1, ShadowCandidate(first, "nova_weight", pre, ""))
  end

  out = de_rank(out, ctx, raw, cfg_now)

  if cfg_now.debug then
    append_log(cfg_now, string.format(
    "%s\traw=%s\tsyl=%d\tpre=%s\trw=%d\tnova=%s\tq_own=%.3f\tnova_score=%.3f\tbest=%s\tbest_score=%.3f\tpromote=%d\ttop=%s\tctxwin=%s\n",
    os.date("%H:%M:%S"), raw, syl, pre, rewritten and 1 or 0, anchor,
    q_own, nova_score, best and best.text or "", best_score,
    promote and 1 or 0, out[1] and out[1].text or "", ctx_win or ""))
  end

  for _, cand in ipairs(out) do yield(cand) end
end

return M

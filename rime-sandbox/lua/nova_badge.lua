-- nova_badge.lua —— GPT-2 改写标记 + 候选可能性（权重）展示
-- 位置：必须排在 nova_lm_filter 之后、grid_guard 之前。
--
-- 原理：nova_bridge 在 nova_lm_filter 之前把「交给引擎的首候选文本」写进
--       context property `nova_bridge/top`；C++ 的 nova_lm_filter 只在真的改写
--       首候选（retexted_）时才替换 taken[0]。这里比较两者，改写则追加 "nova"。
--       同时把候选 quality 换算成「可能性」：以首候选权重为 1，叠加候选排名
--       衰减（prob_decay），归一化后追加到 comment。引擎前几名 quality 常常
--       只差 0.5%（2.21 vs 2.20），纯比值会算成每人 11%，没有可读性；排名
--       衰减表达的是「引擎按这个顺序排序」这件事本身的置信度。
--       上屏文本不变，quality 不变，排序不变。
--
-- 开关：%APPDATA%\Wenshu\nova-debug.txt（每个新输入重读一次）
--   badge=1          打开 GPT-2 改写标记
--   log=1            写 %APPDATA%\Wenshu\nova_lm\status.log
--   prob=1           显示可能性/权重（默认开；prob=0 关闭）
--   prob_style=percent|bar   percent=62% / bar=███░░
--   prob_min=0.01    低于该概率不显示（默认 1%）
--   prob_temp=1.0    越大越平（各候选接近），越小越尖（首候选突出）
--   prob_bars=5      条形图格数
--   prob_decay=0.72  候选排名衰减：第 n 名权重乘以 decay^(n-1)
--   占位候选「原始输入」（nova_bridge 在无候选时补的那条）和单候选不显示可能性

local M = {}

local APP = os.getenv("APPDATA") or "."
local CFG = APP .. "/Wenshu/nova-debug.txt"
local LOG = APP .. "/Wenshu/nova_lm/status.log"
local LOG_MAX = 512 * 1024

local function read_value(txt, key)
  for line in txt:gmatch("[^\r\n]+") do
    local k, v = line:match("^%s*([%w_%-]+)%s*=%s*(.-)%s*$")
    if k == key then return v end
  end
  return nil
end

local function read_flag(txt, key, default)
  local v = read_value(txt, key)
  if v == nil then return default end
  v = v:lower()
  return v == "1" or v == "true" or v == "on" or v == "yes"
end

local function read_num(txt, key, default)
  local v = read_value(txt, key)
  if v == nil then return default end
  local n = tonumber(v)
  return n or default
end

local function load_cfg()
  local f = io.open(CFG, "r")
  local txt = ""
  if f then txt = f:read("*a") or ""; f:close() end
  local temp = read_num(txt, "prob_temp", 1.0)
  local bars = math.floor(read_num(txt, "prob_bars", 5))
  local decay = read_num(txt, "prob_decay", 0.72)
  return {
    badge = read_flag(txt, "badge", false),
    log = read_flag(txt, "log", false),
    prob = read_flag(txt, "prob", true),
    style = read_value(txt, "prob_style") == "bar" and "bar" or "percent",
    min = math.max(0, math.min(1, read_num(txt, "prob_min", 0.01))),
    temp = temp > 0 and temp or 1.0,
    bars = bars > 0 and bars or 5,
    decay = math.max(0.05, math.min(0.99, decay)),
  }
end
-- 性能：nova-debug.txt 原来「每次输入变化」都 io.open 全读一遍（每键一次）。
-- 调试开关本来就是手动改的，缓存 1 秒足够即时生效，同时把逐键磁盘 IO 降为 0。
local _cfg_cache, _cfg_at = nil, 0
local function cached_cfg()
  local now = os.clock()
  if not _cfg_cache or now - _cfg_at > 1 then
    _cfg_cache, _cfg_at = load_cfg(), now
  end
  return _cfg_cache
end

-- 把 "12.3mspull=0.1ms 中国^=99/种过 swaps=1 ..." 拆成 (ms, swaps, marks)
local function parse_lm(ctx)
  local info = ctx:get_property("nova_lm") or ""
  local ms = info:match("^(%d+%.?%d*)ms") or ""
  local sw = info:match("swaps=(%d+)") or "0"
  local marks = 0
  for _ in info:gmatch("%^") do marks = marks + 1 end
  for _ in info:gmatch("~") do marks = marks + 1 end
  return ms, sw, marks
end

local function append_log(line)
  local f = io.open(LOG, "a")
  if not f then return end
  local size = f:seek("end") or 0
  if size > LOG_MAX then
    f:close()
    f = io.open(LOG, "w")
    if not f then return end
    f:write("# time\tinput\tcand1\tlm_ms\tswaps\tmarks\tbadge\n")
  end
  f:write(line)
  f:close()
end

-- 占位候选：nova_bridge 在上游没有任何候选时补的那条「原始输入」。
-- 它没有可比权重，也不该参与归一化——否则只剩它一条时必然算出 100%。
local function is_placeholder(cand)
  if (cand.type or "") == "nova_hold" then return true end
  return (cand.comment or ""):find("原始输入", 1, true) ~= nil
end

-- quality → 可能性：权重 = (q/q_max)^(1/temp) × decay^(排名-1)，再归一化。
-- 不看绝对量纲：词典权重可以差到 1e6，直接 softmax 会饱和成 100% / 0%。
-- 排名衰减是必要的：引擎前几名 quality 常常只差 0.5%，纯比值等于「人人 11%」，
-- 而首候选其实明显更该被选中；decay=0.72 时 9 条候选约为 29/21/15/11/8/6/4/3/2%，
-- 既有区分度，也不会把首候选吹成 100%。
-- temp > 1 更平（各候选更接近），temp < 1 更尖（首候选更突出）。
local function compute_probs(list, cfg)
  local idx = {}
  for i = 1, #list do
    if not is_placeholder(list[i]) then idx[#idx + 1] = i end
  end
  -- 只有一条真实候选时没有「不同可能性」可言，不显示
  if #idx < 2 then return nil end
  local q, maxq = {}, 0
  for _, i in ipairs(idx) do
    local v = tonumber(list[i].quality) or 0
    if v < 0 then v = 0 end
    q[i] = v
    if v > maxq then maxq = v end
  end
  if maxq <= 0 then return nil end
  local t = (cfg.temp and cfg.temp > 0) and cfg.temp or 1.0
  local decay = (cfg.decay and cfg.decay > 0) and cfg.decay or 0.72
  local sum, w = 0, {}
  local rank = 0
  for _, i in ipairs(idx) do
    rank = rank + 1
    local r = q[i] / maxq
    local x = (r > 0) and math.exp(math.log(r) / t) or 0
    x = x * (decay ^ (rank - 1))
    w[i] = x
    sum = sum + x
  end
  if sum <= 0 or sum ~= sum then return nil end
  local p = {}
  for _, i in ipairs(idx) do p[i] = w[i] / sum end
  return p
end

local function has_marker(cmt)
  return cmt:find("%d+%%") ~= nil or cmt:find("█") ~= nil or cmt:find("░") ~= nil
end

local function prob_label(p, cfg)
  if cfg.style == "bar" then
    local filled = math.floor(p * cfg.bars + 0.5)
    if filled < 0 then filled = 0 end
    if filled > cfg.bars then filled = cfg.bars end
    return string.rep("█", filled) .. string.rep("░", cfg.bars - filled)
  end
  -- 有别的候选在竞争时，首候选不给到 100%：可能性是估计，不是确定
  local pct = math.floor(p * 100 + 0.5)
  if pct > 99 then pct = 99 end
  return string.format("%d%%", pct)
end

local function decorate(cand, cmt)
  if type(ShadowCandidate) ~= "function" then return cand end
  return ShadowCandidate(cand, cand.type, cand.text, cmt)
end

function M.init(env)
  env._raw = nil
  env._cfg = cached_cfg()
end

function M.func(input, env)
  local ctx = env.engine.context
  local raw = ctx.input or ""
  local cfg = env._cfg or cached_cfg()
  if raw ~= env._raw then
    env._raw = raw
    cfg = cached_cfg()
    env._cfg = cfg
  end
  if not input then return end

  local list = {}
  for cand in input:iter() do list[#list + 1] = cand end
  local n = #list
  local probs = cfg.prob and compute_probs(list, cfg) or nil

  -- 神经重排之后以 prediction/* 为准（跨页一致、且已排除被守卫回退的 Nova 幻觉）；
  -- 未接入 prediction_filter 时回退到 nova_bridge/top，保持旧行为与单测兼容。
  local pred_status = ctx:get_property("prediction/status") or ""
  local first_text = list[1] and list[1].text
  local rewritten
  if pred_status ~= "" then
    -- 只有最终 source=nova 且首候选仍等于 Nova 改写文本时才打标；
    -- prediction_filter 恢复的基准首候选（source=rime）不能再被误标成 Nova。
    local source = ctx:get_property("prediction/source") or ""
    local nova_text = ctx:get_property("prediction/nova_text") or ""
    rewritten = source == "nova" and nova_text ~= "" and first_text == nova_text
  else
    local pre = ctx:get_property("nova_bridge/top") or ""
    rewritten = (pre ~= "" and first_text ~= nil and first_text ~= pre)
  end
  local marked = false

  for i = 1, n do
    local cand = list[i]
    -- 只有确认是 GPT-2 改写（而非神经重排会把原首候选挪到第 2 位）才去重。
    local dedup_text = (pred_status ~= "")
        and (ctx:get_property("prediction/top") or first_text)
        or first_text
    if i > 1 and rewritten and cand.text == dedup_text then
      -- skip
    else
      local cmt = cand.comment or ""
      local from_nova = rewritten
      if i == 1 and cfg.badge and from_nova then
        marked = true
        cmt = (cmt ~= "") and (cmt .. " · nova") or "nova"
      end
      if probs and probs[i] and probs[i] >= cfg.min and not has_marker(cmt) then
        local label = prob_label(probs[i], cfg)
        cmt = (cmt ~= "") and (cmt .. " · " .. label) or label
      end
      if cmt ~= (cand.comment or "") then
        yield(decorate(cand, cmt))
      else
        yield(cand)
      end
    end
  end

  if cfg.log and raw ~= "" and n > 0 then
    local ms, sw, marks = parse_lm(ctx)
    append_log(string.format("%s\t%s\t%s\t%s\t%s\t%d\t%d\n",
      os.date("%H:%M:%S"), raw, first_text or "", ms, sw, marks, marked and 1 or 0))
  end
end

return M

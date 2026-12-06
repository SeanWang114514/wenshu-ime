-- nova_badge.lua —— GPT-2 改写标记（调试用）
-- 位置：必须排在 nova_lm_filter 之后、grid_guard 之前。
--
-- 原理：nova_bridge 在 nova_lm_filter 之前，把「它交给引擎的首候选文本」写进
--       context property `nova_bridge/top`；C++ 的 nova_lm_filter 只在真的改写了
--       首候选（retexted_）时才替换 taken[0]。于是这里比较「现在的首候选」和那个
--       property：两者不同 → 这一条是 GPT-2 改出来的 → 在**注释位**追加 "nova"。
--       用 ShadowCandidate 只换注释、不动 text，所以上屏内容完全不变。
--       同时：改写后的首候选如果和后面的某条引擎候选文本相同（典型：首候选被改成
--       引擎原本的第 2 条「时间」，第 2 条还在），把后面那条重复的丢掉。
--
-- 开关：%APPDATA%\Wenshu\nova-debug.txt（设置窗「Nova 调试」页写入）
--   badge=1   打开候选标记
--   log=1     把每个键的运行状况写进 %APPDATA%\Wenshu\nova_lm\status.log
-- 每个新输入读一次文件（约 100 字节），同一输入内复用缓存。

local M = {}

local APP = os.getenv("APPDATA") or "."
local CFG = APP .. "/Wenshu/nova-debug.txt"
local LOG = APP .. "/Wenshu/nova_lm/status.log"
local LOG_MAX = 512 * 1024

local function read_flag(txt, key)
  for line in txt:gmatch("[^\r\n]+") do
    local k, v = line:match("^%s*([%w_%-]+)%s*=%s*(.-)%s*$")
    if k == key then
      v = v:lower()
      return v == "1" or v == "true" or v == "on" or v == "yes"
    end
  end
  return nil
end

local function load_cfg()
  local f = io.open(CFG, "r")
  if not f then return false, false end
  local txt = f:read("*a") or ""
  f:close()
  return read_flag(txt, "badge") == true, read_flag(txt, "log") == true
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

function M.init(env)
  env._raw = nil
  env._badge, env._log = load_cfg()
end

function M.func(input, env)
  local ctx = env.engine.context
  local raw = ctx.input or ""
  if raw ~= env._raw then
    env._raw = raw
    env._badge, env._log = load_cfg()
  end
  if not input then return end

  -- nova_lm_filter 之前那条首候选的文本；空 = 这次没走桥接（v 菜单 / 拆字 / 英文）
  local pre = ctx:get_property("nova_bridge/top") or ""
  local first_text, marked = nil, false
  local n = 0
  for cand in input:iter() do
    n = n + 1
    if n == 1 then
      first_text = cand.text
      if env._badge and pre ~= "" and cand.text ~= pre then
        marked = true
        local cmt = cand.comment or ""
        local tag = (cmt ~= "") and (cmt .. " · nova") or "nova"
        yield(ShadowCandidate(cand, cand.type, cand.text, tag))
      else
        yield(cand)
      end
    else
      -- GPT-2 把首候选改成了引擎原本的第 2/3 候选文本时，原候选还在后面，
      -- 面板会出现「时间 nova / 时间」这种重复。改写成功后丢掉后续同文本候选。
      -- 只在确实发生改写时去重，正常同音不同源的候选不受影响。
      if not (pre ~= "" and first_text ~= pre and cand.text == first_text) then
        yield(cand)
      end
    end
  end

  if env._log and raw ~= "" and n > 0 then
    local ms, sw, marks = parse_lm(ctx)
    append_log(string.format("%s\t%s\t%s\t%s\t%s\t%d\t%d\n",
      os.date("%H:%M:%S"), raw, first_text or "", ms, sw, marks, marked and 1 or 0))
  end
end

return M

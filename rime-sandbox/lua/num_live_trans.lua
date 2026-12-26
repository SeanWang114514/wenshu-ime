-- num_live_trans.lua  在零宽 composition 上吐出「常用词」候选
local D = require("num_live_data")
local M = {}

function M.init(env)
  D.load()
  env.commit_conn = env.engine.context.commit_notifier:connect(function(ctx)
    ctx:set_property("num_live_buf", "")
    ctx:set_property("num_live_pending", "")
    ctx:set_property("num_live_back", "")
  end)
end

function M.fini(env)
  if env.commit_conn then env.commit_conn:disconnect() end
end

function M.func(input, seg, env)
  local ctx = env and env.engine and env.engine.context
  local buf = (ctx and ctx:get_property("num_live_buf")) or (NUM_LIVE and NUM_LIVE.buf) or ""
  if buf == "" then return end
  -- proc 把 ctx.input 设成 N 个零宽空格（N=数字位数）以隐藏 preedit；
  -- 同时接受原始数字串，兼容其它调用路径。
  local ZW = "\226\128\139"
  local n = select(2, input:gsub(ZW, ""))
  local is_ghost = (n == #buf and #input == n * #ZW)
  if input ~= buf and not is_ghost then return end
  local list = D.common(buf)
  if #list == 0 then return end
  local dbg = {} for i = 1, math.min(6, #list) do dbg[#dbg + 1] = list[i].text end
  -- 性能：这里原来每键 io.open/append/close；诊断需要时在 dev 副本里恢复。
  for i, e in ipairs(list) do
    if i > 45 then break end
    -- Rime 候选文本同时用于绘制和提交，保留需要上屏的实际文本。
    -- 在 comment 中附上自定界的完整显示文本；Weasel 展示层读取后隐藏标记，
    -- 鼠标选词仍通过 Rime 原候选提交 text，不会重复上屏已输入数字。
    local full = e.text
    local text = full
    if text:sub(1, #buf) == buf then text = text:sub(#buf + 1) end
    local marker = ""
    if ctx and ctx:get_property("wenshu_num_display_v1") == "1" then
      marker = "\31NL1:" .. #full .. ":" .. full
    end
    local c = Candidate("num_live", seg.start, seg._end, text, marker)
    c.quality = 1000 - i
    yield(c)
  end
end

return M

-- num_live_trans.lua  在零宽 composition 上吐出「常用词」候选
local D = require("num_live_data")
local M = {}

function M.init(env)
  D.load()
end

function M.func(input, seg, env)
  local buf = (NUM_LIVE and NUM_LIVE.buf) or ""
  if buf == "" or #input == 0 then return end
  local list = D.query(buf)
  for i, e in ipairs(list) do
    if i > 45 then break end
    local c = Candidate("num_live", seg.start, seg._end, e.text, e.code)
    c.quality = 1000 - i
    yield(c)
  end
end

return M

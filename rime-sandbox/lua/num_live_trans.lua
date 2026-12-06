-- num_live_trans.lua  在零宽 composition 上吐出「常用词」候选
local D = require("num_live_data")
local M = {}

function M.init(env)
  D.load()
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
  local f = io.open(rime_api.get_user_data_dir() .. "/num-live.log", "a")
  if f then f:write(os.date("%H:%M:%S") .. " trans buf=" .. buf .. " n=" .. #list .. " :: " .. table.concat(dbg, " | ") .. "\n") f:close() end
  for i, e in ipairs(list) do
    if i > 45 then break end
    local c = Candidate("num_live", seg.start, seg._end, e.text, "")
    c.quality = 1000 - i
    yield(c)
  end
end

return M

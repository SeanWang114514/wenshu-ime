-- 与按键语义解耦的状态观测：只由独立托盘的 Windows 消息处理器读取。
-- 不在候选链上写盘；不改输入文本、选项、候选及其排序。
local M = {}
function M.func(input, env)
  local ctx = env.engine.context
  local ascii = ctx:get_option("ascii_mode") and true or false
  local id = tostring(env.engine.schema.schema_id or "")
  ctx:set_property("wenshu_presentation", id .. ":" .. (ascii and "ascii" or "text"))
  if input then for c in input:iter() do yield(c) end end
end
return M

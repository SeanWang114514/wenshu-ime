-- nova_tree_dump.lua : 调试用，读 nova_lm_filter 写回的最终 nova_tree（含 u 标记）
local M = {}
function M.init(env)
end
function M.func(input, env)
  local ctx = env.engine.context
  local t = ctx:get_property("nova_tree") or ""
  local f = io.open((os.getenv("APPDATA") or ".") .. "/Wenshu/nova_lm/bridge.log", "a")
  if f then
    f:write(string.format("%s  FINAL input=%s\n%s\n", os.date("%H:%M:%S"), ctx.input or "", t))
    f:close()
  end
  for cand in input:iter() do yield(cand) end
end
return M

-- 拆字暂时无结果时展示原始串；不提交、不改 context.input，后续按键仍走拆字。
local M = {}

function M.func(input, env)
  local ctx = env.engine.context
  local raw = ctx.input or ""
  if ctx:get_option("ascii_mode") or raw:match("^u[a-z']+$") == nil then
    for cand in input:iter() do yield(cand) end
    return
  end
  local found = false
  for cand in input:iter() do
    found = true
    yield(cand)
  end
  if not found then
    local raw = env.engine.context.input
    -- affix_segmentor 已把 u 拆为 phony 前缀段，候选覆盖后面的编码段。
    yield(Candidate("u_fallback", 1, #raw, raw, ""))
  end
end

return M

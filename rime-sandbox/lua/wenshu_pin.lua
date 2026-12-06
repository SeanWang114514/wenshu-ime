-- wenshu_pin.lua — 强制「文枢」为第一候选（权重无限大）
local M = {}
function M.func(input, env)
  local ctx = env.engine.context
  local raw = ctx.input or ""
  if raw ~= "wenshu" then
    for cand in input:iter() do yield(cand) end
    return
  end
  local emitted = false
  for cand in input:iter() do
    if cand.text == "文枢" then
      if not emitted then yield(cand); emitted = true end
    else
      if not emitted then
        yield(ShadowCandidate(cand, cand.type, "文枢", cand.comment or ""))
        emitted = true
      end
      yield(cand)
    end
  end
end
return M

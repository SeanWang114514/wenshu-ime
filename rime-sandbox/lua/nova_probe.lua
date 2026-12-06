-- nova_probe.lua : 自检探针，必须排在 nova_lm_filter 之后
-- 打 nova 时候选首位给一个全大写 NOVA，并用 C++ 滤镜写下的 nova_lm_ready 证明引擎在跑
local M = {}

function M.init(env)
  local cfg = env.engine.schema.config
  env.enabled = cfg:get_bool("nova_bridge/probe")
  if env.enabled == nil then env.enabled = true end
  env.debug = cfg:get_bool("nova_bridge/debug") or false
end

function M.func(input, env)
  local ctx = env.engine.context
  local raw = ctx.input or ""
  if env.enabled and raw:lower() == "nova" then
    -- C++ 的 announce() 在 Apply 一进来就写 "1"（前提是模型已加载），所以本滤镜排它后面才看得到
    local ready = ctx:get_property("nova_lm_ready")
    local note = (ready == "1") and "GPT-2 已启用" or "GPT-2 未回执"
    if env.debug then
      local f = io.open((os.getenv("APPDATA") or ".") .. "/Wenshu/nova_lm/bridge.log", "a")
      if f then
        f:write(string.format("%s  PROBE ready=%s raw=%s\n", os.date("%H:%M:%S"), tostring(ready), raw))
        f:close()
      end
    end
    yield(Candidate("nova_probe", 0, #raw, "NOVA", note))
  end
  -- input 可能为 nil：上游 lua 滤镜没有产出候选时 rime-lua 交给下一个滤镜的是空 translation
  -- （历史上这里抛 "attempt to index a nil value (local 'input')"）。
  if not input then return end
  for cand in input:iter() do yield(cand) end
end

return M

local M = {}
function M.init(env)
  env.w = io.open(rime_api.get_user_data_dir() .. "/new-probe.txt", "w")
end
function M.func(input, env)
  local ctx=env.engine.context
  local id=env.engine.schema.schema_id
  local fside=io.open(rime_api.get_user_data_dir() .. "/state-loaded.txt", "a")
  if fside then fside:write(id .. chr(10)); fside:close() end
  local txt=id .. ":" .. (ctx:get_option("ascii_mode") and "ascii" or "text")
  ctx:set_property("wenshu_presentation",txt)
  if env.w then env.w:write(txt..chr(10)); env.w:flush() end
  for cand in input:iter() do yield(cand) end
end
return M

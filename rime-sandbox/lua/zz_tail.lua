local M={}
function M.func(input,env)
  local raw=""; pcall(function() raw=env.engine.context.input or "" end)
  local n,pre=0,{}
  for cand in input:iter() do n=n+1; if n<=10 then pre[#pre+1]=cand.text.."/"..tostring(cand.type) end; yield(cand) end
  local d="."; pcall(function() d=rime_api.get_user_data_dir() end)
  local f=io.open(d.."/probe.log","a"); if f then
    local pd=""; pcall(function() pd=env.engine.context:get_preedit().text end)
    f:write(os.date("%H:%M:%S").." TAIL raw=["..raw.."] preedit=["..pd.."] n="..n.." :: "..table.concat(pre,"|").."\n"); f:close() end
end
return M

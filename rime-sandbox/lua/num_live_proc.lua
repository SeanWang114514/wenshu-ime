-- num_live_proc.lua  数字直接上屏 + 零宽 composition 承载「常用词」候选
local D = require("num_live_data")
local DEBUG = false
local LOG = nil
local ZW = "\226\128\139"

NUM_LIVE = NUM_LIVE or { buf = "" }

local function log(s)
  if not DEBUG then return end
  if not LOG then LOG = rime_api.get_user_data_dir() .. "/num-live.log" end
  local f = io.open(LOG, "a")
  if f then f:write(os.date("%H:%M:%S") .. " " .. tostring(s) .. "\n") f:close() end
end

local function digit_of(key)
  local kc = key.keycode
  if kc >= 0x31 and kc <= 0x39 then return string.char(kc) end
  if kc >= 0xffb1 and kc <= 0xffb9 then return string.char(kc - 0xffb0) end
  if kc == 0x30 or kc == 0xffb0 then return "0" end
  return nil
end

local function is_ghost(input)
  if input == "" then return false end
  return input:match("^[\226\128\139]+$") ~= nil
end

local function clear_buf(ctx)
  NUM_LIVE.buf = ""
  ctx:set_property("num_live_buf", "")
end

local function handle(key, env)
  if key:release() then return 2 end
  local engine = env.engine
  local ctx = engine.context
  local before = ctx.input

  if before ~= "" and not is_ghost(before) then return 2 end

  local d = digit_of(key)
  if d == nil then
    local kc = key.keycode
    if is_ghost(before) and (kc == 0x20 or kc == 0x0d or kc == 0xff0d) then
      local ok, cand = pcall(function() return ctx:get_selected_candidate() end)
      if ok and cand ~= nil then
        engine:commit_text(cand.text)
        log("select " .. cand.text)
      end
      clear_buf(ctx)
      ctx:clear()
      return 1
    end
    if NUM_LIVE.buf ~= "" then
      clear_buf(ctx)
      ctx:clear()
      log("leave digit seq by keycode=" .. tostring(kc))
    end
    return 2
  end

  if ctx:get_option("ascii_mode") then
    clear_buf(ctx)
    return 2
  end

  local buf = NUM_LIVE.buf .. d
  engine:commit_text(d)
  local hits = D.query(buf)
  NUM_LIVE.buf = buf
  ctx:set_property("num_live_buf", buf)
  -- 未满三位：数字已直接上屏，不设 composition（无下划线、Enter 换行）。
  -- 满三位且命中：用等长零宽串触发候选窗，preedit 不可见；buf 靠 property 传给 translator。
  if #hits > 0 and #buf >= 3 then
    ctx.input = string.rep(ZW, #buf)
  else
    if is_ghost(ctx.input) then ctx:clear() end
  end
  log("digit=" .. d .. " buf=" .. buf .. " hits=" .. #hits)
  return 1
end

local function processor(key, env)
  local ok, res = pcall(handle, key, env)
  if ok and type(res) == "number" then return res end
  log("HANDLER ERR " .. tostring(res))
  return 2
end

return processor
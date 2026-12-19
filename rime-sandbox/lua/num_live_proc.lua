-- num_live_proc.lua  数字直接上屏 + 零宽 composition 承载「常用词」候选
local D = require("num_live_data")
local DEBUG = false
local LOG = nil
local ZW = "\226\128\139"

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

-- 纯数字残留不应进入拼字；数字路径的候选仅由 num_live_trans 提供。
local function is_digits(input)
  if input == "" then return false end
  return input:match("^%d+$") ~= nil
end

local function clear_buf(ctx)
  ctx:set_property("num_live_buf", "")
  ctx:set_property("num_live_pending", "")
  ctx:set_property("num_live_back", "")
end

local function handle(key, env)
  local engine = env.engine
  local ctx = engine.context
  local before = ctx.input
  local buf = ctx:get_property("num_live_buf") or ""
  local pending = ctx:get_property("num_live_pending") or ""
  local d = digit_of(key)
  if key:release() then
    if d ~= pending or pending == "" then
      -- 退格松开时若仍有 ≥3 位，重建零宽 composition 让常用词候选继续显示。
      if (key.keycode == 0xff08 or key.keycode == 0x08) and before == "" and (ctx:get_property("num_live_back") or "") == "1" then
        ctx:set_property("num_live_back", "")
        local b = ctx:get_property("num_live_buf") or ""
        if #b >= 3 and b:sub(1, 1) ~= "-" then ctx.input = string.rep(ZW, #b) return 1 end
      end
      return 2
    end
    ctx:set_property("num_live_pending", "")
    if before ~= "" or ctx:get_option("ascii_mode") or #buf < 3 then
      clear_buf(ctx)
      return 2
    end
    ctx.input = string.rep(ZW, #buf)
    return 1
  end
  if pending ~= "" then ctx:set_property("num_live_pending", "") end
  local ghost = is_ghost(before)
  if key:ctrl() or key:alt() or key:super() or key:shift() then
    if ghost then ctx:clear() end
    if buf ~= "" then clear_buf(ctx) end
    return 2
  end
  if before ~= "" and not ghost and not is_digits(before) then
    if buf ~= "" then clear_buf(ctx) end
    return 2
  end
  if is_digits(before) then ctx:clear() end
  if not d or ctx:get_option("ascii_mode") then
    local kc = key.keycode
    local select = ghost and (kc == 0x20 or kc == 0x0d or kc == 0xff0d or kc == 0xff8d)
    local cand = select and ctx:get_selected_candidate()
    local text = cand and cand.type == "num_live" and cand.text
    -- 候选已由翻译器去掉屏上已有前缀；键盘与鼠标提交相同余量。
    if ghost then ctx:clear() end
    if buf ~= "" or ghost then clear_buf(ctx) end
    if select then
      if text and text ~= "" then engine:commit_text(text) end
      return 1
    end
    -- 退格只删一位：屏上数字由应用删除，这里同步缩短缓冲，后续补位仍能命中常用词。
    if (kc == 0xff08 or kc == 0x08) and buf ~= "" and buf:sub(1, 1) ~= "-" then
      buf = buf:sub(1, -2)
      if buf ~= "" then
        ctx:set_property("num_live_buf", buf)
        ctx:set_property("num_live_back", "1")
      end
    end
    return 2
  end
  buf = buf .. d
  ctx:clear()
  engine:commit_text(d)
  -- 保留未命中的完整数字串，退格才能恢复；不截取尾数另行匹配。
  ctx:set_property("num_live_buf", buf)
  if #buf >= 3 and #D.common(buf) > 0 then ctx:set_property("num_live_pending", d) end
  return 1
end

local last_presentation = nil
local function publish_presentation(engine)
  local ctx = engine.context
  local ok, err = pcall(function()
    local id = tostring(engine.schema.schema_id or "")
    local state = id .. ":" .. (ctx:get_option("ascii_mode") and "ascii" or "text")
    ctx:set_property("wenshu_presentation", state)
    if state ~= last_presentation then
      local path = rime_api.get_user_data_dir() .. "/wenshu-input-state.txt"
      local f = io.open(path, "w")
      if f then f:write(state) f:close() last_presentation = state end
    end
  end)
  if not ok then log("PRESENTATION ERR " .. tostring(err)) end
end

local function processor(key, env)
  local ctx = env.engine.context
  publish_presentation(env.engine)
  local ok, res = pcall(handle, key, env)
  if ok and type(res) == "number" then return res end
  log("HANDLER ERR " .. tostring(res))
  return 2
end

return processor
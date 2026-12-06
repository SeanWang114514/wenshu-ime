--[[
nova_context.lua — GPT-2 只读取「当前句子」已上屏的文字作为左上下文。
位置：nova_bridge 之后、nova_lm_filter 之前。
原理：nova_lm_filter（debug 版）每次按键读取 context 属性 nova_lm_history，
      用它覆盖内部 history_，再 prepare()。所以这里只需写当前分句文本。
      "-" 是 C++ 约定的「空上下文」哨兵。

配置（rime_ice.custom.yaml 的 patch: 下）：
  nova_context/enabled: true
  nova_context/debug: false
  最大字数沿用 nova_lm/context（默认 30）。
]]
local M = {}

local APP = os.getenv("APPDATA") or os.getenv("HOME") or "."
local LOG_PATH = APP .. "/Wenshu/nova_context.log"
local LOG_MAX = 64 * 1024

local function cfg_bool(c, key, default)
  local ok, v = pcall(function() return c:get_bool("nova_context/" .. key) end)
  if not ok or v == nil then return default end
  return v
end

local function cfg_int(c, key, default)
  local ok, v = pcall(function() return c:get_int(key) end)
  if not ok or v == nil then return default end
  return v
end

local function utf8_chars(s)
  local out, i, n = {}, 1, #s
  while i <= n do
    local b = s:byte(i)
    local len = 1
    if b >= 0xF0 then len = 4 elseif b >= 0xE0 then len = 3 elseif b >= 0xC0 then len = 2 end
    if i + len - 1 > n then len = 1 end
    out[#out + 1] = s:sub(i, i + len - 1)
    i = i + len
  end
  return out
end

local function codepoint(ch)
  local b1, b2, b3, b4 = ch:byte(1, 4)
  if b1 < 0x80 then return b1 end
  if b1 < 0xE0 then return (b1 - 0xC0) * 64 + (b2 - 0x80) end
  if b1 < 0xF0 then return (b1 - 0xE0) * 4096 + (b2 - 0x80) * 64 + (b3 - 0x80) end
  return (b1 - 0xF0) * 262144 + (b2 - 0x80) * 4096 + (b3 - 0x80) * 64 + (b4 - 0x80)
end

-- 标点 / 空白（ASCII + 常用中文 + 全角）视为分句边界
local function is_delim(ch)
  local c = codepoint(ch)
  if c == 0x20 or c == 0x09 or c == 0x0A or c == 0x0D or c == 0x0B or c == 0x0C or c == 0x3000 then return true end
  if (c >= 0x21 and c <= 0x2F) or (c >= 0x3A and c <= 0x40)
     or (c >= 0x5B and c <= 0x60) or (c >= 0x7B and c <= 0x7E) then return true end
  if (c >= 0x00A1 and c <= 0x00BF) or (c >= 0x2010 and c <= 0x203B)
     or (c >= 0x3001 and c <= 0x303F) or (c >= 0xFE30 and c <= 0xFE4F)
     or (c >= 0xFF01 and c <= 0xFF0F) or (c >= 0xFF1A and c <= 0xFF20)
     or (c >= 0xFF3B and c <= 0xFF40) or (c >= 0xFF5B and c <= 0xFF65) then return true end
  return false
end

-- 从最新上屏记录往前扫，遇到第一个标点/空格就停；返回正序的当前分句
local function build_context(ctx, max_chars)
  local hist = ctx.commit_history
  if not hist then return "", 0 end
  local parts, total, stop = {}, 0, false
  local function feed(text)
    if stop or type(text) ~= "string" or text == "" then return end
    local chars = utf8_chars(text)
    for i = #chars, 1, -1 do
      local ch = chars[i]
      if is_delim(ch) then stop = true; return end
      parts[#parts + 1] = ch
      total = total + 1
      if total >= max_chars then stop = true; return end
    end
  end
  local walked = false
  pcall(function()
    for _, cr in ctx.commit_history:iter() do
      walked = true
      if cr.type ~= "thru" and cr.type ~= "raw" then feed(cr.text) end
      if stop then break end
    end
  end)
  if not walked then
    pcall(function()
      local cr = ctx.commit_history:back()
      if cr and cr.type ~= "thru" and cr.type ~= "raw" then feed(cr.text) end
    end)
  end
  local out = {}
  for i = #parts, 1, -1 do out[#out + 1] = parts[i] end
  return table.concat(out), total
end

local function log(line)
  local f = io.open(LOG_PATH, "a")
  if not f then return end
  if (f:seek("end") or 0) > LOG_MAX then f:close(); f = io.open(LOG_PATH, "w") end
  if f then f:write(os.date("%H:%M:%S"), "\t", line, "\n"); f:close() end
end

function M.func(input, env)
  local ctx = env.engine.context
  local enabled, debug_on, max_chars = true, false, 30
  pcall(function()
    local c = env.engine.schema.config
    if c then
      local v = c:get_bool("nova_context/enabled"); if v ~= nil then enabled = v end
      v = c:get_bool("nova_context/debug"); if v ~= nil then debug_on = v end
      v = c:get_int("nova_lm/context"); if v ~= nil and v > 0 then max_chars = v end
    end
  end)
  if enabled and ctx then
    local text, n = build_context(ctx, max_chars)
    ctx:set_property("nova_lm_history", text == "" and "-" or text)
    -- nova_lm_filter 读完会把 nova_lm_history 清空（见 nova_lm.cc:546），
    -- 后面的 lua filter 就看不到了；另存一份给 nova_weight 的 de 判断用。
    ctx:set_property("nova_context/text", text == "" and "-" or text)
    if debug_on then
      log(string.format("input=%s chars=%d context=%s", tostring(ctx.input), n, text))
    end
  end
  for cand in input:iter() do yield(cand) end
end

return M

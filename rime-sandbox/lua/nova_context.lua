--[[
nova_context.lua — 给 GPT-2 提供「当前片段 + 至少上一整句」的左上下文。
位置：nova_bridge 之后、prediction_capture / nova_lm_filter 之前。
原理：nova_lm_filter 在 nova_lm/debug: true 时读取 context 属性
      nova_lm_history，覆盖内部 history_ 后重建前缀缓存；"-" 表示空上下文。
      本文件同时把副本写到 nova_context/text，供水杉预测与 nova_weight 读取。

分句规则：
  * 句末标点（。！？!?；;… 及句末英文句点）和空白切分句子；
  * 逗号、顿号、冒号、引号等句内标点不截断；
  * 从最新上屏记录往前取，输出尾部最近两个句子片段：
    当前未完成片段 + 前一个完整句子（只有一段时输出该段）；
  * 受 nova_lm/context 字数预算限制，超出时只保留尾部。
  * type 为 thru / raw 的提交记录跳过，与旧实现一致。

配置（rime_ice.custom.yaml 的 patch: 下）：
  nova_context/enabled: true
  nova_context/debug: false
  nova_lm/context: 96        # 字数预算，默认 30
  nova_lm/debug: true        # C++ 读取 nova_lm_history 的必要开关
]]
local M = {}
local composition_context = require("composition_context")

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

local function is_space(c)
  return c == 0x20 or c == 0x09 or c == 0x0A or c == 0x0D
      or c == 0x0B or c == 0x0C or c == 0x3000
end

local function is_sentence_end(c)
  return c == 0x3002 or c == 0xFF01 or c == 0xFF1F or c == 0x0021 or c == 0x003F
      or c == 0xFF1B or c == 0x003B or c == 0x2026 or c == 0x002E
end

local function is_closer(c)
  return c == 0x201D or c == 0x2019 or c == 0x300D or c == 0x300F
      or c == 0xFF09 or c == 0x3011 or c == 0x300B or c == 0x3009
      or c == 0x0022 or c == 0x0027
      or c == 0x0029 or c == 0x005D or c == 0x007D or c == 0x00BB
end

-- 把一段尾部文字切成句子片段；句末标点/空白才切，句内标点保留。
local function split_sentences(chars)
  local segs, cur = {}, {}
  local function flush()
    if #cur == 0 then return end
    local text = table.concat(cur)
    if text:find("[^%s]") then segs[#segs + 1] = text end
    cur = {}
  end
  local i, n = 1, #chars
  while i <= n do
    local ch = chars[i]
    local c = codepoint(ch)
    cur[#cur + 1] = ch
    if is_space(c) then
      -- 纯空白不单独成段：避免「前句。 当前」丢掉前句。
      local text = table.concat(cur)
      if text:find("[^%s]") then flush() end
    elseif is_sentence_end(c) then
      local boundary = true
      if c == 0x002E then
        local nxt = (i < n) and codepoint(chars[i + 1]) or nil
        boundary = (not nxt) or is_space(nxt) or is_closer(nxt)
        if not boundary then
          -- 保留小数/域名内的点；点后面直接接中文时仍按句末处理。
          boundary = not ((nxt >= 0x30 and nxt <= 0x39)
                      or (nxt >= 0x41 and nxt <= 0x5A)
                      or (nxt >= 0x61 and nxt <= 0x7A))
        end
      end
      if boundary then
        -- 连续句末标点（…… / ?!）与后置引号/括号属于同一句。
        while i < n do
          local nxt = chars[i + 1]
          local nc = codepoint(nxt)
          if is_closer(nc) or (is_sentence_end(nc) and not is_space(nc)) then
            i = i + 1
            cur[#cur + 1] = nxt
          else
            break
          end
        end
        flush()
      end
    end
    i = i + 1
  end
  flush()
  return segs
end

local function tail_chars(chars, max_chars)
  if #chars <= max_chars then return table.concat(chars) end
  local out = {}
  for i = #chars - max_chars + 1, #chars do out[#out + 1] = chars[i] end
  return table.concat(out)
end

-- 从最新上屏记录往前扫到字数预算，再取最近两个句子片段（当前 + 上一整句）。
local function build_context(ctx, max_chars)
  local rev, total, stop = {}, 0, false
  local function feed(text)
    if stop or type(text) ~= "string" or text == "" then return end
    local chars = utf8_chars(text)
    for i = #chars, 1, -1 do
      if total >= max_chars then stop = true; return end
      rev[#rev + 1] = chars[i]
      total = total + 1
    end
  end
  local start = composition_context.range(ctx, ctx.input or "")
  feed(composition_context.selected_prefix(ctx, start))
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
  if total == 0 then return "", 0 end
  local chars = {}
  for i = total, 1, -1 do chars[#chars + 1] = rev[i] end
  local segs = split_sentences(chars)
  if #segs == 0 then return "", 0 end
  local from = math.max(1, #segs - 1)
  local joined = {}
  for i = from, #segs do joined[#joined + 1] = segs[i] end
  local out_chars = utf8_chars(table.concat(joined))
  local text = tail_chars(out_chars, max_chars)
  return text, #utf8_chars(text)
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

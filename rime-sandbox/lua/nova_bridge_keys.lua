-- nova_bridge_keys -- 词块树的块级按键（对齐 Nova 的 nova_tree_keys 里用得上的那部分）。
-- 树由 nova_bridge 写：每行一块 flags<TAB>from<TAB>to<TAB>codes<TAB>文字\x1f份额<TAB>备选…
--   Tab / Shift+Tab : 焦点在块之间循环（最后一块之后回到「没有焦点」）
--   有焦点时 1~9   : 选这一块的备选（1 号 = 第 1 个备选，本块现在的字不占号）
--   有焦点时 ↓ / ↑ : 换这一块的备选（循环，转一圈回到原来的字）
--   空格/回车/退格 : 取消焦点与本轮备选状态，键照常交给别家（空格上屏整句）
-- 选中写 nova_pins（`from:to:h:文字` 每行一条），nova_bridge 下一键把它盖到对应音节上，
-- 首候选 / 整句就变成用户挑的词；往后继续打字时 pin 跟着保留，改短或改中间自动作废。
-- 备选列表在第一次按键时抄一份存进 nova_cycle：换字之后树里「本块文字」已经变了，
-- 靠树找不回原来的词，得靠这份快照才能转回原文。
local M = {}

local function log(msg)
  local f = io.open((os.getenv("APPDATA") or ".") .. "/Wenshu/nova_lm/bridge.log", "a")
  if f then f:write(os.date("%H:%M:%S") .. "  KEYS " .. msg .. "\n") f:close() end
end

local TAB, ISO_LEFT_TAB = 0xff09, 0xfe20
local UP, DOWN = 0xff52, 0xff54
local SPACE, ESC, BACKSPACE, RETURN = 0x20, 0xff1b, 0xff08, 0xff0d

local function clen(s)
  local n = 0
  for _ in utf8.codes(s) do n = n + 1 end
  return n
end

-- 纯文本切分：不能用 gmatch 的模式（"%|" 之类的收尾写法会报 malformed pattern）
local function split(s)
  local out, at = {}, 1
  while true do
    local i = s:find("|", at, true)
    if not i then
      out[#out + 1] = s:sub(at)
      return out
    end
    out[#out + 1] = s:sub(at, i - 1)
    at = i + 1
  end
end

local function parse_tree(tree)
  local blocks = {}
  for line in tree:gmatch("[^\n]+") do
    local f = {}
    for v in line:gmatch("[^\t]+") do f[#f + 1] = v end
    if #f >= 5 then
      local block = {
        flags = f[1], from = tonumber(f[2]), to = tonumber(f[3]),
        text = (f[5]:gsub("\31.*", "")), alts = {},
      }
      for i = 6, #f do
        local t = f[i]:gsub("\31.*", "")
        if t ~= "" then block.alts[#block.alts + 1] = t end
      end
      blocks[#blocks + 1] = block
    end
  end
  return blocks
end

local function set_pin(ctx, from, to, text, orig)
  local out = {}
  for line in (ctx:get_property("nova_pins") or ""):gmatch("[^\n]+") do
    local a, b, kind, t = line:match("^(%d+):(%d+):([hs]):(.*)$")
    if a then
      a, b = tonumber(a), tonumber(b)
      if not (a < to and from < b) then
        out[#out + 1] = string.format("%d:%d:%s:%s", a, b, kind, t)
      end
    end
  end
  if text ~= orig then
    out[#out + 1] = string.format("%d:%d:h:%s", from, to, text)
  end
  ctx:set_property("nova_pins", #out > 0 and (table.concat(out, "\n") .. "\n") or "")
end

-- 列表：{ idx, input, key, 文字1, 文字2, ... }，文字1 = 这一块原来的字
local function load_cycle(ctx)
  local f = split(ctx:get_property("nova_cycle") or "")
  return f
end

local function save_cycle(ctx, idx, input, key, list)
  local f = { tostring(idx), input, key }
  for _, t in ipairs(list) do f[#f + 1] = t end
  ctx:set_property("nova_cycle", table.concat(f, "|"))
end

local function capture(ctx, block)
  local key = block.from .. ":" .. block.to
  local f = load_cycle(ctx)
  if f[2] == ctx.input and f[3] == key and #f > 3 then return f end
  local list, seen = { block.text }, { [block.text] = true }
  local want = clen(block.text)
  for _, alt in ipairs(block.alts) do
    if not seen[alt] and clen(alt) == want then
      seen[alt] = true
      list[#list + 1] = alt
    end
  end
  f = { "1", ctx.input, key }
  for _, t in ipairs(list) do f[#f + 1] = t end
  save_cycle(ctx, 1, ctx.input, key, list)
  return f
end

local function apply(ctx, block, f, index)
  local list = {}
  for i = 4, #f do list[#list + 1] = f[i] end
  if #list == 0 then return end
  index = math.min(math.max(1, index), #list)
  set_pin(ctx, block.from, block.to, list[index], list[1])
  save_cycle(ctx, index, f[2], f[3], list)
end

local function func(key, env)
  if key:release() or key:alt() or key:super() or key:ctrl() then return 2 end
  local ctx = env.engine.context
  if not ctx:is_composing() then return 2 end
  local code = key.keycode
  log(string.format("key=%s code=0x%x sel=%s composing=%s", tostring(key:repr()), code,
    tostring(ctx:get_property("nova_sel")), tostring(ctx:is_composing())))
  local tree = ctx:get_property("nova_tree") or ""
  local blocks = (tree ~= "") and parse_tree(tree) or {}
  local sel = tonumber(ctx:get_property("nova_sel") or "") or 0
  if sel > #blocks then sel = 0 ctx:set_property("nova_sel", "") end

  if code == TAB or code == ISO_LEFT_TAB then
    if #blocks == 0 then return 2 end
    if key:shift() or code == ISO_LEFT_TAB then sel = sel - 1 else sel = sel + 1 end
    if sel > #blocks then sel = 0 elseif sel < 0 then sel = #blocks end
    ctx:set_property("nova_sel", sel > 0 and tostring(sel) or "")
    ctx:set_property("nova_cycle", "")
    ctx:refresh_non_confirmed_composition()
    return 1
  end

  -- 没有焦点：这些键照常交给别家（空格上屏整句、退格删字母）
  if sel == 0 then
    if code == SPACE or code == ESC or code == BACKSPACE or code == RETURN then
      ctx:set_property("nova_cycle", "")
    end
    return 2
  end

  local block = blocks[sel]
  if not block then return 2 end

  -- 退格 = 撤掉这一块的选择，回到引擎+GPT-2 原来的切法
  if code == BACKSPACE then
    set_pin(ctx, block.from, block.to, block.text, block.text)
    ctx:set_property("nova_cycle", "")
    ctx:refresh_non_confirmed_composition()
    return 1
  end

  -- 回车/空格/ESC = 退出焦点（再按一次才是真正的上屏 / 取消，避免误上屏成半句）
  if code == SPACE or code == ESC or code == RETURN then
    ctx:set_property("nova_sel", "")
    ctx:set_property("nova_cycle", "")
    ctx:refresh_non_confirmed_composition()
    return 1
  end

  if code == UP or code == DOWN then
    local f = capture(ctx, block)
    local count = #f - 3
    if count < 2 then return 2 end
    local n = tonumber(f[1]) or 1
    local idx = (code == DOWN) and (n % count) + 1 or ((n - 2) % count) + 1
    apply(ctx, block, f, idx)
    ctx:refresh_non_confirmed_composition()
    return 1
  end

  -- 数字 = 面板上第 n 项：1 是这一块当前的字（等于不换），2.. 才是备选
  if code >= 0x31 and code <= 0x39 then
    local ok, err = pcall(function()
      local f = capture(ctx, block)
      apply(ctx, block, f, code - 0x30)
      log(string.format("digit=%d sel=%d range=%d:%d n=%d pins=%q",
        code - 0x30, sel, block.from, block.to, #f,
        (ctx:get_property("nova_pins") or "")))
    end)
    if not ok then log("ERROR " .. tostring(err)) end
    ctx:refresh_non_confirmed_composition()
    return 1
  end
  return 2
end

function M.init(env)
  env.engine.context.update_notifier:connect(function(c)
    if not c:is_composing() then
      c:set_property("nova_sel", "")
      c:set_property("nova_cycle", "")
    end
  end)
end

return { init = M.init, func = func }

-- num_live_proc.lua  数字直接上屏 + 零宽 composition 承载「常用词」候选
-- 逻辑：按数字键 → 立刻 commit 到应用；若这个数字串命中某个常用词编码前缀，
--       把 composition 输入设成 N 个零宽空格（N=已键入位数，使每次输入都变化、触发重译），
--       零宽字无宽度 → 应用里看不到 preedit，拼音输入也不受影响。
-- 退出：任意非数字键（空格/回车除外，留给选词）立刻清空并正常处理该键。
local D = require("num_live_data")
local DEBUG = false   -- 排障时改成 true，日志写到 用户目录/num-live.log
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
  if kc >= 0x31 and kc <= 0x39 then return string.char(kc) end          -- 主键盘 1..9
  if kc >= 0xffb1 and kc <= 0xffb9 then return string.char(kc - 0xffb0) end -- 小键盘 1..9
  if kc == 0x30 or kc == 0xffb0 then return "0" end                     -- 主键盘 0 / 小键盘 0
  return nil
end

local function is_ghost(input)
  if input == "" then return false end
  return input:match("^[\226\128\139]+$") ~= nil
end

local function handle(key, env)
  if key:release() then return 2 end
  local engine = env.engine
  local ctx = engine.context
  local before = ctx.input

  if before ~= "" and not is_ghost(before) then return 2 end     -- 正在打拼音，不抢键

  local d = digit_of(key)
  if d == nil then
    if is_ghost(before) then
      local kc = key.keycode
      if kc == 0x20 or kc == 0x0d or kc == 0xff0d then
        -- 空格 / 回车：直接把高亮候选（首候选）上屏
        local ok, cand = pcall(function() return ctx:get_selected_candidate() end)
        if ok and cand ~= nil then
          engine:commit_text(cand.text)
          log("select " .. cand.text)
        end
        NUM_LIVE.buf = ""
        ctx:clear()
        return 1
      end
      NUM_LIVE.buf = ""
      ctx:clear()
      log("leave ghost by keycode=" .. tostring(key.keycode))
    end
    return 2
  end

  if before == "" then NUM_LIVE.buf = "" end                     -- 新的一串数字
  if ctx:get_option("ascii_mode") then
    NUM_LIVE.buf = ""
    return 2                                                     -- 英文模式：数字照常，不弹常用词
  end

  local buf = NUM_LIVE.buf .. d
  engine:commit_text(d)                                           -- 数字直接上屏
  local hits = D.query(buf)
  NUM_LIVE.buf = buf
  -- 用户要求：未满三位不显示 composition 下划线，数字直接上屏；
  -- 满三位且仍命中常用词才弹候选，此后回车上屏候选。
  if #hits > 0 and #buf >= 3 then
    ctx.input = string.rep(ZW, #buf)                              -- 零宽 composition，触发候选窗
  else
    if is_ghost(ctx.input) then ctx:clear() end                    -- 没有命中：不保留空窗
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

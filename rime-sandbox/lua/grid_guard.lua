-- grid_guard.lua —— 候选网格的最后一道闸门（排在 engine/filters 的最后）
-- 定位：menu_filter 已经按「收起 9 / 展开 36」切好页，本滤镜**不是主防线**，
--       只兜住 menu_filter 之后还有人往队列里追加候选的情况（nova_bridge /
--       nova_probe / 其它插件）。
--   为什么必须兜：候选窗的排版是「按个数换行」（WeaselUI/HorizontalLayout.cpp：
--   grid_multi_row = !static_menu && candidates_count > kGridCols），
--   多出来的第 10 个会掉到第二行、而且没有序号。
-- 放行规则（与上游 menu_filter.lua:130-133 的判据保持一致）：
--   1) v 功能菜单（v / vclip / vfav / vset / vpick / numfav…）各有 4 / 16 / 6 / 45
--      的固定排版，整表放行；
--   2) ascii / 英文态靠引擎原生翻页（menu/page_size），整表放行 ——
--      否则候选被砍成前 N 条，menu 里根本没有后面的条目，翻页也翻不回来；
--   3) core.grid_limit 取不到（vmenu_core 改签名 / 加载失败）时整表放行：
--      宁可多一个候选，也不能把候选数错误地钉死在一个魔法数字上。

local core = require("vmenu_core")

local M = {}

function M.func(input, env)
  if not input then return end
  local ctx = env.engine.context
  local code = ctx.input or ""

  -- 1) v 功能菜单：整表放行
  if code ~= "" and core.is_v_code(code) then
    for cand in input:iter() do yield(cand) end
    return
  end

  -- 2) ascii / 英文态：整表放行，交给引擎翻页
  local ok_a, ascii = pcall(function() return ctx:get_option("ascii_mode") end)
  if ok_a and ascii then
    for cand in input:iter() do yield(cand) end
    return
  end

  -- 3) 网格槽位：core.grid_limit 是唯一权威（普通打字：收起 9 / 展开 36）
  local ok, v = pcall(core.grid_limit, ctx, code)
  if not ok or type(v) ~= "number" or v <= 0 then
    core.debug_log(("[guard] grid_limit 不可用(%s)，整表放行"):format(tostring(v)))
    for cand in input:iter() do yield(cand) end
    return
  end
  local lim = v

  -- 只截断，不去重：文字相同、注释不同的候选（多音字 / 多词库同词）不能丢。
  local out = 0
  local cut = false
  for cand in input:iter() do
    if out >= lim then
      cut = true
      break
    end
    out = out + 1
    yield(cand)
  end
  if cut then
    core.debug_log(("[guard] code=%s 裁到 %d 条（后面仍有候选，已丢弃）"):format(code, lim))
  end
end

return M

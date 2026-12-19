-- num_live_data.lua  数字编码 → 常用词（不含数字转文字/谐音）+ 自动格式候选
--
-- 静态词条来源（依次合并，只收「编码全是数字」的条目）：
--   1) custom_phrase.txt               rime 自定义短语（常用词）
--   2) cn_dicts/favorites.dict.yaml    rime 收藏词条（常用词）
--   3) vmenu_core.read_fav()           v 菜单「常用语」收藏（常用词）
--   num_phrase.txt                     数字转文字/谐音表，已停用（用户要求去除）
-- 自动格式（中文数字/人民币大写/日期）保留在 M.formats()，但默认不再弹窗：
-- 数字候选只走 M.common()，即「常用词编码前 3 位命中」才出候选。
local M = { entries = {} }
local DEBUG = false   -- 性能：数字词条只在初始化时装载，逐键日志没有价值
local LOG = nil

local function log(s)
  if not DEBUG then return end
  if not LOG then LOG = rime_api.get_user_data_dir() .. "/num-live.log" end
  local f = io.open(LOG, "a")
  if f then f:write(os.date("%H:%M:%S") .. " " .. tostring(s) .. "\n") f:close() end
end

local function add(code, text, weight)
  if code == nil or text == nil then return end
  code = code:gsub("^%s+", ""):gsub("%s+$", "")
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  if code == "" or text == "" then return end
  if not code:match("^%d+$") then return end
  if #code < 2 then return end          -- 1 位编码噪音太大，直接丢弃
  for i = 1, #M.entries do
    local e = M.entries[i]
    if e.code == code and e.text == text then return end
  end
  M.entries[#M.entries + 1] = { code = code, text = text, w = tonumber(weight) or 0 }
end

local function load_tsv(path)
  local f = io.open(path, "r")
  if not f then return 0 end
  local n = 0
  for line in f:lines() do
    if line ~= "" and not line:match("^%s*#") and not line:match("^%-%-%-") and not line:match("^%.%.%.") then
      local cols = {}
      for c in (line .. "\t"):gmatch("(.-)\t") do cols[#cols + 1] = c end
      if #cols >= 2 then
        local before = #M.entries
        add(cols[2], cols[1], cols[3])
        if #M.entries > before then n = n + 1 end
      end
    end
  end
  f:close()
  return n
end

function M.load()
  M.entries = {}
  local dir = rime_api.get_user_data_dir()
  local a = 0  -- 已停用：num_phrase.txt 是数字转文字/谐音表，只保留用户常用词
  local b = load_tsv(dir .. "/custom_phrase.txt")
  local c = load_tsv(dir .. "/cn_dicts/favorites.dict.yaml")
  local d = 0
  local ok, favs = pcall(function() return require("vmenu_core").read_fav() end)
  if ok and type(favs) == "table" then
    for i = 1, #favs do
      local it = favs[i] or {}
      if type(it.key) == "string" and type(it.word) == "string" then
        local before = #M.entries
        add(it.key, it.word, 100000)
        if #M.entries > before then d = d + 1 end
      end
    end
  end
  log("loaded mine=" .. a .. " custom=" .. b .. " fav=" .. c .. " vmenu=" .. d .. " total=" .. #M.entries)
end

-- ===== 中文数字 =====
local DIGS = { "零", "一", "二", "三", "四", "五", "六", "七", "八", "九" }
local UNIT4 = { "", "十", "百", "千" }

local function cn4(g)          -- g: 1~4 位数字串（可含前导 0）
  local res, zero = "", false
  local n = #g
  for i = 1, n do
    local d = tonumber(g:sub(i, i))
    local pos = n - i
    if d == 0 then
      zero = true
    else
      if zero and res ~= "" then res = res .. "零" end
      zero = false
      res = res .. DIGS[d + 1] .. UNIT4[pos + 1]
    end
  end
  return res
end

local function cn_int(numstr)   -- 数值读法，最多 12 位
  local s = numstr:gsub("^0+", "")
  if s == "" then return "零" end
  if #s > 12 then return nil end
  local groups = {}
  local i = #s
  while i >= 1 do
    local st = math.max(1, i - 3)
    groups[#groups + 1] = s:sub(st, i)   -- groups[1] 是最低位
    i = st - 1
  end
  local big = { "", "万", "亿" }
  local out = ""
  for gi = #groups, 1, -1 do
    local g = groups[gi]
    local seg = ""
    if tonumber(g) ~= 0 then seg = cn4(g) end
    if seg ~= "" then
      if g:sub(1, 1) == "0" and out ~= "" and out:sub(-1) ~= "零" then out = out .. "零" end
      out = out .. seg .. (big[gi] or "")
    else
      if out ~= "" and out:sub(-1) ~= "零" then out = out .. "零" end
    end
  end
  out = out:gsub("零+$", "")
  out = out:gsub("^一十", "十")
  return out
end

local function cn_digit(s)      -- 逐位读
  local out = {}
  for i = 1, #s do out[#out + 1] = DIGS[tonumber(s:sub(i, i)) + 1] end
  return table.concat(out)
end

-- ===== 人民币大写 =====
local UPMAP = {
  ["零"] = "零", ["一"] = "壹", ["二"] = "贰", ["三"] = "叁", ["四"] = "肆",
  ["五"] = "伍", ["六"] = "陆", ["七"] = "柒", ["八"] = "捌", ["九"] = "玖",
  ["十"] = "拾", ["百"] = "佰", ["千"] = "仟", ["万"] = "万", ["亿"] = "亿",
}

local function rmb(s)
  local int = s:gsub("^0+", "")
  if int == "" or #int > 12 then return nil end
  local c = cn_int(int)
  if not c then return nil end
  -- 逐字替换：直接对多字节字符做字节精确 gsub，不用按字节切分（避免切坏 UTF-8）
  local order = { "一", "二", "三", "四", "五", "六", "七", "八", "九", "十", "百", "千" }
  local out = c
  for i = 1, #order do
    local k = order[i]
    out = out:gsub(k, UPMAP[k])
  end
  return out .. "元整"
end

-- ===== 8 位日期 =====
local function date8(s)
  if #s ~= 8 then return nil end
  local y = tonumber(s:sub(1, 4))
  if not y or (y < 1900 or y > 2099) then return nil end
  local mo, dy = tonumber(s:sub(5, 6)), tonumber(s:sub(7, 8))
  if not mo or not dy or mo < 1 or mo > 12 or dy < 1 or dy > 31 then return nil end
  return y .. "年" .. mo .. "月" .. dy .. "日"
end

-- 自动格式候选（顺序即优先级）
function M.formats(buf)
  local out, seen = {}, {}
  local function push(text, tag)
    if text and text ~= "" and not seen[text] then
      seen[text] = true
      out[#out + 1] = { text = text, code = buf, w = 0, kind = tag }
    end
  end
  if #buf < 2 then return out end
  -- 8 位日期（19xx/20xx + 合法月日）：只给日期，避免「二千零二十六万零一百零一」这种噪音
  local d = date8(buf)
  if d then push(d, "date") return out end
  -- 9 位以上（手机号、订单号等）：只给逐位读，不出现数值读法/大写
  if #buf >= 9 then push(cn_digit(buf), "digit") return out end
  -- 5~8 位：逐位读 + 数值读法 + 人民币大写
  if #buf >= 5 then
    push(cn_digit(buf), "digit")
    push(cn_int(buf), "cn")
    push(rmb(buf), "rmb")
    return out
  end
  -- 2~4 位：数值读法 + 人民币大写（如 520 伍佰贰拾元整）
  push(cn_int(buf), "cn")
  push(rmb(buf), "rmb")
  return out
end

-- 只返回「常用词/谐音」静态候选，不含中文数字、人民币大写、日期等自动格式。
-- 只有输入达到某个常用词编码的前 3 位才出候选；否则数字阶段完全不弹候选窗。
function M.common(buf)
  local out, seen = {}, {}
  if buf == nil or #buf < 3 then return out end
  local exact, prefix = {}, {}
  for _, e in ipairs(M.entries) do
    if e.code == buf then exact[#exact + 1] = e
    elseif e.code:sub(1, #buf) == buf then prefix[#prefix + 1] = e end
  end
  table.sort(exact, function(x, y)
    if x.w == y.w then return x.text < y.text end
    return x.w > y.w
  end)
  table.sort(prefix, function(x, y)
    if #x.code == #y.code then
      if x.w == y.w then return x.text < y.text end
      return x.w > y.w
    end
    return #x.code < #y.code
  end)
  local function push(e)
    if not seen[e.text] then
      seen[e.text] = true
      out[#out + 1] = e
    end
  end
  for _, e in ipairs(exact) do push(e) end
  for _, e in ipairs(prefix) do push(e) end
  return out
end

-- 前缀匹配：完全同码最优先（按权重），其次自动格式，再次前缀谐音（需 ≥3 位）
function M.query(buf)
  local out, seen = {}, {}
  if buf == nil or buf == "" then return out end
  local function push(e)
    if not seen[e.text] then
      seen[e.text] = true
      out[#out + 1] = e
    end
  end
  local exact, prefix = {}, {}
  for _, e in ipairs(M.entries) do
    if e.code == buf then exact[#exact + 1] = e
    elseif #buf >= 3 and e.code:sub(1, #buf) == buf then prefix[#prefix + 1] = e end
  end
  table.sort(exact, function(x, y)
    if x.w == y.w then return x.text < y.text end
    return x.w > y.w
  end)
  table.sort(prefix, function(x, y)
    if #x.code == #y.code then
      if x.w == y.w then return x.text < y.text end
      return x.w > y.w
    end
    return #x.code < #y.code
  end)
  for _, e in ipairs(exact) do push(e) end
  for _, e in ipairs(M.formats(buf)) do push(e) end
  for _, e in ipairs(prefix) do push(e) end
  return out
end

return M

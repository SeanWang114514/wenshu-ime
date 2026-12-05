-- num_live_data.lua  数字编码常用词数据（processor 与 translator 共用）
-- 数字转文字/谐音表 num_phrase.txt 已停用：只保留用户常用词
--
-- 只收「编码全是数字」的条目，来源依次合并：
--   1) custom_phrase.txt               rime 自定义短语（常用词）
--   2) cn_dicts/favorites.dict.yaml    rime 收藏词条（常用词）
--   3) vmenu_core.read_fav()           v 菜单「常用语」收藏（常用词）
--   num_phrase.txt                     数字转文字/谐音表，已停用（用户要求去除）
local M = { entries = {} }
local DEBUG = false   -- 排障时改成 true，日志写到 用户目录/num-live.log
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
      if #cols >= 2 then add(cols[2], cols[1], cols[3]) n = n + 1 end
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

-- 前缀匹配：候选编码以 buf 开头。排序：编码越短越优先（越接近确定），同长度按权重降序
function M.query(buf)
  local out = {}
  if buf == nil or buf == "" then return out end
  for _, e in ipairs(M.entries) do
    if e.code:sub(1, #buf) == buf then out[#out + 1] = e end
  end
  table.sort(out, function(x, y)
    if #x.code == #y.code then
      if x.w == y.w then return x.text < y.text end
      return x.w > y.w
    end
    return #x.code < #y.code
  end)
  return out
end

return M

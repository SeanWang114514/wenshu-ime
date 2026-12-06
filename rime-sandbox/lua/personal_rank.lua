-- personal_rank —— 个人选择历史个性化排序（借鉴微信输入法 user_dict / association_personal_model）
--
-- 用户诉求（m01526）：逆向分析其他知名输入法、吸收优点。
-- 微信输入法的个性化核心（见 werev-publish/report/微信输入法逆向分析报告.md
-- §3.5「词典体系 user_dict_v2 / association_personal_model」、§3.5「searchers_v2
-- PredictedWordSearcher」）：同一个拼音下，你**实际选过的那个词**会被记住，下次
-- 输入同一串拼音时它自动往前提。雾凇原生的 translator/enable_user_dict 只把词条
-- 整体加权，做不到「同拼音候选内部按个人习惯重排」——这正是本滤镜补齐的能力。
--
-- 机制（全 Lua、本地、零网络、零子进程、打字路径零磁盘 IO）：
--   1) 上屏学习：通过 context.commit_notifier 监听上屏，记录
--        (规范化后的拼音串, 上屏文本) -> 最近一次选择的时间序号
--      只用 Rime 内建 UserDb(builtin: "personal_rank") 存储；键 = 拼音 + "\t" + 文本，
--      value = 递增计数（越大 = 越近 / 越常用）。不读盘、不写自定义文件。
--   2) 重排：本滤镜在候选流里，当输入是纯拼音时，把命中「记住的 (拼音,词)」的候选
--      按历史权重稳定提前；未命中的保持引擎原顺序；不删任何候选、不改 quality，
--      因此拼音/词库/其它滤镜行为完全不变。
--   3) 安全：全链 pcall 兜底，任何异常一律原样放行；init 阶段才 open 数据库。
--
-- 挂载：engine/filters 里放在 fuzzy_filter 之后、phrase_first 之前 ——
--   先让 fuzzy 把拼音还原，再让「个人习惯」在「词组优先」之前生效，这样最符合
--   「你选过的词优先」的直觉；predict/pin 仍可在其后压到第 1 位。
local M = {}

local DB_NAME = "personal_rank"

-- 只要这些字符（规范化后拼音）：a-z 与分隔（空格/撇号）
local function norm_code(s)
  if type(s) ~= "string" then return "" end
  return (s:gsub("[%s']", "")):lower()
end

local function is_pure_pinyin(raw)
  return type(raw) == "string" and raw ~= "" and raw:match("^[a-z][a-z' ]*$") ~= nil
end

local function open_db(env)
  local ok, db = pcall(function()
    local class = nil
    if type(UserDb) == "function" then class = "userdb" end
    local d = UserDb(DB_NAME, class or "userdb")
    if not d then return nil end
    if not d.loaded then
      local ok2 = pcall(function() d:open() end)
      if not ok2 then return nil end
    end
    return d
  end)
  if ok and db then return db end
  return nil
end

function M.init(env)
  env.db = open_db(env)
  env.seq = 0
  env.cache_code = nil
  env.cache_map = nil

  -- 上屏学习：记录 (拼音, 上屏文本) 的最近一次序号
  local function learn(ctx)
    pcall(function()
      if not env.db then return end
      local input = ctx.input
      if not is_pure_pinyin(input) then return end
      local text = ctx:get_commit_text()
      if type(text) ~= "string" or text == "" then return end
      -- 只学习中文词条（含至少一个 CJK），英文/符号由其自身 translat 处理
      local has_cjk = false
      for p in utf8.codes(text) do
        local cp = utf8.codepoint(text, p)
        if (cp >= 0x4E00 and cp <= 0x9FFF) or (cp >= 0x3400 and cp <= 0x4DBF) then
          has_cjk = true; break
        end
      end
      if not has_cjk then return end
      local code = norm_code(input)
      if code == "" then return end
      local key = code .. "\t" .. text
      env.seq = env.seq + 1
      local old = nil
      local okf, v = pcall(function() return env.db:fetch(key) end)
      if okf and type(v) == "string" then old = tonumber(v) end
      local nv = (old or 0) + 1
      pcall(function() env.db:update(key, tostring(nv)) end)
      -- 使当前 code 的缓存失效，下次重排重新查
      if env.cache_code == code then env.cache_code = nil; env.cache_map = nil end
    end)
  end
  pcall(function() env.commit_conn = env.engine.context.commit_notifier:connect(learn) end)
end

function M.fini(env)
  pcall(function() if env.commit_conn then env.commit_conn:disconnect() end end)
  pcall(function() if env.db then env.db:close() end end)
end

-- 查询某个拼音下「个人选择历史」里各候选的权重：返回 map[text] = 次数
local function history_for(env, code)
  if env.cache_code == code and env.cache_map then return env.cache_map end
  local map = {}
  if env.db then
    pcall(function()
      local acc = env.db:query(code .. "\t")
      if acc then
        for k, v in acc:iter() do
          local c, t = tostring(k):match("^(.-)\t(.*)$")
          if c == code then
            map[t] = tonumber(v) or 0
          end
        end
      end
    end)
  end
  env.cache_code = code
  env.cache_map = map
  return map
end

function M.func(input, env)
  local raw = env.engine.context.input or ""
  -- 非纯拼音、v 模式、部件反查一律原样放行
  if not is_pure_pinyin(raw) then
    for cand in input:iter() do yield(cand) end
    return
  end
  local code = norm_code(raw)
  if code == "" then
    for cand in input:iter() do yield(cand) end
    return
  end
  local hist = history_for(env, code)
  if next(hist) == nil then
    for cand in input:iter() do yield(cand) end
    return
  end

  -- 缓冲一个有限窗口，按历史权重稳定分层
  local LIMIT = 100
  local it, state, ctrl = input:iter()
  local function next_cand()
    local c = it(state, ctrl)
    ctrl = c
    return c
  end
  local head = {}
  while #head < LIMIT do
    local c = next_cand()
    if c == nil then break end
    head[#head + 1] = c
  end

  local hit, rest = {}, {}
  for i = 1, #head do
    local c = head[i]
    local w = hist[c.text]
    if w and w > 0 then
      hit[#hit + 1] = { cand = c, w = w, i = i }
    else
      rest[#rest + 1] = c
    end
  end
  if #hit == 0 then
    for i = 1, #head do yield(head[i]) end
    for c in next_cand do yield(c) end
    return
  end
  -- 历史命中的候选：权重降序；同权重保持原相对顺序（稳定）
  table.sort(hit, function(a, b)
    if a.w ~= b.w then return a.w > b.w end
    return a.i < b.i
  end)
  for i = 1, #hit do yield(hit[i].cand) end
  for i = 1, #rest do yield(rest[i]) end
  for c in next_cand do yield(c) end
end

return M

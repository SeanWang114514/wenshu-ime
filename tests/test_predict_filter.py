"""Exercise prediction in the Lua runtime exported by rime.dll."""
import ctypes as c
from pathlib import Path
import sys


source = (Path(sys.argv[2]) if len(sys.argv) > 2 else
          Path(__file__).resolve().parents[1] / 'rime-sandbox/lua/predict_filter.lua')
lua = c.CDLL(str(Path(sys.argv[1]).resolve()))


def bind(name, result, *args):
    fn = getattr(lua, name)
    fn.restype, fn.argtypes = result, args
    return fn


state = bind('luaL_newstate', c.c_void_p)()
assert state
try:
    bind('luaL_openlibs', None, c.c_void_p)(state)
    program = b'local predict = (function()\n' + source.read_bytes() + b'\nend)()\n' + r'''
local left, unrelated = utf8.char(0x592a), utf8.char(0x6728)
local older, weak = utf8.char(0x6C34), utf8.char(0x706B)
local first, promoted = utf8.char(0x5B89), utf8.char(0x897F)
local lake = utf8.char(0x6E56)
local bodies = {
  '100\t' .. promoted .. '=30',
  '100\t' .. promoted .. '=30',
  '100\t' .. first .. '=40',
  '100\t' .. promoted .. '=1',
  '100\t' .. lake .. '=90',
}
local chars = {left, unrelated, older, weak, promoted}
local prefix = 'RIMEBI1 5\n'
local function index(ch, offset, body)
  return ('%s\t%010d\t%06d\n'):format(ch, offset, #body)
end
local rows = {}
for i = 1, #chars do rows[i] = index(chars[i], 0, bodies[i]) end
local offset = #prefix
for _, row in ipairs(rows) do offset = offset + #row end
for i = 1, #chars do
  rows[i] = index(chars[i], offset, bodies[i])
  offset = offset + #bodies[i] + 1
end
local model = prefix .. table.concat(rows) .. table.concat(bodies, '\n')
rime_api = {get_user_data_dir = function() return 'fixture' end}
local phrase_model = '文枢\t输入法\t0.08\n'
local open = io.open
io.open = function(path, mode)
  assert(mode == 'rb')
  if path == 'fixture/predict-bigram.txt' then
    return {read = function() return model end, close = function() end}
  end
  assert(path == 'fixture/predict-phrases.txt')
  return {read = function() return phrase_model end, close = function() end}
end
predict.init({})
io.open = open

local function check(code, preedit, history, expected, ascii, kind, span)
  local context = {input = code, get_preedit = function() return {text = preedit} end,
    get_option = function() return ascii end,
    commit_history = {back = function() return {text = history, type = kind or 'phrase'} end}}
  span = span or {0, #code, 0, #code}
  local candidates = {
    {text = first, quality = 10, start = span[1], _end = span[2]},
    {text = promoted, quality = 5, start = span[3], _end = span[4]},
  }
  local pos, result = 0, {}
  local function step() pos = pos + 1; return candidates[pos] end
  yield = function(candidate) result[#result + 1] = candidate.text end
  predict.func({iter = function() return step end}, {engine = {context = context}})
  assert(#result == 2 and result[1] == expected and result[1] ~= result[2], code .. ' / ' .. preedit)
  assert(candidates[1].quality == 10 and candidates[2].quality == 5,
    'prediction rewrote candidate quality')
end

local function check_history(records, first_text, second_text, expected)
  local candidates = {
    {text = first_text, quality = 10, start = 0, _end = 4},
    {text = second_text, quality = 5, start = 0, _end = 4},
  }
  local context = {
    input = 'xian',
    get_preedit = function() return {text = 'xi an'} end,
    get_option = function() return false end,
    commit_history = {iter = function()
      local i = 0
      return function()
        i = i + 1
        if records[i] then return i, records[i] end
      end
    end},
  }
  local pos, result = 0, {}
  local function step() pos = pos + 1; return candidates[pos] end
  yield = function(candidate) result[#result + 1] = candidate.text end
  predict.func({iter = function() return step end}, {engine = {context = context}})
  assert(result[1] == expected, 'history prediction expected ' .. expected .. ', got ' .. tostring(result[1]))
  assert(candidates[1].quality == 10 and candidates[2].quality == 5, 'history score rewrote quality')
end

check('xian', 'xi an', left, promoted)
check('xian', 'xi an', left, first, false, nil, {0, 4, 0, 2})
check('xian', 'xi an', left, first, false, nil, {0, 4, 2, 4})
check('xian', 'xi an', left, promoted, false, nil, {2, 4, 2, 4})
check("xi'an", "xi ' an", left, promoted)
check("xi'an", left .. " xi ' an", unrelated, promoted)
check('xian', left .. ' xi an', unrelated, promoted)
check("xi'an", left .. '。xi an', left, first)
check("xi'an", "xi'an", left, first, true)
check("uri'yue", "ri'yue", left, first)
check("xi''an", "xi''an", left, first)
check("xi'", "xi'", left, first)
check("xi'an", "xi'an", left, first, false, 'raw')

local function check_stream(count, passes_threshold)
  local candidates, result = {}, {}
  for i = 1, count do
    candidates[i] = {text = 'candidate' .. i, start = 0, _end = 4, index = i}
  end
  if passes_threshold then candidates[2].text = promoted end
  local acquired, exhausted = false, false
  local function iter()
    assert(not acquired, 'candidate stream acquired twice')
    acquired = true
    return function(state, previous)
      assert(not exhausted, 'read after exhaustion')
      local candidate = state[previous and previous.index + 1 or 1]
      exhausted = candidate == nil
      return candidate
    end, candidates
  end
  yield = function(candidate) result[#result + 1] = candidate end
  local context = {input = 'xian', get_preedit = function() return {text = 'xi an'} end,
    get_option = function() return false end,
    commit_history = {back = function() return {text = left, type = 'phrase'} end}}
  predict.func({iter = iter}, {engine = {context = context}})
  assert(#result == count and exhausted, 'candidate stream truncated')
  for i = 1, count do
    local expected = passes_threshold and i <= 2 and 3 - i or i
    assert(result[i] == candidates[expected], 'candidate lost, repeated, or out of order')
  end
end

check_stream(105, true)
check_stream(105, false)
check_stream(2, true)
check_stream(0, false)
local hist = function(text) return {text = text, type = 'phrase'} end
-- Newest block gets the larger weight; older context remains available.
check_history({hist(left), hist(older)}, first, promoted, promoted)
-- If the newest context is weak, an older strong context can surface a better candidate.
check_history({hist(weak), hist(older)}, promoted, first, first)
-- A coherent complete word can outrank its single-character prefix candidate.
check_history({hist(left)}, promoted, promoted .. lake, promoted .. lake)
-- Full-block phrase hints can recover the requested rare pair even when the char bigram is unseen.
check_history({hist('文枢')}, first, '输入法', '输入法')

-- 上文胜出候选要发布到 ctx 属性（predict_context/winner），链尾 nova_weight 靠它
-- 在单音节时保住「读上文」的结论；没有上文胜出时必须清空，不能把上一键的结论留下来。
local absent = utf8.char(0x5B57)  -- 字：模型里没有这个字的 bucket
local function check_publish(store, history, expected)
  local context = {
    input = 'xian',
    get_preedit = function() return {text = 'xi an'} end,
    get_option = function() return false end,
    commit_history = {back = function() return {text = history, type = 'phrase'} end},
    get_property = function(_, k) return store[k] or '' end,
    set_property = function(_, k, v) store[k] = v end,
  }
  local candidates = {
    {text = first, quality = 10, start = 0, _end = 4},
    {text = promoted, quality = 5, start = 0, _end = 4},
  }
  local pos = 0
  local function step() pos = pos + 1; return candidates[pos] end
  yield = function() end
  predict.func({iter = function() return step end}, {engine = {context = context}})
  local got = store['predict_context/winner'] or ''
  assert(got == expected,
    'predict_context/winner expected [' .. expected .. '], got [' .. got .. ']')
end
local store = {}
check_publish(store, left, promoted)  -- 太 → 西 被顶到第一
assert(store['predict_context/score'] ~= nil and store['predict_context/score'] ~= '',
  'predict_context/score must accompany the winner')
check_publish(store, absent, '')      -- 没有上文胜出：清空，不残留
assert(store['predict_context/score'] == '', 'score must be cleared with the winner')
'''.encode('utf-8')
    load = bind('luaL_loadstring', c.c_int, c.c_void_p, c.c_char_p)
    call = bind('lua_pcallk', c.c_int, c.c_void_p, c.c_int, c.c_int, c.c_int, c.c_ssize_t, c.c_void_p)
    error = bind('lua_tolstring', c.c_char_p, c.c_void_p, c.c_int, c.c_void_p)
    assert load(state, program) == 0, error(state, -1, None)
    assert call(state, 0, 0, 0, 0, None) == 0, error(state, -1, None)
finally:
    bind('lua_close', None, c.c_void_p)(state)
print('PASS: 21 prediction cases')

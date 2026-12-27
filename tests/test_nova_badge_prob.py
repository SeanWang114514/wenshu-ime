"""nova_badge.lua 可能性/权重展示单测。

覆盖：quality 比值 × 排名衰减的百分比 / 条形图；占位候选「原始输入」不参与、单候选不显示；
100% 截断为 99%；prob=0 关闭；保留原 comment；已有标记不重复；prob_min / prob_temp / prob_decay / badge 共存。

优先用 lupa 运行；未安装时回退到 rime.dll + ctypes（与仓库其它测试一致）。
用法：python tests\test_nova_badge_prob.py [rime.dll 路径]
"""
import sys
from pathlib import Path

LUA = (Path(sys.argv[2]) if len(sys.argv) > 2 else
       Path(__file__).resolve().parents[1] / "rime-sandbox" / "lua" / "nova_badge.lua")

HARNESS = r"""local CFG_TXT = ''
local open_real = io.open
io.open = function(path, mode)
  if path:find('nova%-debug%.txt') then return {read=function() return CFG_TXT end, close=function() end} end
  if path:find('status%.log') then return nil end
  return open_real(path, mode)
end
ShadowCandidate = function(c, typ, text, comment)
  return {text=text, quality=c.quality, comment=comment, type=typ, _shadow=true}
end
local function newM()
  return (function()
__LUA__
  end)()
end
local function run(cfg, specs, pre, input_text, extra_props)
  CFG_TXT = cfg
  local cands = {}
  for i, s in ipairs(specs) do
    cands[i] = {text = s.text or ('c'..i), quality = s.q, comment = s.comment or '', type = s.type or 'x'}
  end
  local props = {['nova_bridge/top'] = pre or ''}
  for k, v in pairs(extra_props or {}) do props[k] = v end
  local ctx = {input = input_text or 'jixu', get_property = function(_, k) return props[k] or '' end}
  local M = newM()
  local env = {engine = {context = ctx}}
  M.init(env)
  local out, pos = {}, 0
  yield = function(c) out[#out + 1] = c end
  M.func({iter = function() return function() pos = pos + 1; return cands[pos] end end}, env)
  local parts = {}
  for i, c in ipairs(out) do parts[i] = c.text .. '|' .. (c.comment or '') .. '|' .. tostring(c.quality) end
  return table.concat(parts, ',')
end
local function eq(got, want, label)
  assert(got == want, label .. ': got [' .. got .. '] want [' .. want .. ']')
end

-- 1) 默认：quality 比值 × 排名衰减；低于 prob_min 的尾候选不显示
eq(run('badge=0\nprob=1\n', {{q=1000,text='继续'}, {q=100}, {q=10}}, '', 'jixu'),
   '继续|93%|1000,c2|7%|100,c3||10', 'default percent display')

-- 2) prob=0 完全关闭，候选对象原样透传
eq(run('badge=0\nprob=0\n', {{q=2.2,text='继续'}, {q=2.0}}, '', 'jixu'),
   '继续||2.2,c2||2.0', 'prob disabled')

-- 3) bar 样式 + nova 改写标记共存
eq(run('badge=1\nprob=1\nprob_style=bar\nprob_bars=4\n',
        {{q=2.2,text='继续'}, {q=2.0}, {q=1.8}}, '即续', 'jixu'),
   '继续|nova · ██░░|2.2,c2|█░░░|2.0,c3|█░░░|1.8', 'bar + nova badge')

-- 4) 原有 comment 保留
eq(run('badge=0\nprob=1\nprob_min=0\n', {{q=2.2,text='继续',comment='old'}, {q=2.0}}, '', 'jixu'),
   '继续|old · 60%|2.2,c2|40%|2.0', 'keeps existing comment')

-- 5) prob_min 过滤低概率候选；剩余唯一候选不显示 100%，截断为 99%
eq(run('badge=0\nprob=1\nprob_min=0.35\n', {{q=2.2,text='继续'}, {q=0.0}}, '', 'jixu'),
   '继续|99%|2.2,c2||0.0', 'prob_min filter + 99% clamp')

-- 6) prob_temp 越大分布越平
eq(run('badge=0\nprob=1\nprob_temp=10\n', {{q=2.2,text='继续'}, {q=2.0}, {q=1.8}}, '', 'jixu'),
   '继续|45%|2.2,c2|32%|2.0,c3|23%|1.8', 'softmax temperature')

-- 7) 纯数字输入：只有 nova_hold「原始输入」占位候选，不显示概率
eq(run('badge=0\nprob=1\n',
        {{text='12', q=0, comment='原始输入', type='nova_hold'}}, '', '12'),
   '12|原始输入|0', 'placeholder alone gets no percentage')

-- 8) 占位候选 + 两条真实候选：占位不参与分母、不带标签
eq(run('badge=0\nprob=1\n',
        {{text='12', q=0, comment='原始输入', type='nova_hold'}, {q=1000}, {q=100}}, '', '12'),
   '12|原始输入|0,c2|93%|1000,c3|7%|100', 'placeholder excluded from softmax')

-- 9) 只有一条真实候选：不显示概率（没有「不同可能性」可比）
eq(run('badge=0\nprob=1\n', {{q=8,text='好'}}, '', 'hao'),
   '好||8', 'single real candidate gets no percentage')

-- 10) 权重量纲极大时不再饱和成 100%/0%：首候选 99%，其余低于 prob_min 隐藏
eq(run('badge=0\nprob=1\n', {{q=1e6,text='甲'}, {q=1}, {q=1}}, '', 'jia'),
   '甲|99%|1000000.0,c2||1,c3||1', 'huge magnitude no saturation')

-- 11) comment 已有百分比标记，不重复追加
eq(run('badge=0\nprob=1\n', {{q=1000,text='继续',comment='50%'}, {q=100}}, '', 'jixu'),
   '继续|50%|1000,c2|7%|100', 'no duplicate marker')

-- 12) 空候选列表：安全透传
eq(run('badge=0\nprob=1\n', {}, '', 'jixu'), '', 'empty candidate list')

-- 13) 引擎前几名 quality 几乎相同时，排名衰减给出可读的分布
eq(run('badge=0\nprob=1\n', {{q=2.21,text='你'}, {q=2.20}, {q=2.19}}, '', 'ni'),
   '你|45%|2.21,c2|32%|2.2,c3|23%|2.19', 'near-tie uses rank decay')

-- 14) prob_decay 可调：更小的 decay 让首候选更突出
eq(run('badge=0\nprob=1\nprob_decay=0.5\n', {{q=2.21,text='你'}, {q=2.20}, {q=2.19}}, '', 'ni'),
   '你|57%|2.21,c2|29%|2.2,c3|14%|2.19', 'prob_decay configurable')

-- 15) prediction_filter 恢复基准后 source=rime：首候选绝不能再被误标 nova
eq(run('badge=1\nprob=0\n', {{text='像个方案',q=0}, {text='想个方案',q=0}}, '像个方案', 'xianggefangan',
        {['prediction/status']='no_candidates', ['prediction/source']='rime',
         ['prediction/nova_text']='想个方案', ['prediction/top']='像个方案'}),
   '像个方案||0,想个方案||0', 'restored baseline must not be marked nova')

-- 16) prediction_filter 真正选中 Nova 改写文本：source=nova 且首候选一致才标记
eq(run('badge=1\nprob=0\n', {{text='想个方案',q=0}, {text='像个方案',q=0}}, '像个方案', 'xianggefangan',
        {['prediction/status']='ok', ['prediction/source']='nova',
         ['prediction/nova_text']='想个方案', ['prediction/top']='想个方案'}),
   '想个方案|nova|0,像个方案||0', 'confirmed nova top gets nova badge')

-- 17) source=nova 但首候选已被后续滤镜替换（例如品牌词置顶）：不误标
eq(run('badge=1\nprob=0\n', {{text='文枢',q=0}, {text='想个方案',q=0}}, '像个方案', 'wenshu',
        {['prediction/status']='ok', ['prediction/source']='nova',
         ['prediction/nova_text']='想个方案', ['prediction/top']='想个方案'}),
   '文枢||0,想个方案||0', 'non-matching first candidate must not be marked nova')

-- 18) 模型失败但首候选仍是 Nova 文本（prediction/source=nova）：保留 nova 标记
eq(run('badge=1\nprob=0\n', {{text='想个方案',q=0}, {text='像个方案',q=0}}, '像个方案', 'xianggefangan',
        {['prediction/status']='no_model', ['prediction/source']='nova',
         ['prediction/nova_text']='想个方案', ['prediction/top']='想个方案'}),
   '想个方案|nova|0,像个方案||0', 'nova fallback top keeps nova badge')
print('PASS nova_badge: quality-ratio x rank-decay percent/bar, placeholder guard, single guard, 99% clamp, config, badge coexistence, prediction source guard')
""".replace("__LUA__", LUA.read_text(encoding="utf-8-sig"))

def run_with_lupa():
    import lupa
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(HARNESS)

def run_with_rime():
    import ctypes
    lib = ctypes.CDLL(str(Path(sys.argv[1]).resolve()))
    lib.luaL_newstate.restype = ctypes.c_void_p
    lib.luaL_openlibs.argtypes = [ctypes.c_void_p]
    lib.luaL_loadstring.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
    lib.lua_pcallk.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int,
                               ctypes.c_int, ctypes.c_ssize_t, ctypes.c_void_p]
    lib.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
    lib.lua_tolstring.restype = ctypes.c_char_p
    lib.lua_close.argtypes = [ctypes.c_void_p]
    state = lib.luaL_newstate()
    lib.luaL_openlibs(state)
    try:
        code = HARNESS.encode("utf-8")
        if lib.luaL_loadstring(state, code) != 0:
            raise RuntimeError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
        if lib.lua_pcallk(state, 0, 0, 0, 0, None) != 0:
            raise AssertionError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
    finally:
        lib.lua_close(state)

def main():
    try:
        import lupa  # noqa: F401
    except ImportError:
        if len(sys.argv) < 2:
            raise SystemExit("need rime.dll path when lupa is not installed")
        run_with_rime()
    else:
        run_with_lupa()

if __name__ == "__main__":
    main()

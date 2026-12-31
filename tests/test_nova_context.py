"""nova_context.lua 单元测试。

用 ctypes 加载 rime.dll 里的 Lua，伪造 commit_history 与配置，验证：
- 当前片段 + 至少一个前序整句（句末标点/空白分句）；
- 逗号、顿号、冒号、引号与小数不截断整句；
- 跳过 thru/raw、字数预算只保留尾部、空历史输出 "-"。

用法：python tests\\test_nova_context.py <rime.dll 路径> [nova_context.lua 路径]
"""
import ctypes
import sys
from pathlib import Path

DLL = Path(sys.argv[1])
LUA = (Path(sys.argv[2]) if len(sys.argv) > 2 else
       Path(__file__).resolve().parents[1] / "rime-sandbox" / "lua" / "nova_context.lua")

HARNESS = r'''
package.preload.vmenu_core = nil
package.path = "LUADIR\\?.lua;" .. package.path
local CFG = {}
local M = (function()
LUA_BODY
end)()

local function config()
  return {
    get_bool = function(_, k) local v = CFG[k]; if type(v) == "boolean" then return v end end,
    get_int = function(_, k) local v = CFG[k]; if type(v) == "number" then return math.floor(v) end end,
    get_double = function(_, k) local v = CFG[k]; if type(v) == "number" then return v end end,
    get_string = function(_, k) local v = CFG[k]; if type(v) == "string" then return v end end,
  }
end

local function history(entries)
  return {
    iter = function()
      local i = 0
      return function()
        i = i + 1
        local e = entries[i]
        if e then return i, { text = e[1], type = e[2] or "commit" } end
      end
    end,
    back = function()
      local e = entries[#entries]
      if e then return { text = e[1], type = e[2] or "commit" } end
    end,
  }
end

local function run(entries, overrides, segments)
  for k in pairs(CFG) do CFG[k] = nil end
  CFG["nova_context/enabled"] = true
  CFG["nova_context/debug"] = false
  CFG["nova_lm/context"] = 96
  if overrides then
    for k, v in pairs(overrides) do CFG[k] = v end
  end
  local props = {}
  local ctx = {
    input = "ce",
    commit_history = history(entries or {}),
    get_property = function(_, k) return props[k] or "" end,
    set_property = function(_, k, v) props[k] = v end,
  }
  if segments then
    ctx.input = string.rep("x", segments[#segments]._end)
    ctx.composition = {
      back = function() return segments[#segments] end,
      toSegmentation = function()
        return { get_segments = function() return segments end }
      end,
    }
  end
  local env = { engine = { context = ctx, schema = { config = config() } } }
  local input = { iter = function() return function() return nil end end }
  yield = function(c) end
  M.func(input, env)
  return props
end

local function eq(got, want, label)
  local g = tostring(got)
  assert(g == want, label .. ": got [" .. g .. "] want [" .. want .. "]")
end

-- 1) 空历史 -> 空上下文哨兵
local p = run({})
eq(p["nova_context/text"], "-", "empty context text")
eq(p["nova_lm_history"], "-", "empty C++ history")

-- 2) 无标点、只有逗号：都保留整段
p = run({ { "今天天气很好" } })
eq(p["nova_context/text"], "今天天气很好", "no punctuation keeps text")
p = run({ { "今天天气很好，我们去公园" } })
eq(p["nova_context/text"], "今天天气很好，我们去公园", "comma does not split")

-- 3) 多句：输出最近一整个前句 + 当前片段
p = run({ { "第一句。第二句。当前" } })
eq(p["nova_context/text"], "第二句。当前", "previous whole sentence + current")
p = run({ { "第一句。第二句。" } })
eq(p["nova_context/text"], "第一句。第二句。", "two complete tail sentences")

-- 4) 空格分句与「句末标点 + 空格」组合
p = run({ { "hello world foo" } })
eq(p["nova_context/text"], "world foo", "space-separated previous word + current")
p = run({ { "第一句。 当前" } })
eq(p["nova_context/text"], "第一句。 当前", "punctuation + space keeps whole sentence")

-- 5) 句内标点、后置引号/括号、重复标点与小数不截断
p = run({ { "他说：“你好，世界！”下一句" } })
eq(p["nova_context/text"], "他说：“你好，世界！”下一句", "colon/comma/quote kept")
p = run({ { "甲。他说：“你好。”当前" } })
eq(p["nova_context/text"], "他说：“你好。”当前", "closing quote stays with sentence")
p = run({ { "第一段！？……当前" } })
eq(p["nova_context/text"], "第一段！？……当前", "repeated terminators absorbed")
p = run({ { "版本3.14正常。当前" } })
eq(p["nova_context/text"], "版本3.14正常。当前", "decimal dot is not sentence end")
p = run({ { "前句.版本3.14正常.当前" } })
eq(p["nova_context/text"], "版本3.14正常.当前", "English dot before Chinese is sentence end")

-- 6) 多条提交记录合并，跳过 thru/raw
p = run({ { "rawstuff。", "raw" }, { "thru句。", "thru" },
          { "第二句。", "commit" }, { "第一句。", "commit" } })
eq(p["nova_context/text"], "第一句。第二句。", "skip raw/thru and join entries")
p = run({ { "当前" }, { "第二句。" }, { "第一句。" } })
eq(p["nova_context/text"], "第二句。当前", "newest-first commit order")

-- 7) 字数预算只保留尾部（UTF-8 按字符截断）
p = run({ { "一二三四五六七。当前" } }, { ["nova_lm/context"] = 8 })
eq(p["nova_context/text"], "三四五六七。当前", "truncate tail by characters")
p = run({ { "一二三四五六七八九十" } }, { ["nova_lm/context"] = 8 })
eq(p["nova_context/text"], "三四五六七八九十", "long single segment tail")

-- 8) 空白收尾/纯空白与关闭开关
p = run({ { "第一句。 " } })
eq(p["nova_context/text"], "第一句。", "trailing whitespace ignored")
p = run({ { "   " } })
eq(p["nova_context/text"], "-", "whitespace-only history is empty")
p = run({ { "第一句。" } }, { ["nova_context/enabled"] = false })
eq(tostring(p["nova_context/text"]), "nil", "disabled writes nothing")

local function selected(start, finish, text, status)
  return { start = start, _end = finish, status = status or "kSelected",
           get_selected_candidate = function() return { text = text } end }
end
local active = { start = 3, _end = 7, status = "kVoid" }
p = run({}, nil, { selected(0, 3, "有"), active })
eq(p["nova_context/text"], "有", "selected prefix without commits")
eq(p["nova_lm_history"], "有", "GPT-2 receives selected prefix")
p = run({ { "这个菜" } }, nil, { selected(0, 3, "有"), active })
eq(p["nova_context/text"], "这个菜有", "append selection after committed history")
p = run({ { "这个菜" } }, nil, { selected(0, 3, "有", "kGuess"), active })
eq(p["nova_context/text"], "这个菜", "unconfirmed guess is not context")
p = run({}, nil, { selected(0, 3, "有"), selected(3, 5, "一", "kConfirmed"),
                       { start = 5, _end = 9, status = "kVoid" } })
eq(p["nova_context/text"], "有一", "multiple selected segments")
p = run({}, nil, { selected(0, 3, "有"), { start = 3, _end = 7, status = "kVoid" },
                       selected(7, 10, "电") })
eq(p["nova_context/text"], "-", "never use text right of active segment")
p = run({ { "第一句。第二句。" } }, { ["nova_lm/context"] = 6 },
        { selected(0, 3, "有"), active })
eq(p["nova_context/text"], "第二句。有", "selection shares history character budget")

print("PASS nova_context: full sentence + current fragment, comma/quote/decimal, space, thru/raw, budget tail")
'''.replace("__LUA_BODY__", "LUA_BODY")


def main():
    lib = ctypes.CDLL(str(DLL))
    lib.luaL_newstate.restype = ctypes.c_void_p
    lib.luaL_openlibs.argtypes = [ctypes.c_void_p]
    lib.luaL_loadstring.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
    lib.lua_pcallk.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int,
                               ctypes.c_int, ctypes.c_ssize_t, ctypes.c_void_p]
    lib.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
    lib.lua_tolstring.restype = ctypes.c_char_p
    lib.lua_close.argtypes = [ctypes.c_void_p]

    source = HARNESS.replace(
        "LUA_BODY", LUA.read_text(encoding="utf-8-sig")
    ).replace("LUADIR", str(LUA.parent).replace("\\", "\\\\"))

    state = lib.luaL_newstate()
    lib.luaL_openlibs(state)
    try:
        if lib.luaL_loadstring(state, source.encode("utf-8")) != 0:
            raise RuntimeError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
        if lib.lua_pcallk(state, 0, 0, 0, 0, None) != 0:
            raise AssertionError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
    finally:
        lib.lua_close(state)


if __name__ == "__main__":
    main()

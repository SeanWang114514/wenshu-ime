import ctypes, sys, tempfile
from pathlib import Path
DLL = Path("C:/Program Files/Wenshu/rime.dll")
LUA = Path("D:/VibeCoding/微信输入法逆向/dev/nova_weight_dbg.lua")
TMP = Path(tempfile.mkdtemp(prefix="dbg_"))
FREQ = TMP / "user_freq.txt"
LOG = TMP / "nw.log"
FREQ.write_text("", encoding="utf-8")
body = LUA.read_text(encoding="utf-8-sig")
pre = """
ShadowCandidate = function(c, typ, text, comment)
  return { text = text, quality = c.quality, comment = comment, type = typ }
end
local CFG = {}
local function config()
  return {
    get_bool = function(_, k) local v = CFG[k]; if type(v) == "boolean" then return v end end,
    get_int = function(_, k) local v = CFG[k]; if type(v) == "number" then return math.floor(v) end end,
    get_double = function(_, k) local v = CFG[k]; if type(v) == "number" then return v end end,
    get_string = function(_, k) local v = CFG[k]; if type(v) == "string" then return v end end,
  }
end
CFG["nova_weight/freq_path"] = "FREQPATH"
CFG["nova_weight/log_path"] = "LOGPATH"
CFG["nova_weight/base"] = 2.28
CFG["nova_weight/margin"] = 0.0
CFG["nova_weight/single_syllable_base"] = -1e9
CFG["nova_weight/single_freq_weight"] = 0.08
CFG["nova_weight/word_freq_weight"] = 0.02
CFG["nova_weight/de_context"] = true
CFG["nova_weight/debug"] = true
local p = { ["nova_bridge/top"] = "JINTOP", ["predict_context/winner"] = "JINWIN" }
local ctx = { input = "jintian",
  get_property = function(_, k) local v = p[k]; if v == nil then return "" end return tostring(v) end,
  set_property = function(_, k, v) p[k] = v end, props = p }
local cands = { { text = "今天天气", quality = 0 }, { text = "今天", quality = 2.29 } }
local env = { engine = { context = ctx, schema = { config = config() } } }
local i = 0
local input = { iter = function() return function() i = i + 1; return cands[i] end end }
local out = {}
yield = function(c) out[#out + 1] = c.text end
local M = (function()
LUA_BODY
end)()
M.func(input, env)
print("OUT=" .. table.concat(out, ","))
"""
lua_harness = pre.replace("LUA_BODY", body)
lua_harness = lua_harness.replace("FREQPATH", str(FREQ).replace(chr(92), chr(92)*2))
lua_harness = lua_harness.replace("LOGPATH", str(LOG).replace(chr(92), chr(92)*2))
lua_harness = lua_harness.replace("JINTOP", "今天").replace("JINWIN", "今天天气")
lib = ctypes.CDLL(str(DLL))
lib.luaL_newstate.restype = ctypes.c_void_p
lib.luaL_openlibs.argtypes = [ctypes.c_void_p]
lib.luaL_loadstring.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
lib.lua_pcallk.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_ssize_t, ctypes.c_void_p]
lib.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
lib.lua_tolstring.restype = ctypes.c_char_p
lib.lua_close.argtypes = [ctypes.c_void_p]
state = lib.luaL_newstate()
lib.luaL_openlibs(state)
code = lua_harness.encode("utf-8")
if lib.luaL_loadstring(state, code) != 0:
    raise RuntimeError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
if lib.lua_pcallk(state, 0, 0, 0, 0, None) != 0:
    raise AssertionError(lib.lua_tolstring(state, -1, None).decode("utf-8", "replace"))
lib.lua_close(state)
sys.stdout.reconfigure(encoding="utf-8")
print("LOG:")
print(LOG.read_text(encoding="utf-8"))
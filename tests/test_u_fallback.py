"""Run with the installed rime.dll (Lua exports); no user data is touched."""
import ctypes
import sys
from pathlib import Path


def main():
    lib = ctypes.CDLL(sys.argv[1])
    lib.luaL_newstate.restype = ctypes.c_void_p
    lib.luaL_openlibs.argtypes = [ctypes.c_void_p]
    lib.luaL_loadstring.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
    lib.luaL_loadstring.restype = ctypes.c_int
    lib.lua_pcallk.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int,
                             ctypes.c_int, ctypes.c_ssize_t, ctypes.c_void_p]
    lib.lua_tolstring.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
    lib.lua_tolstring.restype = ctypes.c_char_p
    lib.lua_close.argtypes = [ctypes.c_void_p]
    body = (Path(__file__).resolve().parents[1] /
            'rime-sandbox/lua/u_fallback.lua').read_text(encoding='utf-8')
    source = 'local m = (function()\n' + body + '\nend)()\n' + r'''
Candidate = function(kind, start, finish, text, comment)
  return {type=kind, start=start, _end=finish, text=text, comment=comment}
end
local function run(raw, candidates, ascii)
  local ctx = {input=raw, get_option=function() return ascii or false end}
  local env = {engine={context=ctx}}
  local out, calls, i = {}, 0, 0
  yield = function(c) out[#out+1] = c end
  m.func({iter=function()
    calls=calls+1
    assert(calls==1, 'iterator acquired twice')
    return function() i=i+1; return candidates[i] end
  end}, env)
  assert(ctx.input == raw, 'input changed')
  return out
end
for _, raw in ipairs({'ui', 'uxxx', "unv'zi"}) do
  local out = run(raw, {})
  assert(#out==1 and out[1].text==raw and out[1].type=='u_fallback')
  assert(out[1].start==1 and out[1]._end==#raw)
end
local original = {text='一'}
assert(run('uheng', {original})[1] == original, 'real candidate changed')
for _, raw in ipairs({'u', '', 'ni', 'v', 'u1', 'Ui', 'u中'}) do
  assert(#run(raw, {})==0, 'unexpected fallback: '..raw)
end
assert(#run('ui', {}, true)==0, 'ASCII mode')
'''
    state = lib.luaL_newstate()
    if not state:
        raise MemoryError('luaL_newstate failed')
    try:
        lib.luaL_openlibs(state)
        status = lib.luaL_loadstring(state, source.encode('utf-8'))
        if status == 0:
            status = lib.lua_pcallk(state, 0, 0, 0, 0, None)
        if status:
            raise AssertionError(lib.lua_tolstring(state, -1, None).decode('utf-8', 'replace'))
    finally:
        lib.lua_close(state)
    print('u_fallback: PASS')


if __name__ == '__main__':
    main()

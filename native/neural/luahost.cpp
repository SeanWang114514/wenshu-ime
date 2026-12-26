// luahost — tiny standalone Lua script host for testing wenshu_neural.dll outside rime.
//
// It deliberately does NOT bundle its own Lua: every lua_* symbol is imported from the installed
// rime.dll, so the test runs against the exact Lua 5.4 build that will load the module in
// production. Build output goes to dev/temp/neural/ only; nothing is installed.
//
//   luahost.exe script.lua [args...]     arg[0] = script.lua, arg[1..] = args...

extern "C"
{
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
}

#include <cstdio>

int main(int argc, char **argv)
{
    if (argc < 2)
    {
        std::fprintf(stderr, "usage: luahost script.lua [args...]\n");
        return 2;
    }
    lua_State *L = luaL_newstate();
    if (L == nullptr)
    {
        std::fprintf(stderr, "luahost: cannot create Lua state\n");
        return 2;
    }
    luaL_openlibs(L);
    std::fprintf(stderr, "luahost: Lua %.1f from rime.dll\n", static_cast<double>(lua_version(L)));

    // arg[0] = script, arg[1..] = script arguments (same shape as the stock lua interpreter).
    lua_createtable(L, argc - 1, 0);
    for (int i = 1; i < argc; ++i)
    {
        lua_pushstring(L, argv[i]);
        lua_rawseti(L, -2, i - 1);
    }
    lua_setglobal(L, "arg");

    int status = luaL_loadfilex(L, argv[1], nullptr);
    if (status == LUA_OK)
    {
        status = lua_pcallk(L, 0, LUA_MULTRET, 0, 0, nullptr);
    }
    if (status != LUA_OK)
    {
        const char *message = lua_tolstring(L, -1, nullptr);
        std::fprintf(stderr, "luahost: %s\n", message != nullptr ? message : "(non-string error)");
        lua_close(L);
        return 1;
    }
    lua_close(L);
    return 0;
}

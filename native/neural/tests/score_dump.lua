-- score_dump.lua — writes deterministic scores for one module build (used for AVX2/scalar parity).
--   luahost.exe tests\score_dump.lua <dll> <small-model> <desktop-model> <out-file>
-- Output: one line per (model, case):  <model>\t<case>\t<count>\t<score1> <score2> ...

local dll, small_model, desktop_model, out_path = arg[1], arg[2], arg[3], arg[4]
assert(dll and small_model and desktop_model and out_path, "usage: score_dump.lua dll small desktop out-file")

local opener, open_error = package.loadlib(dll, "luaopen_wenshu_neural")
assert(type(opener) == "function", "cannot open module: " .. tostring(open_error))
local module = opener()

local LONG_SENTENCES = {
    "今天天气真不错啊", "我们一起去公园玩", "他说明天会下雨的", "请问附近有地铁站",
    "这家餐厅味道很好", "我想买一张火车票", "周末打算在家休息", "请把这份文件收好",
}

local function build_cases()
    local cases = {}
    cases[#cases + 1] = {"short", "今天天气", {"很好", "不错", "不好", "真好", "挺好", "太差"}}
    cases[#cases + 1] = {"long", "今天早上", LONG_SENTENCES}
    cases[#cases + 1] = {"plausible", "今天", {"今天天气真不错", "今天添气真不措"}}
    cases[#cases + 1] = {"edge64", string.rep("你", 64), {
        string.rep("好", 64), string.rep("😀", 64), "好\0好", "\255\254\253", "a\0b\240\159", string.rep("abc", 21) .. "x",
    }}
    cases[#cases + 1] = {"twelve", "我们明天", {"候选一", "候选二", "候选三", "候选四", "候选五", "候选六", "候选七", "候选八", "候选九", "候选十", "十一", "十二"}}
    return cases
end

local lines = {}
for _, model in ipairs({{"small", small_model}, {"desktop", desktop_model}}) do
    local ok, err = module.load(model[2])
    assert(ok == true, "load failed: " .. tostring(err))
    for _, case in ipairs(build_cases()) do
        local scores, elapsed = module.score(case[2], case[3])
        assert(type(scores) == "table", "score failed for " .. model[1] .. "/" .. case[1] .. ": " .. tostring(elapsed))
        local parts = {}
        for i = 1, #scores do parts[i] = string.format("%.9g", scores[i]) end
        lines[#lines + 1] = ("%s\t%s\t%d\t%s"):format(model[1], case[1], #scores, table.concat(parts, " "))
    end
    module.unload()
end

local f = assert(io.open(out_path, "wb"))
f:write(table.concat(lines, "\n"), "\n")
f:close()
print(("dumped %d cases to %s"):format(#lines, out_path))
os.exit(0, true)

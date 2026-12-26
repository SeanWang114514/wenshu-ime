-- test_neural.lua — functional and robustness tests for wenshu_neural.dll
--
-- Run through luahost.exe (which hosts the Lua 5.4 interpreter exported by the installed
-- rime.dll):
--   luahost.exe tests\test_neural.lua <dll> <small-model> <desktop-model> <scratch-dir>
--
-- Scratch files (corrupt model fixtures) are created only under <scratch-dir>\testdata.

local dll, small_model, desktop_model, scratch = arg[1], arg[2], arg[3], arg[4]
assert(dll and small_model and desktop_model and scratch, "usage: test_neural.lua dll small desktop scratch")

local passed, failed = 0, 0
local function check(condition, name, detail)
    if condition then
        passed = passed + 1
        print(("PASS  %s%s"):format(name, detail and ("  [" .. tostring(detail) .. "]") or ""))
    else
        failed = failed + 1
        print(("FAIL  %s%s"):format(name, detail and ("  [" .. tostring(detail) .. "]") or ""))
    end
    return condition
end

local function expect_nil_error(result_a, result_b, name, fragment)
    local ok = result_a == nil and type(result_b) == "string" and (fragment == nil or result_b:find(fragment, 1, true) ~= nil)
    return check(ok, name, tostring(result_b))
end

local function all_finite(scores, count)
    if type(scores) ~= "table" then return false end
    if count ~= nil and #scores ~= count then return false end
    for i = 1, #scores do
        local v = scores[i]
        if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return false end
    end
    return true
end

local function nearly_equal(a, b, tolerance)
    if #a ~= #b then return false end
    for i = 1, #a do
        if math.abs(a[i] - b[i]) > tolerance * math.max(1, math.abs(a[i]), math.abs(b[i])) then return false end
    end
    return true
end

local function write_file(path, bytes)
    local f = assert(io.open(path, "wb"))
    f:write(bytes)
    f:close()
end

local function read_file(path, limit)
    local f = assert(io.open(path, "rb"))
    local data = f:read(limit or "a")
    f:close()
    return data
end

local function join(a, b) return a .. "\\" .. b end

print("== module load ==")
local opener, open_error = package.loadlib(dll, "luaopen_wenshu_neural")
check(type(opener) == "function", "package.loadlib finds luaopen_wenshu_neural", open_error)
if type(opener) ~= "function" then os.exit(1, true) end
local module = opener()
check(type(module) == "table", "luaopen_wenshu_neural returns a table")
check(type(module.load) == "function" and type(module.score) == "function", "module exposes load and score")
check(module._VERSION == "wenshu_neural 2.0", "module version", module._VERSION)
local info = module.info()
check(type(info) == "table" and (info.backend == "avx2" or info.backend == "scalar"), "info.backend", info.backend)
check(info.max_candidates == 12 and info.max_chars == 64, "info limits", ("candidates=%s chars=%s"):format(info.max_candidates, info.max_chars))
print(("INFO  backend=%s  max_candidates=%s  max_chars=%s"):format(info.backend, info.max_candidates, info.max_chars))

print("== calls before any model is loaded ==")
expect_nil_error(module.score("今天", {"你好"}), select(2, module.score("今天", {"你好"})), "score before load -> nil, error", "not loaded")
check(module.unload() == true, "unload without model returns true")
expect_nil_error(module.score("今天", {"你好"}), select(2, module.score("今天", {"你好"})), "score still refuses after unload")

print("== bad load arguments ==")
for _, bad in ipairs({ {nil, "nil"}, {123, "number"}, {{}, "table"}, {true, "boolean"} }) do
    local a, b = module.load(bad[1])
    expect_nil_error(a, b, "load(" .. bad[2] .. ") -> nil, error", "path must be a string")
end
expect_nil_error(module.load(""), select(2, module.load("")), "load empty path -> nil, error")
expect_nil_error(module.load(join(scratch, "does-not-exist.safetensors")), select(2, module.load(join(scratch, "does-not-exist.safetensors"))), "load missing file -> nil, error", "not found")
expect_nil_error(module.load(scratch), select(2, module.load(scratch)), "load directory -> nil, error", "not a regular file")

print("== corrupt model files ==")
local data_dir = join(scratch, "testdata")
os.execute('if not exist "' .. data_dir .. '" mkdir "' .. data_dir .. '"')
local fixtures = {}
fixtures.empty = ""
fixtures.garbage = "this is definitely not a safetensors file, just some text bytes repeated. " .. string.rep("0123456789abcdef", 64)
fixtures.json_header = string.pack("<I8", 17) .. "{ this is not json" .. string.rep("\0", 64)
fixtures.huge_header = string.pack("<I8", 0x7FFFFFFFFFFFFFFF) .. "ABCDEFGH"
fixtures.zero_header = string.pack("<I8", 0) .. string.rep("\0", 32)
local small_bytes = read_file(small_model, 2 * 1024 * 1024)
fixtures.truncated_header = small_bytes:sub(1, 64)
fixtures.truncated_body = small_bytes:sub(1, 1024 * 1024)
-- Valid header, zero-filled tensor area: header parses, tensor geometry or offsets must be rejected.
local small_header_len = string.unpack("<I8", small_bytes:sub(1, 8))
local header_only = small_bytes:sub(1, 8 + small_header_len)
fixtures.header_only = header_only
fixtures.zero_payload = header_only .. string.rep("\0", 64 * 1024)
-- Flip a few bytes inside the header JSON to make it malformed but keep the length valid.
local broken_header = header_only:sub(1, 8) .. "{" .. header_only:sub(11)
fixtures.broken_header_json = broken_header

-- A structurally valid tiny model with a too-small vocabulary. SentenceModel reserves
-- token ids 1 (<unk>) and 2 (<bos>), so vocab < 3 is an out-of-bounds read waiting to
-- happen. These fixtures have every tensor the loader expects and correct geometry,
-- so they are only rejected by the explicit vocab guard (not by a later shape check).
local function json_string(s)
    local escaped = s:gsub('\\', '\\\\'):gsub('"', '\\"')
    return '"' .. escaped .. '"'
end

local function make_tiny_vocab_model(vocab)
    local entries, offset = {}, 0
    local function add_tensor(name, dims)
        local count = 1
        for _, dim in ipairs(dims) do count = count * dim end
        local bytes = count * 4
        local dims_json = {}
        for _, dim in ipairs(dims) do dims_json[#dims_json + 1] = tostring(dim) end
        entries[#entries + 1] = ('%s:{"dtype":"F32","shape":[%s],"data_offsets":[%d,%d]}'):format(
            json_string(name), table.concat(dims_json, ','), offset, offset + bytes)
        offset = offset + bytes
    end
    add_tensor('tok.weight', {vocab, 1})
    add_tensor('pos.weight', {1, 1})
    for _, name in ipairs({
        'ln1.weight', 'ln1.bias', 'qkv.weight', 'qkv.bias', 'proj.weight', 'proj.bias',
        'ln2.weight', 'ln2.bias', 'fc.weight', 'fc.bias', 'out.weight', 'out.bias',
    }) do
        local dims = name:match('qkv') and {3} or (name:match('fc') or name:match('out')) and {4} or {1}
        add_tensor('blocks.0.' .. name, dims)
    end
    add_tensor('ln_f.weight', {1})
    add_tensor('ln_f.bias', {1})

    local config = ('{"vocab":%d,"n_layer":1,"n_head":1,"n_embd":1,"context":1}'):format(vocab)
    local vocab_items = {}
    for i = 1, vocab do vocab_items[i] = json_string(i == 1 and '<pad>' or '<unk>') end
    local header = ('{"__metadata__":{"config":%s,"vocab":%s},%s}'):format(
        json_string(config), json_string('[' .. table.concat(vocab_items, ',') .. ']'),
        table.concat(entries, ','))
    return string.pack('<I8', #header) .. header .. string.rep('\0', offset)
end

fixtures.vocab_one = make_tiny_vocab_model(1)
fixtures.vocab_two = make_tiny_vocab_model(2)

local fixture_paths = {}
for name, bytes in pairs(fixtures) do
    local path = join(data_dir, name .. ".safetensors")
    write_file(path, bytes)
    fixture_paths[#fixture_paths + 1] = { name, path }
end
table.sort(fixture_paths, function(x, y) return x[1] < y[1] end)
for _, item in ipairs(fixture_paths) do
    local a, b = module.load(item[2])
    expect_nil_error(a, b, "reject corrupt fixture " .. item[1], "load:")
end

print("== load small model and score ==")
local ok, err = module.load(small_model)
check(ok == true and err == nil, "load small model returns true", tostring(err))
if ok ~= true then os.exit(1, true) end

local context = "今天天气"
local words = {"很好", "不错", "不好", "真好", "挺好", "太差"}
local scores, elapsed = module.score(context, words)
check(all_finite(scores, 6), "6 short words -> 6 finite scores", elapsed and ("elapsed_ms=" .. string.format("%.4f", elapsed)) or "no elapsed")
check(type(elapsed) == "number" and elapsed >= 0 and elapsed < 60000, "elapsed_ms is a sane number")
print("SCORES small/short " .. table.concat(scores, " "))
local scores_again, elapsed_again = module.score(context, words)
check(nearly_equal(scores, scores_again, 1e-4), "warm repeat gives identical scores (rel tol 1e-4)", ("elapsed_ms=%.4f"):format(elapsed_again))
print("SCORES small/short-warm " .. table.concat(scores_again, " "))

-- Order preservation and content sensitivity.
local reversed = {words[6], words[5], words[4], words[3], words[2], words[1]}
local rs = module.score(context, reversed)
check(all_finite(rs, 6) and math.abs(rs[1] - scores[6]) < 1e-4 and math.abs(rs[6] - scores[1]) < 1e-4, "candidate order is preserved")
local variant = module.score(context, {"很好", "不错", "不好", "真好", "挺好", "太差"})
check(nearly_equal(scores, variant, 1e-6), "same inputs -> same scores")

-- A plausible sentence should outscore a garbled one under both models.
local plausibility = module.score("今天", {"今天天气真不错", "今天添气真不措"})
check(all_finite(plausibility, 2) and plausibility[1] > plausibility[2], "plausible sentence outranks homophone noise", ("%.4f > %.4f"):format(plausibility[1], plausibility[2]))

print("== limits ==")
local ok64, err64 = module.score(context, {string.rep("好", 64)})
check(all_finite(ok64, 1), "candidate of exactly 64 characters accepted", err64)
expect_nil_error(module.score(context, {string.rep("好", 65)}), select(2, module.score(context, {string.rep("好", 65)})), "candidate of 65 characters rejected", "too long")
local okc64, errc64 = module.score(string.rep("你", 64), {"好"})
check(all_finite(okc64, 1), "context of exactly 64 characters accepted", errc64)
expect_nil_error(module.score(string.rep("你", 65), {"好"}), select(2, module.score(string.rep("你", 65), {"好"})), "context of 65 characters rejected", "too long")
local twelve = {}
for i = 1, 12 do twelve[i] = "候选" .. i end
local ok12, err12 = module.score(context, twelve)
check(all_finite(ok12, 12), "12 candidates accepted", err12)
local thirteen = {}
for i = 1, 13 do thirteen[i] = "候选" .. i end
expect_nil_error(module.score(context, thirteen), select(2, module.score(context, thirteen)), "13 candidates rejected", "too many")
-- Byte-length versus character-length: multibyte text is counted in characters.
local ok_emoji, err_emoji = module.score(context, {string.rep("😀", 64)})
check(all_finite(ok_emoji, 1), "64 four-byte emoji (256 bytes) accepted", err_emoji)
expect_nil_error(module.score(context, {string.rep("😀", 65)}), select(2, module.score(context, {string.rep("😀", 65)})), "65 four-byte emoji rejected", "too long")
check(all_finite(module.score(context, {string.rep("a", 64)}), 1), "64 ASCII characters accepted")
expect_nil_error(module.score(context, {string.rep("a", 65)}), select(2, module.score(context, {string.rep("a", 65)})), "65 ASCII characters rejected", "too long")
-- Longest allowed combination: 64-char context + 64-char candidate.
local okmax, errmax = module.score(string.rep("你", 64), {string.rep("好", 64), string.rep("好", 64)})
check(all_finite(okmax, 2), "64-char context with 64-char candidates accepted", errmax)

print("== odd but legal inputs ==")
local empty_scores, empty_ms = module.score(context, {})
check(type(empty_scores) == "table" and #empty_scores == 0 and type(empty_ms) == "number", "empty candidate list -> empty scores table")
local nil_ctx, nil_ms = module.score(nil, {"好"})
check(all_finite(nil_ctx, 1) and type(nil_ms) == "number", "nil context is treated as empty")
local with_fields = {"好", "很好"}
with_fields.note = "ignored"
local extra = module.score(context, with_fields)
check(all_finite(extra, 2), "extra non-array fields on the candidate array are ignored")
local embedded = module.score(context, {"好\0好", "你好"})
check(all_finite(embedded, 2), "embedded NUL byte does not crash or fail")
local invalid_utf8 = module.score(context, {"\255\254\253", "\228\189", "a\0b\240\159"})
check(all_finite(invalid_utf8, 3), "invalid/truncated UTF-8 bytes are scored without crashing")
local huge = string.rep("长", 400000) -- 1.2 MB, far beyond the limit
local t_before = os.clock()
expect_nil_error(module.score(context, {huge}), select(2, module.score(context, {huge})), "1.2 MB candidate rejected quickly", "too long")
check((os.clock() - t_before) < 1.0, "oversized candidate rejection is fast (no full copy)")

print("== bad argument types ==")
expect_nil_error(module.score(123, {"好"}), select(2, module.score(123, {"好"})), "numeric context rejected", "context must be")
expect_nil_error(module.score({}, {"好"}), select(2, module.score({}, {"好"})), "table context rejected", "context must be")
expect_nil_error(module.score(true, {"好"}), select(2, module.score(true, {"好"})), "boolean context rejected", "context must be")
expect_nil_error(module.score(context, nil), select(2, module.score(context, nil)), "nil texts rejected", "texts must be a table")
expect_nil_error(module.score(context, "很好"), select(2, module.score(context, "很好")), "string texts rejected", "texts must be a table")
expect_nil_error(module.score(context, 42), select(2, module.score(context, 42)), "number texts rejected", "texts must be a table")
for _, bad in ipairs({ { {"好", 123}, "number element" }, { {"好", {}}, "table element" }, { {"好", true}, "boolean element" }, { {"好", function() end}, "function element" } }) do
    local a, b = module.score(context, bad[1])
    expect_nil_error(a, b, "non-string candidate (" .. bad[2] .. ") rejected", "must be a string")
end
local hole = {}
hole[1] = "好"; hole[3] = "很好" -- rawlen is a border: 1 or 3; either way no crash
local hole_a, hole_b = module.score(context, hole)
check((type(hole_a) == "table" and all_finite(hole_a, nil)) or (hole_a == nil and type(hole_b) == "string"), "table with holes handled without crashing", hole_a == nil and tostring(hole_b) or ("#" .. #hole_a))
check(all_finite(module.score(context, words), 6), "model still usable after rejected calls")

print("== failed reload keeps the working model ==")
local before_fail = module.score(context, words)
local bad_a, bad_b = module.load(join(data_dir, "truncated_body.safetensors"))
expect_nil_error(bad_a, bad_b, "reload with corrupt file fails cleanly", "invalid")
local after_fail = module.score(context, words)
check(nearly_equal(before_fail, after_fail, 1e-9), "previous model remains active after failed load")

print("== load desktop model and score ==")
local okd, errd = module.load(desktop_model)
check(okd == true and errd == nil, "load desktop model returns true", tostring(errd))
if okd ~= true then os.exit(1, true) end
local d_scores, d_elapsed = module.score(context, words)
check(all_finite(d_scores, 6), "desktop: 6 short words -> 6 finite scores", ("elapsed_ms=%.4f"):format(d_elapsed))
print("SCORES desktop/short " .. table.concat(d_scores, " "))
local d_again, d_elapsed2 = module.score(context, words)
check(nearly_equal(d_scores, d_again, 1e-4), "desktop: warm repeat gives identical scores", ("elapsed_ms=%.4f"):format(d_elapsed2))
local d_plaus = module.score("今天", {"今天天气真不错", "今天添气真不措"})
check(all_finite(d_plaus, 2) and d_plaus[1] > d_plaus[2], "desktop: plausible sentence outranks homophone noise", ("%.4f > %.4f"):format(d_plaus[1], d_plaus[2]))
local d_long = {}
local sentences = {
    "今天天气真不错啊", "我们一起去公园玩", "他说明天会下雨的", "请问附近有地铁站",
    "这家餐厅味道很好", "我想买一张火车票", "周末打算在家休息", "请把这份文件收好",
}
for i = 1, 8 do d_long[i] = sentences[i] end
local d_ls, d_le = module.score("今天早上", d_long)
check(all_finite(d_ls, 8), "desktop: 8 eight-character sentences -> 8 finite scores", ("elapsed_ms=%.4f"):format(d_le))
print("SCORES desktop/long " .. table.concat(d_ls, " "))
local d_max, d_maxerr = module.score(string.rep("你", 64), {string.rep("好", 64)})
check(all_finite(d_max, 1), "desktop: 64-char context with 64-char candidate accepted", d_maxerr)
expect_nil_error(module.score(context, thirteen), select(2, module.score(context, thirteen)), "desktop: 13 candidates rejected", "too many")
expect_nil_error(module.score(context, {string.rep("好", 65)}), select(2, module.score(context, {string.rep("好", 65)})), "desktop: 65-char candidate rejected", "too long")

print("== unload / reload / gc cycles ==")
check(module.unload() == true, "unload returns true")
expect_nil_error(module.score(context, words), select(2, module.score(context, words)), "score after unload -> nil, error", "not loaded")
for cycle = 1, 3 do
    local a = module.load(cycle % 2 == 1 and small_model or desktop_model)
    local s = module.score(context, {"很好", "不好"})
    if not (a == true and all_finite(s, 2)) then check(false, "reload cycle " .. cycle) end
    module.unload()
    collectgarbage("collect")
end
check(true, "three load/score/unload/gc cycles completed")
-- Final reload to make sure the state is still healthy after GC.
check(module.load(small_model) == true and all_finite(module.score(context, words), 6), "state healthy after GC cycles")

print(("SUMMARY passed=%d failed=%d"):format(passed, failed))
os.exit(failed == 0 and 0 or 1, true)

-- bench_neural.lua — latency measurements for wenshu_neural.dll
--
--   luahost.exe tests\bench_neural.lua <dll> <small-model> <desktop-model> [iterations] [json-out] [model-filter]
--
-- model-filter: "both" (default), "small" or "desktop" (used to measure a single model in a fresh process).
--
-- Timing sources:
--   * module timings come from the module's own elapsed_ms (std::chrono::steady_clock around score()).
--   * load / wall timings come from os.clock(), which on Windows is wall-clock time since process start.
--     "startup_ms" therefore includes process start, rime.dll load and Lua initialisation.
-- Batches:
--   short: context "今天天气" + 6 two-character words
--   long : context "今天早上" + 8 sentences of exactly 8 characters
-- "warm-prefix" repeats the same context (KV prefix cache hit after the first call).
-- "cold-prefix" varies the context on every call (no reusable prefix).

local dll, small_model, desktop_model = arg[1], arg[2], arg[3]
local iterations = tonumber(arg[4] or "100") or 100
local json_out = arg[5]
local filter = arg[6] or "both"
assert(dll and small_model and desktop_model, "usage: bench_neural.lua dll small desktop [iterations] [json-out] [both|small|desktop]")

local startup_ms = os.clock() * 1000.0

local function join(a, b) return a .. "\\" .. b end
local tmpdir = dll:match("^(.*)[\\/][^\\/]+$") or "."

local opener, open_error = package.loadlib(dll, "luaopen_wenshu_neural")
assert(type(opener) == "function", "cannot open module: " .. tostring(open_error))
local module = opener()
local info = module.info()

local SHORT_CONTEXTS = {"今天天气", "明天天气", "昨天天气", "后天天气", "早上天气", "晚上天气", "上午天气", "下午天气"}
local SHORT_WORDS = {"很好", "不错", "不好", "真好", "挺好", "太差"}
local LONG_CONTEXTS = {"今天早上", "明天早上", "昨天早上", "后天早上", "今天下午", "明天下午", "周末早上", "周末下午"}
local LONG_SENTENCES = {
    "今天天气真不错啊", "我们一起去公园玩", "他说明天会下雨的", "请问附近有地铁站",
    "这家餐厅味道很好", "我想买一张火车票", "周末打算在家休息", "请把这份文件收好",
}

local function char_count(s)
    if utf8 and utf8.len then
        local n = utf8.len(s)
        return n or -1
    end
    return #s / 3
end
for i, s in ipairs(LONG_SENTENCES) do
    assert(char_count(s) == 8, "long sentence " .. i .. " is not 8 characters")
end

local function round(x, digits)
    local m = 10 ^ (digits or 3)
    return math.floor(x * m + 0.5) / m
end

local function summarize(samples)
    local sorted = {}
    for i = 1, #samples do sorted[i] = samples[i] end
    table.sort(sorted)
    local n = #sorted
    local sum = 0
    for i = 1, n do sum = sum + sorted[i] end
    local function pct(p)
        local idx = math.ceil(p * n)
        if idx < 1 then idx = 1 end
        if idx > n then idx = n end
        return sorted[idx]
    end
    return {
        n = n, min = sorted[1], p50 = pct(0.50), p95 = pct(0.95), max = sorted[n], mean = sum / n,
    }
end

local function fmt_stats(s)
    return ("n=%d min=%.3f p50=%.3f p95=%.3f mean=%.3f max=%.3f"):format(s.n, s.min, s.p50, s.p95, s.mean, s.max)
end

local results = {backend = info.backend, startup_ms = round(startup_ms, 3), models = {}}
local failures = 0

local function measure(model_name, path)
    print(("== %s: %s =="):format(model_name, path))
    module.unload()
    local t0 = os.clock() * 1000.0
    local ok, err = module.load(path)
    local t1 = os.clock() * 1000.0
    assert(ok == true, "load failed: " .. tostring(err))
    local load_ms = t1 - t0

    local entry = { path = path, load_ms = round(load_ms, 3) }

    -- Cold first calls: model freshly loaded, prefix cache empty.
    local c0 = os.clock() * 1000.0
    local s_scores, s_elapsed = module.score(SHORT_CONTEXTS[1], SHORT_WORDS)
    local c1 = os.clock() * 1000.0
    assert(type(s_scores) == "table" and #s_scores == 6, "short cold score failed")
    local l0 = os.clock() * 1000.0
    local l_scores, l_elapsed = module.score(LONG_CONTEXTS[1], LONG_SENTENCES)
    local l1 = os.clock() * 1000.0
    assert(type(l_scores) == "table" and #l_scores == 8, "long cold score failed")
    entry.first_short = { wall_ms = round(c1 - c0, 3), elapsed_ms = round(s_elapsed, 3) }
    entry.first_long = { wall_ms = round(l1 - l0, 3), elapsed_ms = round(l_elapsed, 3) }
    entry.cold_start_ms = round(load_ms + (c1 - c0), 3) -- load + first short score, excludes process startup
    print(("COLD  %s load_ms=%.3f first_short_ms=%.3f (wall %.3f) first_long_ms=%.3f (wall %.3f) cold_start_ms=%.3f"):format(
        model_name, load_ms, s_elapsed, c1 - c0, l_elapsed, l1 - l0, entry.cold_start_ms))

    -- Warm-up (not measured): stabilise thread pool and prefix caches.
    module.score(SHORT_CONTEXTS[1], SHORT_WORDS)
    module.score(LONG_CONTEXTS[1], LONG_SENTENCES)

    local function run(label, n, fn)
        local samples = {}
        for i = 1, n do
            local scores, elapsed = fn(i)
            if type(scores) ~= "table" or type(elapsed) ~= "number" or elapsed ~= elapsed then
                failures = failures + 1
                print("FAIL  " .. label .. " iteration " .. i .. " returned no scores")
                return nil
            end
            samples[i] = elapsed
        end
        local s = summarize(samples)
        print(("HOT   %s/%s %s"):format(model_name, label, fmt_stats(s)))
        return s
    end

    local short_iters = iterations
    local long_iters = math.max(10, math.floor(iterations / 2))
    local short_cold_iters = math.max(10, math.floor(iterations / 2))
    local long_cold_iters = math.max(10, math.floor(iterations / 4))

    entry.hot = {}
    entry.hot.short_warm_prefix = run("short_warm_prefix", short_iters, function()
        return module.score(SHORT_CONTEXTS[1], SHORT_WORDS)
    end)
    entry.hot.long_warm_prefix = run("long_warm_prefix", long_iters, function()
        return module.score(LONG_CONTEXTS[1], LONG_SENTENCES)
    end)
    entry.hot.short_cold_prefix = run("short_cold_prefix", short_cold_iters, function(i)
        local ctx = SHORT_CONTEXTS[(i - 1) % #SHORT_CONTEXTS + 1] .. tostring(i)
        return module.score(ctx, SHORT_WORDS)
    end)
    entry.hot.long_cold_prefix = run("long_cold_prefix", long_cold_iters, function(i)
        local ctx = LONG_CONTEXTS[(i - 1) % #LONG_CONTEXTS + 1] .. tostring(i)
        return module.score(ctx, LONG_SENTENCES)
    end)

    -- Round stats for the JSON artefact.
    for _, key in ipairs({"short_warm_prefix", "long_warm_prefix", "short_cold_prefix", "long_cold_prefix"}) do
        local s = entry.hot[key]
        if s then
            for k, v in pairs(s) do
                if type(v) == "number" and k ~= "n" then s[k] = round(v, 3) end
            end
        end
    end
    results.models[model_name] = entry
end

if filter == "both" or filter == "small" then measure("small", small_model) end
if filter == "both" or filter == "desktop" then measure("desktop", desktop_model) end

-- Minimal deterministic JSON encoder (arrays and string-keyed maps only).
local function encode(v)
    local tv = type(v)
    if tv == "number" then
        if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%d", v) end
        return string.format("%.6g", v)
    elseif tv == "string" then
        return '"' .. v:gsub('[%c"\\]', function(c)
            if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" end
            return string.format("\\u%04x", c:byte())
        end) .. '"'
    elseif tv == "boolean" then
        return tostring(v)
    elseif tv == "table" then
        local is_array = #v > 0
        if is_array then
            local parts = {}
            for i = 1, #v do parts[i] = encode(v[i]) end
            return "[" .. table.concat(parts, ",") .. "]"
        else
            local keys = {}
            for k in pairs(v) do keys[#keys + 1] = k end
            table.sort(keys)
            local parts = {}
            for _, k in ipairs(keys) do parts[#parts + 1] = encode(tostring(k)) .. ":" .. encode(v[k]) end
            return "{" .. table.concat(parts, ",") .. "}"
        end
    end
    return "null"
end

local json_text = encode(results)
if json_out and json_out ~= "" then
    local f = assert(io.open(json_out, "wb"))
    f:write(json_text, "\n")
    f:close()
end
print("JSON  " .. json_text)
os.exit(failures == 0 and 0 or 1, true)

-- parity_compare.lua — compares two score dumps produced by score_dump.lua (e.g. AVX2 vs scalar).
--   luahost.exe tests\parity_compare.lua <dump-a> <dump-b> [max-relative-tolerance]
-- Passes when every (model, case) exists in both dumps with the same count and every score agrees
-- within max(1, |a|) * tolerance.

local path_a, path_b = arg[1], arg[2]
local tolerance = tonumber(arg[3] or "1e-4") or 1e-4
assert(path_a and path_b, "usage: parity_compare.lua dump-a dump-b [tolerance]")

local function load_dump(path)
    local map, order = {}, {}
    for line in assert(io.open(path, "rb")):lines() do
        if line ~= "" then
            local model, case, count, rest = line:match("^([^\t]+)\t([^\t]+)\t(%d+)\t(.*)$")
            assert(model, "malformed line in " .. path)
            local values = {}
            for token in rest:gmatch("%S+") do values[#values + 1] = tonumber(token) end
            local key = model .. "/" .. case
            map[key] = { count = tonumber(count), values = values }
            order[#order + 1] = key
        end
    end
    return map, order
end

local a, order = load_dump(path_a)
local b = load_dump(path_b)
local failures, compared, worst_rel, worst_abs, total_values = 0, 0, 0, 0, 0

for _, key in ipairs(order) do
    local x, y = a[key], b[key]
    if not y then
        failures = failures + 1
        print("FAIL  " .. key .. " missing from second dump")
    elseif x.count ~= y.count or #x.values ~= x.count or #y.values ~= y.count then
        failures = failures + 1
        print(("FAIL  %s count mismatch (%d vs %d)"):format(key, x.count, y.count))
    else
        local max_abs, max_rel = 0, 0
        for i = 1, x.count do
            local diff = math.abs(x.values[i] - y.values[i])
            local rel = diff / math.max(1, math.abs(x.values[i]))
            if diff > max_abs then max_abs = diff end
            if rel > max_rel then max_rel = rel end
        end
        if max_abs > worst_abs then worst_abs = max_abs end
        if max_rel > worst_rel then worst_rel = max_rel end
        compared = compared + 1
        total_values = total_values + x.count
        local ok = max_rel <= tolerance
        if not ok then failures = failures + 1 end
        print(("%s  %-16s n=%2d max_abs=%.3e max_rel=%.3e"):format(ok and "PASS" or "FAIL", key, x.count, max_abs, max_rel))
    end
end
for key in pairs(b) do
    if not a[key] then
        failures = failures + 1
        print("FAIL  " .. key .. " missing from first dump")
    end
end
print(("PARITY cases=%d values=%d tolerance=%.1e worst_abs=%.3e worst_rel=%.3e failures=%d"):format(compared, total_values, tolerance, worst_abs, worst_rel, failures))
os.exit(failures == 0 and 0 or 1, true)

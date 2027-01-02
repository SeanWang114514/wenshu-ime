-- prediction_capture.lua — 在 C++ nova_lm_filter 之前留一份引擎首候选快照。
-- 位置：nova_context 之后、nova_lm_filter 之前，同时准备有界的完整句备选。
-- nova_lm_filter 是「原地替换 taken[0]」；被替换掉的原首候选有时不在后续候选池里。
-- prediction_filter 只凭这里的快照补回基准，不从 nova_tree 造词。
local M = {}
local prediction_filter = require("prediction_filter")

local KEYS = {
  "prediction/baseline_text", "prediction/baseline_quality", "prediction/baseline_start",
  "prediction/baseline_end", "prediction/baseline_type", "prediction/baseline_comment",
  "prediction/baseline_preedit", "prediction/baseline_key", "prediction/baseline_raw",
  "prediction/baseline_context", "prediction/baseline_caret", "prediction/pre_native_top",
  "prediction/nova_text", "prediction/top", "prediction/source", "prediction/status",
  "prediction/sentences_prepared", "prediction/sentence_expanded",
}

local function call(obj, method, ...)
  local f = obj and obj[method]
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, obj, ...)
  if ok then return v end
  return nil
end

local function set(ctx, key, value)
  call(ctx, "set_property", key, value == nil and "" or tostring(value))
end

local function esc(v)
  return (tostring(v or ""):gsub("\31", "\\31"):gsub("|", "\\124"))
end

local function clear(ctx)
  for _, key in ipairs(KEYS) do set(ctx, key, "") end
  set(ctx, "prediction/captured", "0")
end

function M.func(input, env)
  local ctx = env and env.engine and env.engine.context
  if not ctx then
    for cand in input:iter() do yield(cand) end
    return
  end
  local it, state, ctrl = input:iter()
  local first = it(state, ctrl)
  if not first then
    clear(ctx)
    return
  end

  local raw = call(ctx, "get_input") or ctx.input or ""
  local context = call(ctx, "get_property", "nova_context/text") or ""
  if context == "-" then context = "" end
  local caret = call(ctx, "get_caret_pos") or ctx.caret_pos or ""

  local text = tostring(first.text or "")
  local quality = tostring(first.quality or 0)
  local start = tostring(first.start or 0)
  local finish = tostring(first._end or 0)
  local typ = tostring(first.type or "")
  local comment = tostring(first.comment or "")
  local preedit = tostring(first.preedit or "")

  set(ctx, "prediction/captured", "1")
  set(ctx, "prediction/session", tostring(ctx))
  set(ctx, "prediction/baseline_text", text)
  set(ctx, "prediction/baseline_quality", quality)
  set(ctx, "prediction/baseline_start", start)
  set(ctx, "prediction/baseline_end", finish)
  set(ctx, "prediction/baseline_type", typ)
  set(ctx, "prediction/baseline_comment", comment)
  set(ctx, "prediction/baseline_preedit", preedit)
  set(ctx, "prediction/baseline_raw", raw)
  set(ctx, "prediction/baseline_context", context)
  set(ctx, "prediction/baseline_caret", caret)
  set(ctx, "prediction/baseline_key", table.concat({
    esc(text), esc(quality), esc(start), esc(finish), esc(typ), esc(comment), esc(preedit),
  }, "|"))
  -- 给 badge 的“native 前 top”：C++ 改写之后这里仍是引擎原首候选。
  set(ctx, "prediction/pre_native_top", text)
  set(ctx, "prediction/nova_text", "")
  set(ctx, "prediction/top", text)
  set(ctx, "prediction/source", "rime")
  set(ctx, "prediction/status", "captured")

  local prefix = { first }
  ctrl = first
  while #prefix < 24 do
    local cand = it(state, ctrl)
    if not cand then break end
    prefix[#prefix + 1] = cand
    ctrl = cand
  end
  local prepared = prediction_filter.prepare_sentences(prefix, ctx, raw, env)
  for _, candidate in ipairs(prepared) do yield(candidate) end
  while true do
    local cand = it(state, ctrl)
    if not cand then break end
    yield(cand)
    ctrl = cand
  end
end

return M

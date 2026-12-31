local M = {}

function M.range(ctx, raw)
  local ok, start, finish = pcall(function()
    local segment = ctx.composition:back()
    return segment.start, segment._end
  end)
  if ok and type(start) == "number" and type(finish) == "number"
      and start >= 0 and finish > start and finish <= #raw then
    return start, finish
  end
  return 0, #raw
end

function M.selected_prefix(ctx, start)
  if start == 0 then return "" end
  local ok, text = pcall(function()
    local selected, position = {}, 0
    for _, segment in ipairs(ctx.composition:toSegmentation():get_segments()) do
      if segment.start >= start then break end
      if segment.start ~= position or segment._end > start
          or (segment.status ~= "kSelected" and segment.status ~= "kConfirmed") then
        return ""
      end
      local candidate = segment:get_selected_candidate()
      if not candidate or candidate.text == "" then return "" end
      selected[#selected + 1] = candidate.text
      position = segment._end
    end
    return position == start and table.concat(selected) or ""
  end)
  return ok and text or ""
end

return M

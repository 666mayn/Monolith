local Search = {}

function Search.smartCase(needle) return needle:find("%u") ~= nil end

function Search.run(files, read, needle, opts)
  opts = opts or {}
  local hits, info = {}, { files = 0, truncated = false, skipped = 0 }
  if not needle or needle == "" then return hits, info end
  local matchCase = opts.matchCase
  if matchCase == nil then matchCase = Search.smartCase(needle) end
  local nd = matchCase and needle or needle:lower()
  local max, maxBytes = opts.max or 500, opts.maxBytes or 1000000
  for _, path in ipairs(files) do
    local text = read(path)
    if not text or #text > maxBytes or text:find("%z") then
      info.skipped = info.skipped + 1
    else
      info.files = info.files + 1
      local ln = 0
      for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        ln = ln + 1
        local hay = matchCase and line or line:lower()
        local s = hay:find(nd, 1, true)
        if s then
          if #hits >= max then info.truncated = true; return hits, info end
          local shown = line:gsub("\r$", ""):gsub("^%s+", "")
          if #shown > 200 then shown = shown:sub(1, 200) .. "..." end
          hits[#hits + 1] = { file = path, line = ln, col = s - 1, text = shown }
        end
      end
    end
  end
  return hits, info
end

function Search.format(h) return ("%s:%d: %s"):format(h.file, h.line, h.text) end

return Search

local Errors = {}

local function normalize(file, root)
  file = file:gsub("\\", "/")
  if root then
    root = root:gsub("\\", "/"):gsub("/+$", "")
    if file:sub(1, #root + 1) == root .. "/" then file = file:sub(#root + 2) end
  end
  file = file:gsub("^%./", "")
  return file
end
Errors.normalize = normalize

local function parseLine(text, root)
  local t = text:match("^%s*(.-)%s*$")
  t = t:gsub("^[Ee]rror:%s*", ""):gsub("^lua:%s*", "")
  local file, ln, msg = t:match("^(.-):(%d+):%s*(.*)$")
  if not file or file == "" then return nil end
  local isChunk = file:match("^%[string") ~= nil
  return {
    file = isChunk and file or normalize(file, root),
    line = tonumber(ln),
    message = msg,
    raw = t,
    isChunk = isChunk,
  }
end

function Errors.parse(text, opts)
  local root = opts and opts.root
  local result = { entries = {}, frames = {}, primary = nil }
  for line in tostring(text or ""):gmatch("[^\n]+") do
    local e = parseLine(line, root)
    if e then
      result.entries[#result.entries + 1] = e
      if e.message:match("^in ") then
        result.frames[#result.frames + 1] = e
      elseif not result.primary then
        result.primary = e
      end
    end
  end
  if not result.primary then result.primary = result.entries[1] end
  return result
end

function Errors.syntaxCheck(source, name, opts)
  local loader = loadstring or load
  local fn, err = loader(source, "=" .. (name or "chunk"))
  if fn then return true end
  return false, parseLine(tostring(err), opts and opts.root) or { file = name, line = 1, message = tostring(err), raw = tostring(err) }
end

return Errors

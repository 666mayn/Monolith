-- ai/chunker.lua
-- Finds function boundaries in Lua source, for the AI Assistant's small-context requests.
-- PURE LUA: no `love`, no file I/O, no dependencies. Works on LuaJIT (5.1 syntax) and Lua 5.3.
--
--   local chunks, problems = Chunker.index(src)
--       chunks   = { {index, name, form, line_start, line_end, complete, parent, signature}, ... }
--                  in order of appearance (an outer function comes before the ones inside it).
--                  name  = "update" | "Player:hit" | "M.draw" | nil (an anonymous callback)
--                  form  = "function"  (function name() ... end)
--                          "local"     (local function name() ... end, or local name = function)
--                          "assigned"  (M.name = function() ... end)
--                          "field"     (a table field:  name = function() ... end,)
--                          "anon"      (any other function expression, e.g. a callback argument)
--                  complete = false when the function never got its `end` (line_end is then nil)
--                  parent   = index of the enclosing function chunk, or nil
--       problems = { {kind="unclosed", opener, line, fn_start} | {kind="stray_end", line}, ... }
--                  empty for any file the Lua compiler accepts.
--
--   Chunker.at(src, line)               -> the innermost NAMED complete function containing `line`
--   Chunker.repair_range(src, errmsg)   -> { line_start, line_end, how, guessed, ... } or nil
--                                          the range to hand the model for a compile or runtime error
--   Chunker.text(src, range)            -> the range's lines as one string (LF line endings)
--   Chunker.splice(src, range, newText) -> new source (keeps CRLF and the final newline), or nil, why
--
-- Nothing here changes a file. The caller does the reading, the validating and the writing.

local Chunker = {}

local KW = {}
for w in ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"):gmatch("%a+") do
  KW[w] = true
end

local function countNL(s) local _, n = s:gsub("\n", ""); return n end

-- Split into lines WITHOUT the "\n" (a "\r" from CRLF stays on the line).
-- Second result: true when the source ended with a newline.
local function split(src)
  local lines, n, pos = {}, 0, 1
  while true do
    local e = src:find("\n", pos, true)
    if not e then
      if pos <= #src then n = n + 1; lines[n] = src:sub(pos); return lines, false end
      return lines, true
    end
    n = n + 1; lines[n] = src:sub(pos, e - 1); pos = e + 1
  end
end

local function indentOf(line) return #line:match("^[ \t]*") end

--------------------------------------------------------------------------------------- tokenizer --
-- Words, punctuation, strings and numbers with their line numbers. Comments and the inside of
-- strings are skipped, so a keyword in a string or comment can never be miscounted.
local function tokenize(src)
  local toks, n = {}, 0
  local i, line, len = 1, 1, #src
  local function push(t, v, ln, pos) n = n + 1; toks[n] = { t = t, v = v, line = ln, pos = pos } end
  while i <= len do
    local c = src:sub(i, i)
    if c == "\n" then
      line = line + 1; i = i + 1
    elseif c == " " or c == "\t" or c == "\r" or c == "\f" or c == "\v" then
      i = i + 1
    elseif c == "-" and src:sub(i + 1, i + 1) == "-" then
      local eq = src:match("^%-%-%[(=*)%[", i)
      if eq then                                          -- --[==[ long comment ]==]
        local _, e = src:find("]" .. eq .. "]", i + 4 + #eq, true)
        local stop = e or len
        line = line + countNL(src:sub(i, stop))
        i = stop + 1
      else                                                -- -- line comment (newline handled next turn)
        i = src:find("\n", i, true) or (len + 1)
      end
    elseif c == '"' or c == "'" then
      local startLine, j, closed = line, i + 1, false
      while j <= len do
        local d = src:sub(j, j)
        if d == "\\" then
          local nx = src:sub(j + 1, j + 1)
          if nx == "\r" and src:sub(j + 2, j + 2) == "\n" then line = line + 1; j = j + 3
          elseif nx == "\n" then line = line + 1; j = j + 2
          else j = j + 2 end
        elseif d == c then closed = true; break
        elseif d == "\n" then break                       -- unterminated: stop at the line end
        else j = j + 1 end
      end
      push("string", nil, startLine, i)
      i = closed and (j + 1) or j
    elseif c == "[" and src:match("^%[=*%[", i) then      -- [==[ long string ]==]
      local eq = src:match("^%[(=*)%[", i)
      local _, e = src:find("]" .. eq .. "]", i + 2 + #eq, true)
      local stop = e or len
      push("string", nil, line, i)
      line = line + countNL(src:sub(i, stop))
      i = stop + 1
    elseif c:find("^[%a_\128-\255]") then
      local _, e = src:find("^[%w_\128-\255]+", i)
      push("name", src:sub(i, e), line, i)
      i = e + 1
    elseif c:find("^%d") then
      local _, e = src:find("^%d[%w_%.]*", i)
      push("number", src:sub(i, e), line, i)
      i = e + 1
    else
      local three, two = src:sub(i, i + 2), src:sub(i, i + 1)
      local v
      if three == "..." then v = three
      elseif two == ".." or two == "==" or two == "~=" or two == "<=" or two == ">=" or two == "::" then v = two
      else v = c end
      push("punct", v, line, i)
      i = i + #v
    end
  end
  return toks
end

local function isName(t) return t and t.t == "name" and not KW[t.v] end
local function isPunct(t, v) return t and t.t == "punct" and t.v == v end

-- `function a.b:c(` -> "a.b:c" (nil for an anonymous `function(`)
local function nameAfter(toks, idx)
  local t = toks[idx + 1]
  if not isName(t) then return nil end
  local name, j = t.v, idx + 2
  while (isPunct(toks[j], ".") or isPunct(toks[j], ":")) and isName(toks[j + 1]) do
    name = name .. toks[j].v .. toks[j + 1].v
    j = j + 2
  end
  return name
end

-- `x = function(`, `local x = function(`, `a.b = function(`, `{ f = function(` : look backwards.
-- Returns name, form, index of the token the statement starts at.
local function lvalueBefore(toks, idx)
  if not isPunct(toks[idx - 1], "=") then return nil end
  local j = idx - 2
  if not isName(toks[j]) then return nil end
  local name = toks[j].v
  while j - 2 >= 1 and (isPunct(toks[j - 1], ".") or isPunct(toks[j - 1], ":")) and isName(toks[j - 2]) do
    name = toks[j - 2].v .. toks[j - 1].v .. name
    j = j - 2
  end
  local before, form, startIdx = toks[j - 1], "assigned", j
  if before and before.t == "name" and before.v == "local" then form = "local"; startIdx = j - 1
  elseif isPunct(before, "{") or isPunct(before, ",") then form = "field" end
  return name, form, startIdx
end

------------------------------------------------------------------------------------------- scan --
local function scan(src)
  local toks = tokenize(src)
  local lines = split(src)
  local stack, chunks, problems = {}, {}, {}

  local function enclosingFn()
    for s = #stack, 1, -1 do
      if stack[s].chunkIdx then return stack[s].chunkIdx end
    end
    return nil
  end

  for idx = 1, #toks do
    local tk = toks[idx]
    if tk.t == "name" then
      local w = tk.v
      if w == "function" then
        local name, form, startIdx = nameAfter(toks, idx), nil, idx
        if name then
          form = "function"
          local p = toks[idx - 1]
          if p and p.t == "name" and p.v == "local" then form = "local"; startIdx = idx - 1 end
        else
          local n2, f2, s2 = lvalueBefore(toks, idx)
          if n2 then name, form, startIdx = n2, f2, s2 else form = "anon" end
        end
        local startLine = toks[startIdx].line
        local c = { index = #chunks + 1, name = name, form = form, line_start = startLine,
                    complete = false, parent = enclosingFn(),
                    signature = ((lines[tk.line] or ""):gsub("\r$", ""):gsub("^%s+", "")) }
        chunks[c.index] = c
        stack[#stack + 1] = { kind = "function", line = tk.line, chunkIdx = c.index, startLine = startLine }
      elseif w == "if" or w == "repeat" then
        stack[#stack + 1] = { kind = w, line = tk.line }
      elseif w == "for" or w == "while" then
        stack[#stack + 1] = { kind = w, line = tk.line, wantDo = true }
      elseif w == "do" then
        local top = stack[#stack]
        if top and top.wantDo then top.wantDo = false        -- the `do` of a for / while header
        else stack[#stack + 1] = { kind = "do", line = tk.line } end
      elseif w == "end" then
        local top = stack[#stack]
        if top and top.kind ~= "repeat" then
          stack[#stack] = nil
          if top.chunkIdx then
            local c = chunks[top.chunkIdx]
            c.line_end, c.complete = tk.line, true
          end
        else
          problems[#problems + 1] = { kind = "stray_end", line = tk.line }
        end
      elseif w == "until" then
        local top = stack[#stack]
        if top and top.kind == "repeat" then stack[#stack] = nil
        else problems[#problems + 1] = { kind = "stray_until", line = tk.line } end
      end
    end
  end

  for s = 1, #stack do                                       -- still open at the end of the file
    local fnStart
    for k = s, 1, -1 do
      if stack[k].startLine then fnStart = stack[k].startLine; break end
    end
    problems[#problems + 1] = { kind = "unclosed", opener = stack[s].kind, line = stack[s].line, fn_start = fnStart }
  end
  return chunks, problems
end

function Chunker.index(src) return scan(src) end

-- The innermost NAMED, complete function containing `line` (an anonymous callback hands the
-- request up to the named function around it). nil when the line is outside every function.
function Chunker.at(src, line)
  local chunks = scan(src)
  local best
  for i, c in ipairs(chunks) do
    if c.complete and c.line_start <= line and line <= c.line_end then
      if not best or c.line_start >= chunks[best].line_start then best = i end
    end
  end
  while best and not chunks[best].name do best = chunks[best].parent end
  return best and chunks[best] or nil, best
end

------------------------------------------------------------------------------------ repair range --
local function errLine(msg) return msg and tonumber(msg:match(":(%d+):")) or nil end
local function isBlockError(msg)
  return msg ~= nil and (msg:find("'end' expected", 1, true) or msg:find("<eof>", 1, true)
    or msg:find("'until' expected", 1, true)) and true or false
end

-- Where a function that never closed probably stops: the next line indented no deeper than its
-- header (that line is the function's `end` when it starts with `end`, otherwise the function
-- ended on the line before). Falls back to the last body line at the end of the file.
local function guessEnd(lines, start)
  local base, last = indentOf(lines[start] or ""), start
  for i = start + 1, #lines do
    local l = lines[i]
    if l:find("%S") and not l:find("^%s*%-%-") then
      if indentOf(l) <= base then
        if l:find("^%s*end[^%w_]") or l:find("^%s*end$") then return i end
        return last
      end
      last = i
    end
  end
  return last
end

-- The range of source to give the model for an error.
--   errmsg = the message Lua gave (runtime error, or the compile error from load / loadstring)
--   how    = "error_line" a runtime error: the named function around the reported line
--            "unclosed"   a function missing its `end` (guessed end, guessed = true)
--            "stray_end"  one `end` too many: from the function before it to the stray `end`
function Chunker.repair_range(src, errmsg)
  local chunks, problems = scan(src)
  local lines = split(src)
  local mline = errLine(errmsg)

  if errmsg ~= nil and not isBlockError(errmsg) and mline then
    local c = Chunker.at(src, mline)
    if c then return { line_start = c.line_start, line_end = c.line_end, how = "error_line", guessed = false, chunk = c } end
  end

  local closeAt = errmsg and tonumber(errmsg:match("to close '%a+' at line (%d+)")) or nil
  local pick
  for _, p in ipairs(problems) do
    if p.kind == "unclosed" and (not closeAt or p.line == closeAt) then
      pick = p
      if closeAt then break end
    end
  end
  if not pick then                                          -- the compiler's line is not one we saw open
    for _, p in ipairs(problems) do if p.kind == "unclosed" then pick = p end end
  end
  if pick then
    local start = pick.fn_start or pick.line
    return { line_start = start, line_end = guessEnd(lines, start), how = "unclosed", guessed = true, problem = pick }
  end

  for _, p in ipairs(problems) do
    if p.kind == "stray_end" then
      local prev
      for _, c in ipairs(chunks) do
        if c.complete and not c.parent and c.line_end < p.line and (not prev or c.line_end > prev.line_end) then prev = c end
      end
      return { line_start = prev and prev.line_start or p.line, line_end = p.line, how = "stray_end", guessed = true, problem = p }
    end
  end

  if mline then
    local c = Chunker.at(src, mline)
    if c then return { line_start = c.line_start, line_end = c.line_end, how = "error_line", guessed = false, chunk = c } end
  end
  return nil
end

------------------------------------------------------------------------------- text and splice --
function Chunker.text(src, range)
  local lines, out = split(src), {}
  for i = range.line_start, range.line_end do
    local s = (lines[i] or ""):gsub("\r$", "")
    out[#out + 1] = s
  end
  return table.concat(out, "\n")
end

-- Replace lines line_start..line_end with `newText`. Keeps the file's line endings and whether
-- it ended with a newline. Returns nil and a reason when the range does not fit the source.
function Chunker.splice(src, range, newText)
  local lines, endsNL = split(src)
  local a, b = range.line_start, range.line_end
  if type(a) ~= "number" or type(b) ~= "number" or a < 1 or b < a or b > #lines then
    return nil, "range out of bounds"
  end
  local crlf = false
  local firstNL = src:find("\n", 1, true)
  if firstNL and firstNL > 1 and src:sub(firstNL - 1, firstNL - 1) == "\r" then crlf = true end

  local rep = newText:gsub("\r\n", "\n"):gsub("\n+$", "")
  local repLines = split(rep)
  if #repLines == 0 then repLines = { "" } end
  if crlf then for i = 1, #repLines do repLines[i] = repLines[i] .. "\r" end end

  local out = {}
  for i = 1, a - 1 do out[#out + 1] = lines[i] end
  for i = 1, #repLines do out[#out + 1] = repLines[i] end
  for i = b + 1, #lines do out[#out + 1] = lines[i] end
  return table.concat(out, "\n") .. (endsNL and #out > 0 and "\n" or "")
end

return Chunker

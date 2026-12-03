-- tests/test_ai_chunker.lua : ai/chunker.lua, the function-boundary finder for the AI Assistant.
-- Pure Lua, no `love`. Run with LuaJIT (the runtime LÖVE uses):
--   luajit tests/test_ai_chunker.lua        (from the Monolith folder)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1
  else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end
local function has(n, text, needle) ok(n .. " (" .. tostring(needle) .. ")", tostring(text):find(needle, 1, true)) end

local Chunker = require("ai.chunker")
local compile = loadstring or load            -- LuaJIT / 5.1 has loadstring; 5.2+ has load(string)

local function compiles(src) local f, err = compile(src, "=input"); return f ~= nil, err end
local function byName(chunks, name) for _, c in ipairs(chunks) do if c.name == name then return c end end end
local function lines(...) return table.concat({ ... }, "\n") .. "\n" end

--------------------------------------------------------------------------------- forms and names --
do
  local src = lines(
    "local M = {}",                                           -- 1
    "function M.update(dt)",                                  -- 2
    "  return dt",                                            -- 3
    "end",                                                    -- 4
    "function M:hit(n)",                                      -- 5
    "  return n",                                             -- 6
    "end",                                                    -- 7
    "local function helper()",                                -- 8
    "  return 1",                                             -- 9
    "end",                                                    -- 10
    "local cb = function()",                                  -- 11
    "  return 2",                                             -- 12
    "end",                                                    -- 13
    "M.draw = function()",                                    -- 14
    "  return 3",                                             -- 15
    "end",                                                    -- 16
    "local T = {",                                            -- 17
    "  onHit = function(self)",                               -- 18
    "    return 4",                                           -- 19
    "  end,",                                                 -- 20
    "}",                                                      -- 21
    "table.sort(M, function(a, b) return a < b end)"          -- 22
  )
  local chunks, problems = Chunker.index(src)
  eq("clean file has no problems", #problems, 0)
  eq("seven functions found", #chunks, 7)
  local c = byName(chunks, "M.update")
  ok("function M.update found", c)
  eq("M.update form", c.form, "function"); eq("M.update start", c.line_start, 2); eq("M.update end", c.line_end, 4)
  c = byName(chunks, "M:hit")
  ok("method name keeps the colon", c); eq("M:hit lines", c.line_start .. "-" .. c.line_end, "5-7")
  c = byName(chunks, "helper")
  eq("local function form", c.form, "local"); eq("local function lines", c.line_start .. "-" .. c.line_end, "8-10")
  c = byName(chunks, "cb")
  eq("local x = function form", c.form, "local"); eq("local x = function starts at the `local` line", c.line_start, 11)
  c = byName(chunks, "M.draw")
  eq("assigned form", c.form, "assigned"); eq("assigned lines", c.line_start .. "-" .. c.line_end, "14-16")
  c = byName(chunks, "onHit")
  eq("table field form", c.form, "field"); eq("field lines", c.line_start .. "-" .. c.line_end, "18-20")
  local anon
  for _, ch in ipairs(chunks) do if not ch.name then anon = ch end end
  ok("callback argument is anonymous", anon); eq("anon form", anon.form, "anon"); eq("anon on one line", anon.line_start .. "-" .. anon.line_end, "22-22")
  eq("signature is the trimmed header line", byName(chunks, "onHit").signature, "onHit = function(self)")
  eq("complete flag", byName(chunks, "helper").complete, true)
end

------------------------------------------------------------------- keywords that must not count --
do
  local src = lines(
    "local function tricky()",                                -- 1
    "  local a = \"function end if while\"",                  -- 2
    "  local b = 'do end'",                                   -- 3
    "  -- end end end function",                              -- 4
    "  --[[ function x()",                                    -- 5
    "  end ]]",                                               -- 6
    "  local c = [==[ end ]] function ]==]",                  -- 7
    "  local d = \"quote \\\" end \"",                        -- 8
    "  return a, b, c, d",                                    -- 9
    "end",                                                    -- 10
    "local after = 1"                                         -- 11
  )
  local chunks, problems = Chunker.index(src)
  eq("keywords in strings and comments are ignored", #problems, 0)
  eq("one function", #chunks, 1)
  eq("it ends at its real end", chunks[1].line_end, 10)
end

------------------------------------------------------------------------------- block counting --
do
  local src = lines(
    "function busy(t)",                                       -- 1
    "  for i = 1, #t do",                                     -- 2
    "    while t[i] > 0 do",                                  -- 3
    "      t[i] = t[i] - 1",                                  -- 4
    "    end",                                                -- 5
    "  end",                                                  -- 6
    "  do",                                                   -- 7
    "    local x = 1",                                        -- 8
    "  end",                                                  -- 9
    "  repeat",                                               -- 10
    "    t[1] = t[1] + 1",                                    -- 11
    "  until t[1] > 3",                                       -- 12
    "  if t[1] then",                                         -- 13
    "    t[2] = 1",                                           -- 14
    "  elseif t[2] then",                                     -- 15
    "    t[3] = 1",                                           -- 16
    "  else",                                                 -- 17
    "    t[4] = 1",                                           -- 18
    "  end",                                                  -- 19
    "  for k, v in pairs(t) do print(k, v) end",              -- 20
    "  local inner = function() return 1 end",                -- 21
    "  return inner",                                         -- 22
    "end"                                                     -- 23
  )
  local chunks, problems = Chunker.index(src)
  eq("for/while/do/repeat/if all balance", #problems, 0)
  eq("busy ends on the last line", byName(chunks, "busy").line_end, 23)
  local inner = byName(chunks, "inner")
  eq("nested function knows its parent", inner.parent, byName(chunks, "busy").index)
  eq("nested function on one line", inner.line_start .. "-" .. inner.line_end, "21-21")
end

-- a `repeat` closes with `until`, never with `end`, and an `until` needs a `repeat`
do
  local _, problems = Chunker.index(lines("function a()", "  repeat", "    x = 1", "end"))
  local kinds = {}
  for _, p in ipairs(problems) do kinds[#kinds + 1] = p.kind end
  has("an `end` cannot close a repeat", table.concat(kinds, ","), "stray_end")
  _, problems = Chunker.index(lines("local x = 1", "until x"))
  eq("an `until` with no repeat is reported", problems[1] and problems[1].kind, "stray_until")
  _, problems = Chunker.index(lines("repeat", "  local x = 1", "until x"))
  eq("repeat ... until alone is fine", #problems, 0)
end

------------------------------------------------------------------------------------------ at() --
do
  local src = lines(
    "local x = 1",                                            -- 1
    "function outer()",                                       -- 2
    "  local function inner()",                               -- 3
    "    return 1",                                           -- 4
    "  end",                                                  -- 5
    "  table.sort(t, function(a, b)",                         -- 6
    "    return a < b",                                       -- 7
    "  end)",                                                 -- 8
    "  return inner",                                         -- 9
    "end",                                                    -- 10
    "local y = 2"                                             -- 11
  )
  local c = Chunker.at(src, 4)
  eq("a line in a nested named function picks the innermost one", c and c.name, "inner")
  c = Chunker.at(src, 7)
  eq("a line in an anonymous callback hands up to the named function", c and c.name, "outer")
  c = Chunker.at(src, 9)
  eq("a line in the outer body", c and c.name, "outer")
  eq("a line outside every function", Chunker.at(src, 1), nil)
  eq("the line after the end", Chunker.at(src, 11), nil)
  c = Chunker.at(src, 2)
  eq("the header line counts", c and c.name, "outer")
  c = Chunker.at(src, 10)
  eq("the closing end counts", c and c.name, "outer")
end

---------------------------------------------------------------------- runtime errors (error_line) --
do
  local src = lines(
    "function a()",                                           -- 1
    "  return 1",                                             -- 2
    "end",                                                    -- 3
    "function b(p)",                                          -- 4
    "  return p.stats.hp",                                    -- 5
    "end"                                                     -- 6
  )
  local r = Chunker.repair_range(src, "player.lua:5: attempt to index field 'stats' (a nil value)")
  ok("runtime error maps to a range", r)
  eq("runtime error range", r.line_start .. "-" .. r.line_end, "4-6")
  eq("runtime error how", r.how, "error_line"); eq("not a guess", r.guessed, false)
  r = Chunker.repair_range(src, "C:/Users/me/proj/player.lua:2: boom")
  eq("a Windows path still finds the line", r and r.line_start, 1)
  eq("an error outside any function gives nothing", Chunker.repair_range(lines("local x = nil", "x.y = 1"), "f.lua:2: boom"), nil)
end

-------------------------------------------------------------------------- syntax: missing an end --
do
  local src = lines(
    "local M = {}",                                           -- 1
    "function M.broken(x)",                                   -- 2
    "  if x then",                                            -- 3
    "    return 1",                                           -- 4
    "  end",                                                  -- 5
    "  return 2",                                             -- 6
    "",                                                       -- 7  (the function's `end` is missing)
    "function M.fine()",                                      -- 8
    "  return 3",                                             -- 9
    "end",                                                    -- 10
    "return M"                                                -- 11
  )
  local ok1, err = compiles(src)
  eq("fixture really fails to compile", ok1, false)
  local chunks, problems = Chunker.index(src)
  eq("scanner reports one unclosed block", #problems, 1)
  eq("it is a function that opened on line 2", problems[1].kind .. ":" .. problems[1].line, "unclosed:2")
  eq("the incomplete function is flagged", byName(chunks, "M.broken").complete, false)
  eq("the incomplete function has no end line", byName(chunks, "M.broken").line_end, nil)
  eq("the function after it is still complete", byName(chunks, "M.fine").complete, true)
  local r = Chunker.repair_range(src, err)
  ok("repair range for a missing end", r)
  eq("how", r.how, "unclosed"); eq("it is a guess", r.guessed, true)
  eq("range covers only the broken function", r.line_start .. "-" .. r.line_end, "2-6")
  r = Chunker.repair_range(src, nil)
  eq("also works with no error message at all", r and (r.line_start .. "-" .. r.line_end), "2-6")
  -- splicing a corrected function back in makes the file compile
  local fixed = Chunker.splice(src, { line_start = 2, line_end = 6 }, lines(
    "function M.broken(x)", "  if x then", "    return 1", "  end", "  return 2", "end"))
  eq("the corrected file compiles", (compiles(fixed)), true)
end

do -- the missing end is for an `if` inside the function: the function is what stays open
  local src = lines(
    "function a(x)",                                          -- 1
    "  if x then",                                            -- 2
    "    return 1",                                           -- 3
    "end",                                                    -- 4  closes the `if`, not the function
    "",                                                       -- 5
    "function b()",                                           -- 6
    "  return 2",                                             -- 7
    "end"                                                     -- 8
  )
  local _, err = compiles(src)
  local r = Chunker.repair_range(src, err)
  ok("range found", r)
  eq("starts at the function header", r.line_start, 1)
end

do -- every function is missing its end and everything sits at one indent level
  local src = lines("function a()", "  return 1", "function b()", "  return 2")
  local _, err = compiles(src)
  local r = Chunker.repair_range(src, err)
  ok("a range is still produced", r)
  eq("it never runs past the end of the file", r.line_end <= 4, true)
end

------------------------------------------------------------------------- syntax: one end too many --
do
  local src = lines(
    "function first()",                                       -- 1
    "  return 1",                                             -- 2
    "end",                                                    -- 3
    "function second(x)",                                     -- 4
    "  if x then",                                            -- 5
    "    return 1",                                           -- 6
    "  end",                                                  -- 7
    "end",                                                    -- 8
    "end",                                                    -- 9  stray
    "function third()",                                       -- 10
    "  return 3",                                             -- 11
    "end"                                                     -- 12
  )
  local ok1, err = compiles(src)
  eq("fixture really fails to compile", ok1, false)
  local _, problems = Chunker.index(src)
  eq("one stray end", #problems, 1)
  eq("stray end kind and line", problems[1].kind .. ":" .. problems[1].line, "stray_end:9")
  local r = Chunker.repair_range(src, err)
  ok("repair range for a stray end", r)
  eq("how", r.how, "stray_end")
  eq("range runs from the function before it to the stray end", r.line_start .. "-" .. r.line_end, "4-9")
end

------------------------------------------------------------------ other compile errors fall back --
do
  local src = lines("function a()", "  local x = = 1", "end", "function b()", "  return 1", "end")
  local ok1, err = compiles(src)
  eq("fixture really fails to compile", ok1, false)
  local r = Chunker.repair_range(src, err)
  ok("a non-block syntax error uses the error line", r)
  eq("how", r.how, "error_line"); eq("range is the function with the bad line", r.line_start .. "-" .. r.line_end, "1-3")
end

--------------------------------------------------------------------------------- text and splice --
do
  local src = lines("local a = 1", "function f()", "  return a", "end", "local b = 2")
  local r = { line_start = 2, line_end = 4 }
  eq("text returns the lines of the range", Chunker.text(src, r), "function f()\n  return a\nend")
  local out = Chunker.splice(src, r, "function f()\n  return a + 1\nend\n")
  eq("splice replaces the range", out, lines("local a = 1", "function f()", "  return a + 1", "end", "local b = 2"))
  eq("a trailing newline in the replacement is not doubled", select(2, out:gsub("\n\n", "")), 0)
  out = Chunker.splice(src, r, "function f() return 0 end")
  eq("a replacement may be shorter", out, lines("local a = 1", "function f() return 0 end", "local b = 2"))
  out = Chunker.splice(src, r, "function f()\n  local z = 1\n  local y = 2\n  return z + y\nend")
  eq("a replacement may be longer", select(2, out:gsub("\n", "")), 7)
  eq("untouched lines stay byte for byte", out:sub(1, 12), "local a = 1\n")
  local n1, why = Chunker.splice(src, { line_start = 3, line_end = 99 }, "x")
  eq("range past the end is refused", n1, nil); ok("with a reason", why)
  n1 = Chunker.splice(src, { line_start = 4, line_end = 2 }, "x")
  eq("backwards range is refused", n1, nil)
  n1 = Chunker.splice(src, { line_start = 0, line_end = 2 }, "x")
  eq("line 0 is refused", n1, nil)

  -- no final newline stays that way
  local noNL = "local a = 1\nfunction f()\n  return a\nend"
  out = Chunker.splice(noNL, { line_start = 2, line_end = 4 }, "function f() return 2 end")
  eq("no final newline is kept", out, "local a = 1\nfunction f() return 2 end")

  -- CRLF files (Windows) stay CRLF
  local crlf = src:gsub("\n", "\r\n")
  eq("text() hides the carriage returns", Chunker.text(crlf, r), "function f()\n  return a\nend")
  out = Chunker.splice(crlf, r, "function f()\n  return a + 1\nend")
  eq("CRLF is kept", out, (lines("local a = 1", "function f()", "  return a + 1", "end", "local b = 2"):gsub("\n", "\r\n")))
  eq("no bare LF appears in a CRLF file", select(2, out:gsub("[^\r]\n", "")), 0)
  local cchunks = Chunker.index(crlf)
  eq("chunk lines are the same in a CRLF file", cchunks[1].line_start .. "-" .. cchunks[1].line_end, "2-4")
  eq("signature has no carriage return", cchunks[1].signature, "function f()")
  local crsrc = lines("function broken()", "  return 1", "", "function ok()", "end"):gsub("\n", "\r\n")
  local rr = Chunker.repair_range(crsrc, nil)
  eq("guessing the end works on CRLF too", rr and (rr.line_start .. "-" .. rr.line_end), "1-2")
end

-------------------------------------------------------------- the real project files, as a fuzz --
-- Every file here compiles, so the scanner must report no problems, find every function complete,
-- nest children inside parents, and each plain named function must compile on its own.
do
  local files = { "code/buffer.lua", "code/lexer.lua", "code/view.lua", "code/init.lua", "code/complete.lua",
    "code/search.lua", "code/errors.lua", "code/console.lua", "code/workspace.lua",
    "suite/shell.lua", "suite/runner.lua", "suite/build.lua", "suite/explorer.lua", "suite/popout.lua",
    "libs/hotagent.lua", "libs/multidisplay/net.lua", "libs/multidisplay/dock.lua", "libs/multidisplay/sync.lua",
    "ai/chunker.lua" }
  local checked, fnCount = 0, 0
  for _, path in ipairs(files) do
    local f = io.open(path, "rb")
    if f then
      local src = f:read("*a"); f:close()
      if compiles(src) then
        checked = checked + 1
        local chunks, problems = Chunker.index(src)
        eq(path .. ": no problems", #problems, 0)
        local allComplete, nestOK = true, true
        for _, c in ipairs(chunks) do
          fnCount = fnCount + 1
          if not c.complete then allComplete = false end
          if c.complete and c.parent then
            local p = chunks[c.parent]
            if not (p.line_start <= c.line_start and c.line_end <= p.line_end) then nestOK = false end
          end
        end
        eq(path .. ": every function is complete", allComplete, true)
        eq(path .. ": children sit inside their parents", nestOK, true)
        local plainOK, firstBad = true, nil
        for _, c in ipairs(chunks) do
          if c.complete and c.name and (c.form == "function" or c.form == "local") then
            local text = Chunker.text(src, c)
            local first, last = text:match("^[^\n]*"), text:match("[^\n]*$")
            local standalone = first:find("^%s*function%s") or first:find("^%s*local%s+function%s")
            if standalone and last:find("^%s*end%s*$") then
              local good = compiles(text)
              if not good then plainOK = false; firstBad = firstBad or (c.name .. " @" .. c.line_start) end
            end
          end
        end
        eq(path .. ": each plain named function compiles alone" .. (firstBad and (" (" .. firstBad .. ")") or ""), plainOK, true)
      end
    end
  end
  ok("the fuzz covered real files", checked >= 5)
  ok("and plenty of functions", fnCount >= 50)
end

print(("test_ai_chunker: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

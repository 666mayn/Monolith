-- tests/test_edge_case_guards.lua : one section per edge-case fix (v0.0.8 Patch 4 audit follow-up): non-string writes with CRLF files, output-folder
-- normalising, whole-group undo trimming, Windows names, readLog and scan-cache caps. Every check FAILED before its fix.
-- Mocked LOVE over a real temp folder.   texlua tests/test_edge_case_guards.lua   (from the Monolith folder; Linux/macOS)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local ROOT = "/tmp/monolith_edge_case_guards_test"
os.execute(("rm -rf %s && mkdir -p %s/my_projects/game %s/save %s/ultimate_ui/exports"):format(ROOT, ROOT, ROOT, ROOT))
local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local s = f:read("a"); f:close(); return s end
local function put(path, text) local f = assert(io.open(path, "wb")); f:write(text); f:close() end
local function isDir(p) local r = os.execute(("[ -d '%s' ]"):format(p)); return r == true or r == 0 end

local SRC = ROOT                                   -- what love.filesystem.getSource() answers (changed by some tests)
local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end }
local gstub = setmetatable({ newFont = function() return font end, getFont = function() return font end },
  { __index = function() return function() end end })
love = {
  graphics = gstub,
  system = { getOS = function() return "Linux" end, setClipboardText = function() end, getClipboardText = function() return "" end },
  timer = { getTime = function() return 100 end },
  keyboard = { isDown = function() return false end },
  filesystem = {
    getSource = function() return SRC end, getSaveDirectory = function() return ROOT .. "/save" end,
    getInfo = function(p)
      local full = ROOT .. "/" .. p
      if isDir(full) then return { type = "directory" } end
      local f = io.open(full, "rb")
      if f then local size = f:seek("end"); f:close(); return { type = "file", modtime = 1, size = size } end
    end,
    read = function(p) return slurp(ROOT .. "/" .. p) end,
    write = function() return true end,
    getDirectoryItems = function(d)
      local out, h = {}, io.popen(("ls -1 '%s/%s' 2>/dev/null"):format(ROOT, d))
      for l in h:lines() do out[#out + 1] = l end h:close() return out
    end,
  },
}
utf8 = utf8 or require("tests.utf8_shim")   -- stock luajit has no utf8; LOVE (and Lua 5.3+) do
package.loaded.utf8 = package.loaded.utf8 or utf8                      -- so a code-under-test `require("utf8")` finds it too
local glue = require("suite.glue")
glue.setFontSize(16)
assert(glue.setProject("game"))
local G = ROOT .. "/my_projects/game/"

------------------------------------------------ 1. non-string bodies, CRLF file open --
put(G .. "crlf.lua", "a\r\nb\r\n")
glue.fs.read("crlf.lua")
for _, bad in ipairs({ "nil", "number", "table", "boolean" }) do
  local v = ({ ["nil"] = nil, number = 42, table = { "x" }, boolean = true })[bad]
  local called, r, err = pcall(glue.fs.write, "crlf.lua", v)
  ok("CRLF project file: a " .. bad .. " body does not throw", called)
  eq("... it is refused", r, nil)
  ok("... with a reason", type(err) == "string")
  eq("... and the file is untouched", slurp(G .. "crlf.lua"), "a\r\nb\r\n")
end
ok("a good body still keeps CRLF", glue.fs.write("crlf.lua", "a\nb\nc\n"))
eq("... on disk", slurp(G .. "crlf.lua"), "a\r\nb\r\nc\r\n")
-- the exports: branch
put(ROOT .. "/ultimate_ui/exports/x.lua", "p\r\nq\r\n")
glue.fs.read("exports:x.lua")
for _, bad in ipairs({ "nil", "number", "table" }) do
  local v = ({ ["nil"] = nil, number = 7, table = {} })[bad]
  local called, r, err = pcall(glue.fs.write, "exports:x.lua", v)
  ok("CRLF exports file: a " .. bad .. " body does not throw", called)
  eq("... it is refused", r, nil)
  ok("... with a reason", type(err) == "string")
  eq("... and the file is untouched", slurp(ROOT .. "/ultimate_ui/exports/x.lua"), "p\r\nq\r\n")
end
ok("exports: a good body still keeps CRLF", glue.fs.write("exports:x.lua", "p\nq\nr\n"))
eq("... on disk", slurp(ROOT .. "/ultimate_ui/exports/x.lua"), "p\r\nq\r\nr\r\n")

------------------------------------------------ 2. output folders are normalized first --
local function refused(label, dir) eq("output dir refused: " .. label, (glue.checkOutputDir(dir)), nil) end
local function allowed(label, dir) eq("output dir allowed: " .. label, glue.checkOutputDir(dir), true) end
refused("doubled slash", ROOT .. "//suite")
refused("/./ segment", ROOT .. "/./suite")
refused("trailing /.", ROOT .. "/suite/.")
refused("doubled slash after the folder", ROOT .. "/suite//code")
refused("/./ then trailing slash", ROOT .. "/./suite/")
refused("many slashes and dots", ROOT .. "///././/suite///./code//")
refused("backslashes", (ROOT .. "/suite"):gsub("/", "\\"))
refused("backslash and dot", ROOT:gsub("/", "\\") .. "\\.\\suite")
refused("the root with a trailing dot", ROOT .. "/.")
refused("the root with doubled trailing slash", ROOT .. "//")
refused(".. is still refused", ROOT .. "/build/../suite")
allowed("build/ with doubled slashes", ROOT .. "//build//game")
allowed("build/ with /./", ROOT .. "/./build/./game")
allowed("my_projects with trailing slashes", ROOT .. "/my_projects/game//")
allowed("a sibling that only shares the prefix", ROOT .. "_other/out")
allowed("a sibling that only shares the prefix, doubled slash", ROOT .. "_other//./out")
allowed("a longer sibling name", ROOT .. "suite")
allowed("outside Monolith entirely", "/tmp//monolith_edge_case_guards_elsewhere/./out/")
-- the Monolith root itself written sloppily
SRC = ROOT .. "//"
refused("root with trailing slashes (suite)", ROOT .. "/suite")
SRC = ROOT .. "/./"
refused("root with a /./ tail (suite)", ROOT .. "/suite")
allowed("root with a /./ tail (build)", ROOT .. "/build/x")
SRC = ROOT:gsub("/", "//")
refused("root with doubled slashes (suite)", ROOT .. "/suite")
SRC = ROOT

------------------------------------------------ 3. Windows names --
local function nameRefused(n) eq("name refused: " .. n, glue.fileName(n), nil) end
local function nameKept(n) eq("name kept: " .. n, glue.fileName(n), n) end
nameRefused("CONIN$.lua")
nameRefused("conout$.txt")
nameRefused("CONIN$")                       -- no extension: ".lua" is added, still a device
nameRefused("sub/CONOUT$.lua")
nameRefused("COM\194\185.lua")              -- COM superscript one
nameRefused("com\194\178.txt")
nameRefused("COM\194\179")
nameRefused("lpt\194\185.lua")
nameRefused("LPT\194\178.md")
nameRefused("lpt\194\179.lua")
nameRefused("con .lua")                     -- trailing space before the dot: Windows strips it, it is CON
nameRefused("con  .lua")
nameRefused("nul .txt")
nameRefused("scripts/aux .lua")
nameRefused("com1 .lua")
nameRefused("lpt9 .txt")
nameRefused("CONIN$ .lua")
nameKept("console.lua")
nameKept("com10.lua")
nameKept("lpt10.txt")
nameKept("conin.lua")
nameKept("my con.lua")                      -- a space INSIDE a name is fine
nameKept("a$b.lua")
nameKept("com.lua")
nameKept("COM\194\180.lua")                 -- acute accent, not a superscript digit
eq("writeFile refuses con .lua", (glue.writeFile("game", "con .lua", "x")), nil)
eq("relPath refuses CONOUT$", glue.relPath("CONOUT$.lua"), nil)
eq("project names: still refuse con", (glue.createProject("con")), nil)
ok("project names: console is fine", glue.createProject("console"))

------------------------------------------------ 4. undo groups are trimmed whole --
local Buffer = require("code.buffer")
local CAP = Buffer.UNDO_MAX_BYTES
local function groupsOf(b)                      -- ordered list of {gid, count} runs on the undo stack
  local runs = {}
  for _, e in ipairs(b.undoStack) do
    local r = runs[#runs]
    if r and r.gid == e.group then r.n = r.n + 1 else runs[#runs + 1] = { gid = e.group, n = 1 } end
  end
  return runs
end
local function realSum(b) local s = 0; for _, e in ipairs(b.undoStack) do s = s + #e.old + #e.new end return s end

do -- the measured case: one grouped edit bigger than the cap must not be cut in half
  Buffer.UNDO_MAX_BYTES = 100
  local b = Buffer.new("")
  b:insert(string.rep("x", 30), "paste")                  -- an older, separate step
  local before = b:getText()
  b:beginGroup()
  for i = 1, 4 do b:insert(string.rep(string.char(96 + i), 30), "paste") end   -- 4 x 30 chars in ONE group
  b:endGroup()
  local runs = groupsOf(b)
  eq("the newest group is kept whole", runs[#runs].n, 4)
  eq("... the older group was dropped as a whole", #runs, 1)
  eq("... byte count in step", b.undoBytes, realSum(b))
  ok("one undo reverts the WHOLE grouped edit", b:undo())
  eq("... back to the text before the group", b:getText(), before)
  ok("... one redo restores all of it", b:redo())
  eq("... all 120 chars", #b:getText(), 150)
  Buffer.UNDO_MAX_BYTES = CAP
end

do -- several groups: whatever remains is whole groups only
  Buffer.UNDO_MAX_BYTES = 200
  local b = Buffer.new("")
  local sizes = {}
  for g = 1, 12 do
    b:beginGroup()
    local n = 1 + g % 4
    for i = 1, n do b:insert(string.rep("z", 20), "paste") end
    b:endGroup()
    sizes[#sizes + 1] = n
  end
  local runs = groupsOf(b)
  local whole = true
  for _, r in ipairs(runs) do
    local g = r.gid
    -- group ids are 1.. in creation order here, so group g was built with 1 + g % 4 entries
    if r.n ~= 1 + g % 4 then whole = false end
  end
  ok("every remaining group has all its entries", whole)
  ok("the byte cap is respected (apart from the newest group)", b.undoBytes <= 200 + 20 * 4)
  eq("... byte count in step", b.undoBytes, realSum(b))
  ok("the newest group is the last one made", runs[#runs].gid == groupsOf(b)[#runs].gid and runs[#runs].n == 1 + 12 % 4)
  Buffer.UNDO_MAX_BYTES = CAP
end

do -- the 5000-step count cap also trims whole groups
  local b = Buffer.new("")
  b:beginGroup(); for i = 1, 3 do b:insert("g", "paste") end; b:endGroup()
  local first = b.undoStack[1].group
  for i = 1, 4999 do b:insert("s", "paste"); b.noMerge = true end
  local st1 = b.undoStack[1]
  ok("the oldest group is gone as a whole (no leftover entries)", st1.group ~= first)
  ok("the stack is at or under the cap", #b.undoStack <= 5000)
  eq("... byte count in step", b.undoBytes, realSum(b))
end

do -- randomized: the capped buffer's stack is always a WHOLE-GROUP suffix of an uncapped twin's, byte count exact
  local caps = { 1, 40, 200, 1000, CAP }
  local bad = 0
  for _, cap in ipairs(caps) do
    for seed = 1, 12 do
      math.randomseed(seed * 7919 + cap)
      Buffer.UNDO_MAX_BYTES = cap
      local real = Buffer.new("start\n")
      Buffer.UNDO_MAX_BYTES = math.huge
      local twin = Buffer.new("start\n")
      local function both(fn)
        Buffer.UNDO_MAX_BYTES = cap; fn(real)
        Buffer.UNDO_MAX_BYTES = math.huge; fn(twin)
      end
      local function str(n) local t = {} for i = 1, n do t[i] = string.char(97 + math.random(0, 25)) end return table.concat(t) end
      for step = 1, 250 do
        local op, a, b2 = math.random(1, 11), math.random(1, 40), math.random(1, 3)
        local s = str(a)
        if op == 1 then both(function(b) b:typeChar(s:sub(1, 1)) end)
        elseif op == 2 then both(function(b) b:insert(s, "paste") end)
        elseif op == 3 then both(function(b) b:insert(s .. "\n" .. s, "paste") end)
        elseif op == 4 then both(function(b) b:backspace() end)
        elseif op == 5 then
          local parts = {}; for i = 1, b2 + 1 do parts[i] = str(math.random(1, 25)) end
          both(function(b) b:beginGroup(); for i = 1, #parts do b:insert(parts[i], "paste") end; b:endGroup() end)
        elseif op == 6 then if #real.undoStack > 0 then both(function(b) b:undo() end) end
        elseif op == 7 then both(function(b) b:redo() end)
        elseif op == 8 then local whole = str(math.random(1, 60)) .. "\n" .. str(5); both(function(b) b:setTextUndoable(whole) end)
        elseif op == 9 then both(function(b) b:newline() end)
        elseif op == 10 then both(function(b) b:markSaved() end)
        else both(function(b) b:docEnd() end) end
        if #real.undoStack == 0 and #twin.undoStack > 0 then          -- nothing left to undo here: resync the twin
          both(function(b) b:setText(b:getText()) end)
        end
        -- invariants
        local sum = realSum(real)
        if real.undoBytes ~= sum then bad = bad + 1; print(("  byte count off: cap %d seed %d step %d (%d vs %d)"):format(cap, seed, step, real.undoBytes, sum)) end
        if real:getText() ~= twin:getText() then bad = bad + 1; print(("  texts differ: cap %d seed %d step %d"):format(cap, seed, step)); break end
        local rs, ts = real.undoStack, twin.undoStack
        local off = #ts - #rs
        local isSuffix = off >= 0
        if isSuffix then
          for i = 1, #rs do
            local x, y = rs[i], ts[off + i]
            if x.group ~= y.group or x.old ~= y.old or x.new ~= y.new then isSuffix = false break end
          end
        end
        if not isSuffix then bad = bad + 1; print(("  not a suffix: cap %d seed %d step %d"):format(cap, seed, step)); break end
        if off > 0 and #rs > 0 and ts[off].group == rs[1].group then      -- the cut fell INSIDE a group
          bad = bad + 1; print(("  cut a group in half: cap %d seed %d step %d"):format(cap, seed, step)); break
        end
        if cap >= 1000 and #rs > 0 and real.undoBytes > cap + 400 then
          bad = bad + 1; print(("  over the cap: cap %d seed %d step %d (%d)"):format(cap, seed, step, real.undoBytes)); break
        end
      end
    end
  end
  Buffer.UNDO_MAX_BYTES = CAP
  eq("randomized undo trimming: no broken invariant over 5 caps x 12 seeds x 250 steps", bad, 0)
end

------------------------------------------------ 5a. Runner.readLog reads a bounded amount per poll --
local Runner = require("suite.runner")
ok("Runner.MAX_READ_BYTES is a sane number", type(Runner.MAX_READ_BYTES) == "number" and Runner.MAX_READ_BYTES >= 4096 and Runner.MAX_READ_BYTES <= 1048576)
do
  local logp = ROOT .. "/save/spam.log"
  local line = string.rep("spam spam spam ", 6) .. "\n"                       -- 91 bytes
  local total = math.ceil((Runner.MAX_READ_BYTES or 65536) * 3.5 / #line) * #line
  put(logp, string.rep(line, total / #line))
  local job = { log = logp, offset = 0 }
  local polls, got, biggest = 0, {}, 0
  repeat
    local t = Runner.readLog(job)
    polls = polls + 1
    if #t > biggest then biggest = #t end
    got[#got + 1] = t
    if #t > 0 then
      ok("poll " .. polls .. " ends on a line boundary", t:sub(-1) == "\n")
    end
  until t == "" or polls > 50
  ok("no poll returned more than the cap", biggest <= (Runner.MAX_READ_BYTES or 65536))
  ok("it took several polls", polls >= 4)
  eq("nothing was lost or repeated", table.concat(got), slurp(logp))
  eq("the offset reached the end", job.offset, #slurp(logp))
end
do -- the exit line is still noticed when it arrives after a big backlog, and when the chunk edge cuts through it
  local logp, pidp = ROOT .. "/save/spam2.log", ROOT .. "/save/spam2.pid"
  local cap = Runner.MAX_READ_BYTES or 65536
  put(pidp, "4242\n")
  put(logp, string.rep("x", cap - 10) .. "[monolith] game exited (code 0)\n")      -- one giant line, marker cut by the edge
  local job = { log = logp, pid = pidp, offset = 0 }
  local n = 0
  repeat local t = Runner.readLog(job); n = n + 1 until t == "" or n > 10
  ok("an exit line cut by the chunk edge is still seen", job.exited)
  ok("... and the pid file is dropped", not slurp(pidp))
end
do -- a giant single line is still delivered in bounded pieces
  local logp = ROOT .. "/save/giant.log"
  local cap = Runner.MAX_READ_BYTES or 65536
  put(logp, string.rep("g", cap * 2 + 5))
  local job = { log = logp, offset = 0 }
  local a, b, c = Runner.readLog(job), Runner.readLog(job), Runner.readLog(job)
  ok("pieces are bounded", #a <= cap and #b <= cap and #c <= cap)
  eq("... and complete", #a + #b + #c, cap * 2 + 5)
end

------------------------------------------------ 5b. autocomplete scan cache is bounded by size too --
local Complete = require("code.complete")
ok("Complete exposes its size cap", type(Complete.SCAN_CACHE_MAX_BYTES) == "number")
Complete.clearScanCache()
do
  local cap = Complete.SCAN_CACHE_MAX_BYTES or 2097152
  local big = {}
  for i = 1, 6 do big[i] = ("local v%d = 1\n"):format(i) .. string.rep("-- padding padding padding padding\n", math.floor(cap / 35 / 3)) end   -- 6 texts of ~cap/3 each
  for i = 1, 6 do Complete.candidates("v", nil, { live = { big[i], "local other = 2\n" }, limit = 5 }) end
  local count, bytes = Complete.scanCacheStats()
  ok("scanCacheStats exists", count ~= nil)
  ok("the cache holds no more than the byte cap (" .. tostring(bytes) .. ")", bytes and bytes <= cap)
  ok("... and no more than 8 entries", count and count <= 8)
  local huge = string.rep("local q = 1\n", math.floor(cap / 11) + 100)
  Complete.candidates("q", nil, { live = { huge, "x = 1\n" }, limit = 5 })
  local _, bytes2 = Complete.scanCacheStats()
  ok("a single text larger than the cap is not kept at all", bytes2 <= cap)
  -- still correct and still cached for normal sizes
  Complete.clearScanCache()
  local items = Complete.candidates("hel", nil, { live = { "local hello_world = 1\n" }, limit = 5 })
  local found = false
  for _, it in ipairs(items) do if it.text == "hello_world" then found = true end end
  ok("results are unchanged", found)
  local c3 = Complete.scanCacheStats()
  ok("a small text is cached", c3 >= 1)
end

------------------------------------------------ 6. the stray global "_" in the lexer --
do
  local before = rawget(_G, "_")
  _G._ = nil
  local Lexer = require("code.lexer")
  Lexer.lexLine("return 0x1F + 0x1p4 + 3.5e2 + 10LL", nil)      -- both number branches (hex, decimal)
  Lexer.lexLine("local n = 42.5e-3", nil)
  eq("lexing leaves no global _ behind", rawget(_G, "_"), nil)
  _G._ = before
end

------------------------------------------------ 7. Map.writeFile plain fallback is atomic --
do
  local Map = require("map2d.map")
  Map.io = nil
  local dir = ROOT .. "/mapout"
  os.execute("mkdir -p " .. dir)
  -- pure Lua (no love at all)
  local savedLove = love
  love = nil
  put(dir .. "/a.lua", "ORIGINAL")
  local okw, where = Map.writeFile(dir .. "/a.lua", "NEW")
  eq("plain write works", okw, true)
  eq("... the new text", slurp(dir .. "/a.lua"), "NEW")
  eq("... no temp file left", slurp(dir .. "/a.lua.monolith-tmp"), nil)
  os.execute("mkdir -p " .. dir .. "/b.lua.monolith-tmp")              -- the temp name is taken by a folder: cannot be created
  put(dir .. "/b.lua", "KEEP")
  local r1, e1 = Map.writeFile(dir .. "/b.lua", "OVERWRITE")
  eq("a temp file that cannot be created fails the save", r1, false)
  eq("... and the original is intact (it used to be emptied first)", slurp(dir .. "/b.lua"), "KEEP")
  os.execute("mkdir -p " .. dir .. "/c.lua")
  local r2 = Map.writeFile(dir .. "/c.lua", "x")
  eq("a folder at the target fails", r2, false)
  ok("... and survives", isDir(dir .. "/c.lua"))
  eq("... and leaves no temp file", slurp(dir .. "/c.lua.monolith-tmp"), nil)
  eq("a nil body is still refused", (Map.writeFile(dir .. "/d.lua", nil)), false)
  eq(".. is still refused", (Map.writeFile(dir .. "/../d.lua", "x")), false)
  love = savedLove
  -- the love.filesystem source branch
  love.filesystem.isFused = function() return false end
  local src = SRC
  SRC = ROOT
  put(ROOT .. "/e.lua", "OLD")
  local r3, w3 = Map.writeFile("e.lua", "FRESH")
  eq("source-folder write works", r3, true)
  eq("... the new text", slurp(ROOT .. "/e.lua"), "FRESH")
  os.execute("mkdir -p " .. ROOT .. "/f.lua.monolith-tmp")
  put(ROOT .. "/f.lua", "KEEP2")
  local r4 = Map.writeFile("f.lua", "OVERWRITE")
  eq("source-folder write that fails after the temp opened keeps the original", slurp(ROOT .. "/f.lua"), "KEEP2")
  love.filesystem.isFused = nil
  SRC = src
end

print(("edge case guards: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

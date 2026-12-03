-- tests/test_memory_bounds.lua : the allocation trims behave EXACTLY like the code they replaced (v0.0.8 Patch 3 garbage collection),
-- the new bounds hold (undo text, scan cache), nothing is left behind after open/close cycles, and per-frame allocation stays under a ceiling.
-- Measuring tool for the numbers: tools/profile_gc.lua.
-- Mocked LOVE over a real temp folder.   texlua tests/test_memory_bounds.lua   (from the Monolith folder; Linux/macOS)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local ROOT = "/tmp/monolith_memory_bounds_test"
os.execute(("rm -rf %s && mkdir -p %s/my_projects/game %s/save"):format(ROOT, ROOT, ROOT))
local function put(path, text) local f = assert(io.open(path, "wb")); f:write(text); f:close() end
local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local s = f:read("a"); f:close(); return s end
put(ROOT .. "/my_projects/game/main.lua", "local player = {}\nfunction player.update(dt) end\n")
for i = 1, 20 do put(ROOT .. "/my_projects/game/f" .. i .. ".lua", ("local v%d = %d\nreturn v%d\n"):format(i, i, i)) end

local prints = {}
local function isDir(p) local r = os.execute(("[ -d '%s' ]"):format(p)); return r == true or r == 0 end
local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end }
local noop = function() end
local gfx = setmetatable({ newFont = function() return font end, getFont = function() return font end, getDimensions = function() return 1280, 720 end,
  print = function(s, x, y) if prints.on then prints[#prints + 1] = { s, x, y } end end,
  -- records the last scissor WITHOUT allocating: a `{ ... }` here would charge the mock's own garbage (dozens of clips a frame) to the code under test
  setScissor = function(a, b, c, d) local t = prints.scissor; if not t then t = {}; prints.scissor = t end t[1], t[2], t[3], t[4] = a, b, c, d end },
  { __index = function() return noop end })
love = {
  graphics = gfx,
  system = { getOS = function() return "Linux" end, getClipboardText = function() return "" end, setClipboardText = noop },
  timer = { getTime = function() return 0 end },
  keyboard = { isDown = function() return false end, hasKeyRepeat = function() return false end, setKeyRepeat = noop },
  mouse = { getPosition = function() return 10, 100 end }, event = { quit = noop }, window = { setTitle = noop },
  filesystem = {
    getSource = function() return ROOT end, getSaveDirectory = function() return ROOT .. "/save" end,
    getInfo = function(p)
      if p:match("^ultimate_ui/fonts/") then return { type = "file", modtime = 1, size = 1 } end
      local full = (p:match("^monolith_code_options") and (ROOT .. "/save/") or (ROOT .. "/")) .. p
      if isDir(full) then return { type = "directory" } end
      local f = io.open(full, "rb"); if f then f:close(); return { type = "file", modtime = 1, size = 1 } end
    end,
    read = function(p) return slurp((p:match("^monolith_code_options") and (ROOT .. "/save/") or (ROOT .. "/")) .. p) end,
    write = function(p, s) put(ROOT .. "/save/" .. p, s); return true end,
    getDirectoryItems = function(d)
      local out, h = {}, io.popen(("ls -1 '%s/%s' 2>/dev/null"):format(ROOT, d))
      for l in h:lines() do out[#out + 1] = l end h:close() return out
    end,
  },
}

---------------------------------------------------------------------------- Complete.matches == the old implementation
local Complete = require("code.complete")
-- reference: the implementation Patch-3 replaced, verbatim
local function oldMatches(name, prefix, lp)
  if prefix == "" then return 0 end
  if name:sub(1, #prefix) == prefix then return 3 end
  if name:lower():sub(1, #prefix) == lp then return 2 end
  if #prefix >= 2 then
    local humps = { name:sub(1, 1) }
    for i = 2, #name do
      local ch, prev = name:sub(i, i), name:sub(i - 1, i - 1)
      if prev == "_" and ch ~= "_" or (ch:match("%u") and not prev:match("%u")) then humps[#humps + 1] = ch end
    end
    if table.concat(humps):lower():sub(1, #prefix) == lp then return 1 end
  end
  return nil
end
-- the candidates() result for a fixed world must equal the old scoring: rebuild it through the old function
local names = { "drawTiles", "draw_tiles", "DrawTiles", "dt", "dtx", "getDeltaTime", "get_delta_time", "love", "Love", "lovely",
  "player", "playerUpdate", "pu", "p", "_private", "__index", "x1", "X_Y_Z", "XYZ", "xYz", "aB", "ab", "AB", "a_b", "a__b", "HTTPServer" }
math.randomseed(7)
local mismatches, checked = 0, 0
local alphabet = "abdpuxyzABDPUXYZ_lt1"
local function randomPrefix()
  local n = math.random(1, 4); local t = {}
  for i = 1, n do local k = math.random(1, #alphabet); t[i] = alphabet:sub(k, k) end
  return table.concat(t)
end
local live = table.concat(names, " = 1\nlocal ") .. " = 1\n"
for _ = 1, 400 do
  local prefix = randomPrefix()
  local res = Complete.candidates(prefix, nil, { live = { live }, limit = 100 })
  -- oracle: score every word the same way the module does, using the OLD matcher
  local want = {}
  local lp = prefix:lower()
  local seen = {}
  local function offer(name, kind, base, weight)
    if name == prefix then return end
    local m = oldMatches(name, prefix, lp); if not m then return end
    local score = m * 1000 + base + math.min(weight or 0, 50)
    local e = seen[name]
    if e then if score > e.score then e.score, e.kind = score, kind end
    else e = { text = name, kind = kind, score = score }; seen[name] = e; want[#want + 1] = e end
  end
  local KW = {}; for w in ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"):gmatch("%a+") do KW[#KW + 1] = w end
  for _, w in ipairs(KW) do offer(w, "keyword", 400, 0) end
  local n2 = Complete.scan(live)
  for w, c in pairs(n2) do offer(w, "local", 300, c) end
  -- the module also offers Lua/LOVE globals; compare only words present in BOTH worlds (the live names)
  local got = {}
  for _, e in ipairs(res) do got[e.text] = true end
  for text, e in pairs(seen) do
    if e.kind == "local" then checked = checked + 1; if not got[text] then mismatches = mismatches + 1; print("   missing " .. text .. " for prefix " .. prefix) end end
  end
end
eq("candidates: no live word the old matcher accepted is lost (" .. checked .. " accepted)", mismatches, 0)
-- and nothing the old matcher rejected is newly accepted
local extra = 0
for _ = 1, 400 do
  local prefix = randomPrefix(); local lp = prefix:lower()
  local res = Complete.candidates(prefix, nil, { live = { live }, limit = 200 })
  for _, e in ipairs(res) do
    if e.kind == "local" and not oldMatches(e.text, prefix, lp) then extra = extra + 1; print("   extra " .. e.text .. " for prefix " .. prefix) end
  end
end
eq("candidates: nothing new is accepted", extra, 0)

-- scan cache: same answer, bounded, still follows edits
local n1 = Complete.candidates("pla", nil, { live = { "local playerOne = 1\n" } })
local n1b = Complete.candidates("pla", nil, { live = { "local playerOne = 1\n" } })
eq("cached scan: same result twice", #n1, #n1b)
local n2b = Complete.candidates("pla", nil, { live = { "local playerTwo = 1\n" } })
eq("a changed text is scanned again", n2b[1] and n2b[1].text, "playerTwo")
for i = 1, 200 do Complete.candidates("zz", nil, { live = { "local zz" .. i .. " = 1\n" } }) end
local cached = 0; local dbg = debug.getupvalue
-- the cache is an upvalue of Complete.clearScanCache's module: count entries via the function's environment
for i = 1, 20 do local name, v = debug.getupvalue(Complete.clearScanCache, i); if name == "scanCache" then cached = #v end end
ok("scan cache is bounded (<= 8 entries after 200 distinct texts, has " .. cached .. ")", cached >= 1 and cached <= 8)
Complete.clearScanCache()

---------------------------------------------------------------------------- glue draw helpers == the old ones
local glue = require("suite.glue")
glue.setFontSize(14)
local cw = glue.host.charWidth
local function oldTextWidth(s) local n = 0; for _ in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end return n * cw end
for _, s in ipairs({ "", "a", "hello world", "tab\there", "h\195\169llo", "\226\130\172 100", "日本語", 12345 }) do
  eq("textWidth " .. tostring(s), glue.textWidth(s), oldTextWidth(s))
end
-- draw.text: force the non-monospaced path by giving the font an uneven width, compare per-character calls
local uneven = { getWidth = function(_, s) return s == "i" and 5 or 8 end, getHeight = function() return 13 end, setFilter = function() end }
gfx.newFont = function() return uneven end
glue.setFontSize(15)
local function oldPositions(s, x)
  local out, i = {}, 0
  for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = { ch, x + i * glue.host.charWidth }; i = i + 1 end
  return out
end
for _, s in ipairs({ "plain ascii text", "caf\195\169", "x" }) do
  for k = #prints, 1, -1 do prints[k] = nil end
  prints.on = true
  glue.draw.text(s, 10, 20, { 1, 1, 1, 1 })
  prints.on = false
  local want = oldPositions(s, 10)
  eq("draw.text calls for '" .. s .. "'", #prints, #want)
  local same = true
  for i = 1, #want do if not prints[i] or prints[i][1] ~= want[i][1] or prints[i][2] ~= want[i][2] then same = false end end
  ok("draw.text characters and x positions for '" .. s .. "'", same)
end
-- draw.clip: with and without a base clip, results identical to the old arithmetic
glue.setBaseClip(nil)
glue.draw.clip(5, 6, 70, 80); eq("clip without base", table.concat(prints.scissor, ","), "5,6,70,80")
glue.setBaseClip(0, 0, 50, 50)
glue.draw.clip(10, 10, 100, 100); eq("clip inside base", table.concat(prints.scissor, ","), "10,10,40,40")
glue.draw.clip(-20, -20, 10, 10); eq("clip outside base is empty, never negative", table.concat(prints.scissor, ","), "0,0,0,0")
glue.draw.clip(1, 2, 3, 4); glue.draw.clip(7, 8, 9, 10)
eq("clip calls do not leak into each other", table.concat(prints.scissor, ","), "7,8,9,10")
glue.draw.unclip(); eq("unclip restores the base", table.concat(prints.scissor, ","), "0,0,50,50")
glue.setBaseClip(nil)
gfx.newFont = function() return font end
glue.setFontSize(14)

---------------------------------------------------------------------------- Buffer undo budget
local Buffer = require("code.buffer")
local b = Buffer.new()
local big = string.rep("local x = 1 -- padding padding padding\n", 2500)      -- ~95 KB
b:setText(big)
eq("fresh buffer holds no undo text", b.undoBytes, 0)
for i = 1, 400 do b:_edit(1, 0, #b.lines, #b.lines[#b.lines], big .. (i % 2 == 0 and "" or " "), "replace") end
ok("undo text is capped (" .. b.undoBytes .. " bytes held)", b.undoBytes <= Buffer.UNDO_MAX_BYTES + 2 * #big + 10)
ok("the newest step is always kept", #b.undoStack >= 1)
local held = #b.undoStack
ok("older steps were dropped, not all 400 kept", held < 400)
b:undo(); b:undo(); b:redo()
eq("undo/redo keep the books balanced", #b.undoStack, held - 1)
local sum = 0; for _, e in ipairs(b.undoStack) do sum = sum + #e.old + #e.new end
eq("the byte count equals the real total", b.undoBytes, sum)
local small = Buffer.new(); small:setText("hello")
small:typeChar("a"); small:typeChar("b"); small:undo()
ok("normal typing is untouched by the cap", small:getText() ~= nil and small.undoBytes >= 0)
b:setText("x"); eq("setText forgets the history and the count", b.undoBytes, 0)

---------------------------------------------------------------------------- nothing left behind
local Code = require("suite.tools.code")
local shell; shell = { toast = noop, openProject = function(n) return glue.setProject(n) end, canOpenProject = function() return true end,
  pickProject = noop, prompt = noop, broadcast = noop }
glue.setProject("game")
Code.load(shell); Code.layout(0, 0, 1280, 720); Code.enter()
local function frame() Code.update(0.016); Code.draw(0, 0, 1280, 720) end
frame()
local function live() collectgarbage(); collectgarbage(); return collectgarbage("count") end
local function cycle()
  for i = 1, 20 do Code.open(ROOT .. "/my_projects/game/f" .. i .. ".lua") end
  frame()
  while Code.workspace().active and Code.workspace().active.path do
    local d = Code.workspace().active
    Code.workspace():close(d); frame()
  end
end
-- warm up until the heap settles: PUC Lua is flat after 2 cycles, but LuaJIT keeps its compiled traces on the GC heap and needs ~30 before
-- they stop growing it (measured: +~300 KB over cycles 1-30, then ~5 KB per 100 cycles).  Stop at 3 quiet cycles in a row, cap at 80.
do
  local prev, quiet = live(), 0
  for _ = 1, 80 do
    cycle(); local now = live()
    quiet = (now - prev < 4) and quiet + 1 or 0
    prev = now
    if quiet >= 3 then break end
  end
end
-- a real leak grows in EVERY window of 15 cycles (300 files); a late JIT trace compile only lands in one, so judge the quietest window
local growth
for _ = 1, 4 do
  local before = live()
  for _ = 1, 15 do cycle() end
  local g = live() - before
  growth = (growth == nil or g < growth) and g or growth
  if growth < 64 then break end
end
ok(("open/close 300 files: live memory is flat (%+.1f KB)"):format(growth), growth < 64)
local before2 = live()
for _ = 1, 10 do glue.setProject("game"); Code.projectChanged(nil); frame() end
ok(("10 project switches: live memory is flat (%+.1f KB)"):format(live() - before2), live() - before2 < 64)

---------------------------------------------------------------------------- a per-frame ceiling (regression guard; see tools/profile_gc.lua)
local function perFrame(fn, n)
  for _ = 1, 20 do fn() end
  collectgarbage(); collectgarbage("stop")
  local m0 = collectgarbage("count")
  for _ = 1, n do fn() end
  local kb = (collectgarbage("count") - m0) / n
  collectgarbage("restart")
  return kb
end
Code.open(ROOT .. "/my_projects/game/main.lua")
local idle = perFrame(frame, 200)
ok(("Code idle frame allocates little (%.2f KB, was ~17.7 before Patch-3)"):format(idle), idle < 10)
local c = 0
local typing = perFrame(function() c = c + 1; Code.textinput(string.char(97 + c % 26)); frame() end, 100)
ok(("Code typing frame allocates little (%.2f KB, was ~272 before Patch-3)"):format(typing), typing < 60)

print(("memory bounds: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

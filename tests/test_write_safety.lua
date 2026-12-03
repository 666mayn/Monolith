-- tests/test_write_safety.lua : file-write safety, workspace boundaries and state edge cases (v0.0.8 Patch 1 audit):
-- atomic writes, refused bad bodies, Save As state, build output folder, run/stop pid, quit guard.
-- Mocked LOVE over a real temp folder.   texlua tests/test_write_safety.lua   (from the Monolith folder; Linux/macOS)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local ROOT = "/tmp/monolith_write_safety_test"
os.execute(("rm -rf %s && mkdir -p %s/my_projects/game %s/save %s/maps %s/levels"):format(ROOT, ROOT, ROOT, ROOT, ROOT))
local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local s = f:read("a"); f:close(); return s end
local function put(path, text) local f = assert(io.open(path, "wb")); f:write(text); f:close() end
local function isDir(p) local r = os.execute(("[ -d '%s' ]"):format(p)); return r == true or r == 0 end
local function exists(p) local f = io.open(p, "rb"); if f then f:close(); return true end return false end

local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end }
local gstub = setmetatable({ newFont = function() return font end, getFont = function() return font end },
  { __index = function() return function() end end })
love = {
  graphics = gstub,
  system = { getOS = function() return "Linux" end, setClipboardText = function() end, getClipboardText = function() return "" end },
  timer = { getTime = function() return 100 end },
  keyboard = { isDown = function() return false end },
  filesystem = {
    getSource = function() return ROOT end, getSaveDirectory = function() return ROOT .. "/save" end,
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

------------------------------------------------------------- atomic writes --
put(G .. "main.lua", "ORIGINAL")
ok("fs.write writes", glue.fs.write("main.lua", "new text\n"))
eq("... the new text is on disk", slurp(G .. "main.lua"), "new text\n")
ok("... no temp file is left behind", not exists(G .. "main.lua.monolith-tmp"))
local r, err = glue.fs.write("main.lua", nil)
eq("a nil body is refused, not an error()", r, nil)
ok("... with a reason", type(err) == "string")
eq("... and the file is untouched", slurp(G .. "main.lua"), "new text\n")
r = glue.fs.write("main.lua", 42)
eq("a number body is refused", r, nil)
eq("... file still untouched", slurp(G .. "main.lua"), "new text\n")
-- a folder where the file should go: the write fails and nothing is clobbered
os.execute("mkdir -p " .. G .. "isdir.lua")
r = glue.fs.write("isdir.lua", "x")
eq("writing onto a folder fails", r, nil)
ok("... the folder survives", isDir(G .. "isdir.lua"))
-- a read-only temp location: simulate by making the temp path a directory
os.execute("mkdir -p " .. G .. "locked.lua.monolith-tmp")
put(G .. "locked.lua", "KEEP ME")
r = glue.fs.write("locked.lua", "overwrite")
eq("temp file that cannot be created fails the save", r, nil)
eq("... and the ORIGINAL is intact", slurp(G .. "locked.lua"), "KEEP ME")
-- nested folders are created
ok("a new nested path is created", glue.fs.write("a/b/c.lua", "return 1\n"))
eq("... and holds the text", slurp(G .. "a/b/c.lua"), "return 1\n")
-- crlf kept
put(G .. "crlf.lua", "a\r\nb\r\n")
glue.fs.read("crlf.lua")
glue.fs.write("crlf.lua", "a\nb\nc\n")
eq("CRLF files are written back with CRLF", slurp(G .. "crlf.lua"), "a\r\nb\r\nc\r\n")

----------------------------------------------------------------- boundaries --
eq("relPath refuses ..", glue.relPath("../x.lua"), nil)
eq("relPath refuses a nested ..", glue.relPath("a/../../x.lua"), nil)
eq("relPath refuses an absolute path elsewhere", glue.relPath("/etc/passwd"), nil)
eq("fs.write outside the project is refused", (glue.fs.write("../escape.lua", "x")), nil)
ok("... and nothing was created", not exists(ROOT .. "/my_projects/escape.lua"))
eq("fs.write into Monolith's own code is refused", (glue.fs.write(ROOT .. "/suite/x.lua", "x")), nil)
eq("windows device names are refused (con.lua)", glue.fileName("con.lua"), nil)
eq("... also in a folder (scripts/nul.txt)", glue.fileName("scripts/nul.txt"), nil)
eq("... but ordinary names still work", glue.fileName("console.lua"), "console.lua")
eq("... and com10 is not a device", glue.fileName("com10.lua"), "com10.lua")
eq("writeFile refuses an unknown project", (glue.writeFile("nope", "a.lua", "x")), nil)
eq("writeFile refuses ..", (glue.writeFile("game", "../a.lua", "x")), nil)
eq("writeFile refuses a nil body", (glue.writeFile("game", "a.lua", nil)), nil)

-------------------------------------------------------------- output folders --
eq("output dir: relative refused", (glue.checkOutputDir("builds")), nil)
eq("output dir: empty refused", (glue.checkOutputDir("")), nil)
eq("output dir: .. refused", (glue.checkOutputDir("/tmp/a/../b")), nil)
eq("output dir: inside suite/ refused", (glue.checkOutputDir(ROOT .. "/suite")), nil)
eq("output dir: Monolith's own root refused", (glue.checkOutputDir(ROOT)), nil)
eq("output dir: inside ultimate_ui refused", (glue.checkOutputDir(ROOT .. "/ultimate_ui/exports")), nil)
eq("output dir: build/ allowed", glue.checkOutputDir(ROOT .. "/build/game"), true)
eq("output dir: my_projects allowed", glue.checkOutputDir(ROOT .. "/my_projects/game/dist"), true)
eq("output dir: outside Monolith allowed", glue.checkOutputDir("/tmp/monolith_write_safety_elsewhere"), true)
eq("a sibling that merely shares the prefix is allowed", glue.checkOutputDir(ROOT .. "_other/out"), true)
eq("writeReal refuses ..", (glue.writeReal("/tmp/x/../y.love", "z")), nil)
eq("writeReal refuses a nil body", (glue.writeReal("/tmp/monolith_write_safety_elsewhere/a.love", nil)), nil)
ok("writeReal writes", glue.writeReal("/tmp/monolith_write_safety_elsewhere/a.love", "zip"))
eq("... the bytes", slurp("/tmp/monolith_write_safety_elsewhere/a.love"), "zip")

--------------------------------------------------------------------- run log --
local logp, pidp = ROOT .. "/save/job.log", ROOT .. "/save/job.pid"
put(logp, "hello\n"); put(pidp, "4242\n")
local job = { log = logp, pid = pidp, offset = 0 }
eq("readLog returns new text", glue.readLog(job), "hello\n")
ok("... the pid file is kept while the game runs", exists(pidp))
put(logp, "hello\n[monolith] game exited (code 0)\n")
glue.readLog(job)
ok("the exit line marks the job exited", job.exited)
ok("... and removes the pid file", not exists(pidp))
put(pidp, "4242\n")
eq("stopGame on an exited job never kills a recycled pid", glue.stopGame(job), false)
eq("stopGame(nil) is safe", glue.stopGame(nil), false)
eq("stopGame with a junk job is safe", glue.stopGame({}), false)
eq("readLog(nil) is safe", glue.readLog(nil), "")
eq("readLog with a junk job is safe", glue.readLog({}), "")
put(pidp, "1\n")
eq("pid 1 is never killed", glue.stopGame({ log = logp, pid = pidp, offset = 0 }), false)

-------------------------------------------------------------------- workspace --
local Workspace = require("code.workspace")
local written, failNext = {}, false
local host = {
  lineHeight = 16, charWidth = 8, clipboardGet = function() return "" end, clipboardSet = function() end,
  fs = {
    read = function(p) return written[p] end,
    write = function(p, t) if failNext then return nil, "disk full" end written[p] = t; return true end,
    mtime = function(p) return written[p] and "1" or nil end,
  },
}
local draw = setmetatable({}, { __index = function() return function() end end })
host.draw = draw
local okW, ws = pcall(Workspace.new, host, {})
ok("workspace builds", okW)
local d = ws:newFile("hello")
d.buffer:insert("x")
eq("an untitled doc has no path", d.path, nil)
local res, werr = ws:save(d)
eq("saving with no path says so", res, nil)
ok("... with a message", type(werr) == "string")
failNext = true
res, werr = ws:save(d, "main.lua")
eq("a failed Save As reports the failure", res, nil)
eq("... and the doc keeps NO path (was: assigned before the write)", d.path, nil)
ok("... and stays modified", d.buffer:isModified())
failNext = false
ok("a successful Save As works", ws:save(d, "main.lua"))
eq("... the doc takes the new path", d.path, "main.lua")
ok("... and is clean", not d.buffer:isModified())
local d2 = ws:open("main.lua")
eq("opening an already open path returns the same doc", d2, d)
failNext = true
d.buffer:insert("c")
res = ws:save(d, "other.lua")
eq("a failed Save As to a new name leaves the old path", d.path, "main.lua")
failNext = false
eq("ws:save(nil) with nothing active is safe", select(1, (function() ws.active = nil; return ws:save(nil) end)()), nil)
d.buffer:insert("a")
local n, bad = ws:saveAll()
eq("saveAll counts saved files", n, 1)
eq("... and failures", bad, 0)
d.buffer:insert("t")
failNext = true
n, bad = ws:saveAll()
eq("saveAll reports files it could not save", bad, 1)
eq("... and saved none", n, 0)
failNext = false

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

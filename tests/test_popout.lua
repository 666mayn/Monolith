-- tests/test_popout.lua : suite/popout.lua - the pop-out window bridge (host + tool windows) over REAL local sockets,
-- with both ends inside this one process and a mocked LOVE.      texlua tests/test_popout.lua   (from the Monolith folder)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local socket = require("socket")
local Popout = require("suite.popout")
local md = require("libs.multidisplay")

-- ------------------------------------------------------------ mock love (one shared "disk") --
local files = {}
local win = { x = 100, y = 80, d = 1, w = 1600, h = 900, fullscreen = false }
local love = {
  system = { getOS = function() return "Linux" end },
  filesystem = {
    write = function(p, s) files[p] = s; return true end,
    read = function(p) return files[p] end,
    remove = function(p) files[p] = nil; return true end,
    getExecutablePath = function() return "/usr/bin/love" end, getSource = function() return "/src" end, isFused = function() return false end,
  },
  window = {
    getPosition = function() return win.x, win.y, win.d end,
    getDisplayCount = function() return 2 end,
    getDesktopDimensions = function(i) if i == 2 then return 2560, 1440 end return 1920, 1080 end,
    getFullscreen = function() return win.fullscreen end, isMinimized = function() return false end,
  },
  graphics = { getDimensions = function() return win.w, win.h end },
}

local TOOLS = { { id = "code", title = "Code" }, { id = "map", title = "Map" }, { id = "ui", title = "UI", window = { width = 900, height = 600 } } }
local function tools() return TOOLS end

local function pump(list, secs)
  local stop = socket.gettime() + (secs or 0.05)
  repeat for _, p in ipairs(list) do p:poll(0.05) end socket.sleep(0.002) until socket.gettime() > stop
end
local function until_(list, cond, secs)
  local stop = socket.gettime() + (secs or 3)
  while socket.gettime() < stop do
    for _, p in ipairs(list) do p:poll(0.3) end
    if cond() then return true end
    socket.sleep(0.002)
  end
  return cond()
end

-- ------------------------------------------------------------------ helpers for one host --
local launched, notes, changes, restored = {}, {}, {}, {}
local dirty = { code = false, map = false, ui = false }
local hostCb = {
  snapshot = function(id) if id == "code" then return { files = { "main.lua", "util.lua" }, active = 2, cursor = { 4, 7 } } end end,
  canSnapshot = function(id) return id == "code" end,
  isDirty = function(id) return dirty[id] end,
  restore = function(id, snap) restored[#restored + 1] = { id = id, snap = snap } end,
  notify = function(text, kind) notes[#notes + 1] = text end,
  changed = function(id, status) changes[#changes + 1] = id .. ":" .. status end,
}
local host = Popout.new{ love = love, socket = socket, args = {}, tools = tools, callbacks = hostCb,
  launch = function(toolArgs, id) launched[#launched + 1] = { id = id, args = toolArgs }; return true end }
ok("host role", not host:isChild())
eq("host me()", host:me(), "host")
ok("host starts", host:start())
ok("host can pop out", host.canPopOut)
ok("session file written", host.sessionFile and files[host.sessionFile])
ok("session file name matches the library's pattern", host.sessionFile:match("^md%-session%-%x+%.dat$"))
eq("tools start docked", host:status("code"), "docked")
eq("docked tool is owned by the host", host:owns("code"), true)
eq("no project yet", host:projectName(), nil)

-- ------------------------------------------------------------------------ unknown / refused --
local r, why = host:popOut("nope")
eq("unknown tool refused", r, false); ok("says why", why:find("unknown"))
dirty.map = true
r, why = host:popOut("map")
eq("a tool with unsaved work and no snapshot is refused", r, false)
ok("refusal names the tool", why:find("Map", 1, true))
eq("and stays docked", host:status("map"), "docked")
eq("nothing was launched", #launched, 0)
dirty.map = false

-- ------------------------------------------------------------------------------ pop out --
r = host:popOut("code")
eq("pop out code", r, true)
eq("launching", host:status("code"), "launching")
eq("launching counts as away (no second copy)", host:away("code"), true)
eq("one launch", #launched, 1)
local la = launched[1].args
local info = md.childInfo(la)
ok("the launch arguments parse with the library", info ~= nil)
eq("child tool id", info.tool, "code")
eq("session passed", info.session, host.sessionFile)
ok("geometry passed", info.geometry ~= nil)
eq("default geometry lands on the OTHER display", info.geometry.display, 2)
eq("code gets the default window size", info.geometry.w, 1100)
eq("popping out an already popped tool refuses", (host:popOut("code")), false)
eq("changed callback: launching", changes[#changes], "code:launching")

-- a window with the wrong nonce is turned away
do
  local bad = Popout.new{ love = love, socket = socket, tools = tools,
    args = { "--md-child=code", "--md-session=" .. host.sessionFile, "--md-nonce=999", "--md-geom=1,0,0,500,400" } }
  ok("child with the wrong nonce can start the connection", bad:start())
  pump({ host, bad }, 0.4)
  eq("but is not admitted", host:status("code"), "launching")
  ok("and it gives up", bad.store.closed == true)
end

-- the real window
local readySnap, quitAsked = "unset", nil
local childCb = {
  ready = function(snap) readySnap = snap end,
  snapshot = function(id) return { files = { "main.lua", "util.lua", "x.lua" }, active = 3, dirty = true } end,
  isDirty = function(id) return dirty[id] end,
  requestQuit = function(forced) quitAsked = forced end,
}
local child = Popout.new{ love = love, socket = socket, tools = tools, callbacks = childCb, args = la }
ok("child role", child:isChild())
eq("child me() is its tool", child:me(), "code")
eq("child owns only its tool", child:owns("code"), true)
eq("child does not own the others", child:away("map"), true)
ok("child connects", child:start())
ok("child becomes ready", until_({ host, child }, function() return child:isReady() end))
eq("host sees it windowed", host:status("code"), "windowed")
eq("host: tool is away", host:away("code"), true)
eq("changed callback: windowed", changes[#changes], "code:windowed")
ok("the snapshot arrived", type(readySnap) == "table")
eq("snapshot content survived", readySnap and readySnap.cursor and readySnap.cursor[2], 7)
eq("snapshot files", readySnap and #readySnap.files, 2)
eq("child sees its own tool as windowed", child:status("code"), "windowed")
ok("child sees from the store that others are not windowed", child:status("map") == "docked")

-- ------------------------------------------------------------------------------ project --
local seen = {}
child:onProject(function(name) seen[#seen + 1] = tostring(name) end)
host:setProject("demo")
ok("host project reaches the child", until_({ host, child }, function() return child:projectName() == "demo" end))
eq("child watcher fired", seen[#seen], "demo")
child:setProject("other")
ok("a child can change the project", until_({ host, child }, function() return host:projectName() == "other" end))
child:setProject(nil)
ok("a child can close the project", until_({ host, child }, function() return host:projectName() == nil end))

-- ------------------------------------------------------------------------------- dirty --
child:setDirty("code", true)
ok("dirty reaches the host", until_({ host, child }, function() return host:isDirty("code") end))
child:setDirty("map", true)       -- not its tool: ignored locally
pump({ host, child }, 0.15)
eq("a window cannot flag a tool it does not own", host:isDirty("map"), false)
-- ... and the host refuses what a peer is not allowed to write, even when it tries by hand
child.store:set("windowed.map", true)
child.store:set("dirty.map", true)
child.store:set("snap.code", { evil = true })
pump({ host, child }, 0.3)
eq("host refuses windowed.<id> from a peer", host.store:get("windowed.map"), nil)
eq("host refuses dirty.<other id>", host:isDirty("map"), false)
do local v = host.store:get("snap.code"); ok("host refuses snap.<id> from a peer", not (type(v) == "table" and v.evil)) end
eq("child's own copy is put back by the host", child.store:get("windowed.map"), nil)
child:setDirty("code", false)
ok("clean again", until_({ host, child }, function() return not host:isDirty("code") end))

-- ------------------------------------------------------------------------------- events --
local got = {}
host:listen("settings", function(d, from) got[#got + 1] = "host:" .. tostring(from) end)
child:listen("settings", function(d, from) got[#got + 1] = "child:" .. tostring(from) end)
child:broadcast("settings", { n = 1 })
pump({ host, child }, 0.2)
eq("a broadcast reaches the other window once", table.concat(got, ","), "host:code")
got = {}
host:broadcast("settings")
pump({ host, child }, 0.2)
eq("and the other way round", table.concat(got, ","), "child:host")

-- remote calls run only in the window that owns the tool
local calls = {}
host.cb.call = function(id, method, args) calls[#calls + 1] = "host:" .. id .. "." .. method end
child.cb.call = function(id, method, args) calls[#calls + 1] = "child:" .. id .. "." .. method .. "(" .. tostring(args[1]) .. ")" end
host:callIn("code", "open", { "main.lua" })
host:callIn("map", "open", { "m" })
pump({ host, child }, 0.25)
eq("a call for a popped-out tool runs in its window only (own tools are the caller's business)", table.concat(calls, ","), "child:code.open(main.lua)")
calls = {}
child:callIn("map", "open", { "x" })
child:callIn("code", "open", { "y" })
pump({ host, child }, 0.25)
eq("a window ignores calls it sent itself; the host runs the call for the tool it owns", table.concat(calls, ","), "host:map.open")

-- switch requests reach the host only
local switched = {}
host.cb.switch = function(id) switched[#switched + 1] = id end
child:requestSwitch("ui")
pump({ host, child }, 0.2)
eq("a window can ask the main window to show a tool", table.concat(switched, ","), "ui")

-- ------------------------------------------------------------------ geometry + safety copy --
win.x, win.y, win.d, win.w, win.h = 300, 120, 2, 1000, 650
pump({ host, child }, 0.4)
child:poll(0.3); host:poll(0)
ok("the window position reaches the host", until_({ host, child }, function() local g = host:geometryOf("code"); return g and g.x == 300 and g.display == 2 and g.w == 1000 end))
dirty.code = true
child.timer, child.autoT = 0, 5
child:poll(0.3)
ok("a window with unsaved work sends the host a safety snapshot", until_({ host, child }, function() return host.snaps.code ~= nil end))
dirty.code = false

-- ---------------------------------------------------------------------------------- dock --
r = host:dock("code")
eq("dock asks the window to close", r, true)
eq("docking", host:status("code"), "docking")
ok("the window hears it", until_({ host, child }, function() return child.closeAsked == true end))
child:finishChild({ files = { "main.lua", "final.lua" }, active = 2 })
ok("the host takes the tool back", until_({ host }, function() return host:status("code") == "docked" end))
eq("restore() got the window's last state", restored[#restored] and restored[#restored].snap.files[2], "final.lua")
eq("for the right tool", restored[#restored].id, "code")
eq("changed callback: docked", changes[#changes], "code:docked")
eq("windowed flag cleared", host.store:get("windowed.code"), false)
eq("host owns it again", host:owns("code"), true)
ok("the child saw the host go away or finished quietly", child.finished == true)

-- -------------------------------------------------------------- a window that just vanishes --
launched = {}
host:popOut("code")
local c2 = Popout.new{ love = love, socket = socket, tools = tools, callbacks = childCb, args = launched[1].args }
c2:start()
ok("second window up", until_({ host, c2 }, function() return host:status("code") == "windowed" end))
host.snaps.code = { files = { "safety.lua" } }
c2.store.conn:close("crash")                           -- no goodbye, no snapshot
ok("a crash docks the tool", until_({ host }, function() return host:status("code") == "docked" end))
eq("and the last safety snapshot is restored", restored[#restored].snap.files[1], "safety.lua")

-- ------------------------------------- a window that cannot hand its work back refuses to close --
-- (unsaved work the snapshot cannot carry, e.g. over MAX_SNAPSHOT): the window stays open, the main window stops waiting
launched = {}
host:popOut("code")
local rc = Popout.new{ love = love, socket = socket, tools = tools, callbacks = childCb, args = launched[1].args }
rc:start()
ok("code window up again", until_({ host, rc }, function() return host:status("code") == "windowed" end))
host:dock("code")
eq("host waits for the window to leave", host:status("code"), "docking")
ok("the window hears the request", until_({ host, rc }, function() return rc.closeAsked == true end))
rc:refuseClose("Save Code first - its unsaved work cannot move to another window")
eq("the window forgets the request", rc.closeAsked, false)
ok("the host stops waiting and the tool stays in its window", until_({ host, rc }, function() return host:status("code") == "windowed" end))
eq("a refusal is not a leave: nothing was restored", restored[#restored].snap.files[1], "safety.lua")
eq("changed callback: back to windowed", changes[#changes], "code:windowed")
ok("the user is told why", notes[#notes] and notes[#notes]:find("Save Code first", 1, true))
Popout.DOCK_TIMEOUT = 0.05
pump({ host, rc }, 0.3)
eq("and the dock deadline of the refused request cannot cut the window loose", host:status("code"), "windowed")
Popout.DOCK_TIMEOUT = 4
-- a window that was never asked cannot cancel anything
rc.store:send({ cmd = "refuse", why = "unprompted" })
pump({ host, rc }, 0.2)
eq("an unprompted refusal is ignored", host:status("code"), "windowed")
-- after the user saves, the same request goes through
ok("dock again", host:dock("code"))
ok("window hears it again", until_({ host, rc }, function() return rc.closeAsked == true end))
rc:finishChild({ files = { "saved.lua" } })
ok("and now the tool comes home", until_({ host }, function() return host:status("code") == "docked" end))
eq("with its state", restored[#restored].snap.files[1], "saved.lua")

-- -------------------------------------------------------- docking refuses unsaved, unsnappable --
launched = {}
dirty.map = false
host:popOut("map")
local mapChild = Popout.new{ love = love, socket = socket, tools = tools, callbacks = {}, args = launched[1].args }
mapChild:start()
ok("map window up", until_({ host, mapChild }, function() return host:status("map") == "windowed" end))
mapChild:setDirty("map", true)
ok("map is dirty in the host's eyes", until_({ host, mapChild }, function() return host:isDirty("map") end))
r, why = host:dock("map")
eq("a dirty tool without snapshot support will not be docked from outside", r, false)
ok("and says to save it in its window", why:find("Save Map", 1, true) and why:find("window", 1, true))
eq("it stays windowed", host:status("map"), "windowed")
mapChild:setDirty("map", false)
until_({ host, mapChild }, function() return not host:isDirty("map") end)
ok("clean: docks fine", host:dock("map"))
mapChild:poll(0.3); until_({ host, mapChild }, function() return mapChild.closeAsked end)
mapChild:finishChild(nil)
ok("map back", until_({ host }, function() return host:status("map") == "docked" end))

-- ------------------------------------------------------------------------------ timeouts --
Popout.LAUNCH_TIMEOUT = 0.05
launched = {}
host:popOut("ui")
eq("ui launching", host:status("ui"), "launching")
pump({ host }, 0.2)
eq("a window that never connects is given up on", host:status("ui"), "docked")
ok("and the user is told", notes[#notes] and notes[#notes]:find("UI", 1, true))
Popout.LAUNCH_TIMEOUT = 12

Popout.DOCK_TIMEOUT = 0.05
host:popOut("ui")
local c3 = Popout.new{ love = love, socket = socket, tools = tools, callbacks = {}, args = launched[#launched].args }
c3:start()
until_({ host, c3 }, function() return host:status("ui") == "windowed" end)
host:dock("ui")
pump({ host }, 0.3)                 -- c3 is not polled: it never answers
eq("a window that ignores the dock request is cut loose", host:status("ui"), "docked")
Popout.DOCK_TIMEOUT = 4
host:popOut("ui")
eq("cancel while launching", host:dock("ui"), true)
eq("is docked at once", host:status("ui"), "docked")
local late = Popout.new{ love = love, socket = socket, tools = tools, callbacks = { requestQuit = function() end }, args = launched[#launched].args }
late:start()
pump({ host, late }, 0.4)
eq("a cancelled window is refused when it shows up", host:status("ui"), "docked")

-- a launcher that fails
host.launchFn = function() return false, "no love" end
r, why = host:popOut("ui")
eq("launch failure is reported", r, false); ok("with the reason", why:find("no love", 1, true))
eq("and the tool stays docked", host:status("ui"), "docked")
host.launchFn = function(a, id) launched[#launched + 1] = { id = id, args = a }; return true end

-- ----------------------------------------------------------------- layout file round trip --
launched = {}
host:popOut("ui")
local c4 = Popout.new{ love = love, socket = socket, tools = tools, callbacks = {}, args = launched[1].args }
c4:start(); until_({ host, c4 }, function() return host:status("ui") == "windowed" end)
host.geometry.ui = { display = 2, x = 40, y = 50, w = 800, h = 500 }
host:save()
ok("layout file written", files[Popout.FILE] ~= nil)
local sOk, saved = md.serial.decode(files[Popout.FILE])
eq("it remembers the popped-out tool", saved.popped.ui, true)
eq("and not the docked ones", saved.popped.code, nil)
eq("and its window", saved.geometry.ui.w, 800)
eq("autorestore on by default", saved.autorestore, true)

local before = #launched
local host2 = Popout.new{ love = love, socket = socket, args = {}, tools = tools, callbacks = {},
  launch = function(a, id) launched[#launched + 1] = { id = id, args = a }; return true end }
host2:start()
eq("a new run knows what was open", host2.wantPopped and host2.wantPopped[1], "ui")
eq("restoreWindows reopens it", host2:restoreWindows(), 1)
eq("one more launch", #launched, before + 1)
eq("with the remembered window", md.childInfo(launched[#launched].args).geometry.w, 800)
host2:setAutorestore(false); host2:save()
local host3 = Popout.new{ love = love, socket = socket, args = {}, tools = tools, callbacks = {}, launch = function() return true end }
host3:start()
eq("autorestore can be turned off", host3:restoreWindows(), 0)
host3.store:close(); host2.store:close()
files[Popout.FILE] = "garbage"
local host4 = Popout.new{ love = love, socket = socket, args = {}, tools = tools, callbacks = {}, launch = function() return true end }
ok("a broken layout file is ignored", host4:start())
eq("nothing to restore", host4:restoreWindows(), 0)
host4.store:close()

-- ------------------------------------------------------------------------------------ quit --
local sf = host.sessionFile
c4:poll(0.3)
host:quit()
ok("quit removes the session file", files[sf] == nil)
ok("the open window hears the main window leave", until_({ c4 }, function() return c4.store.closed end))
host:quit()   -- twice is harmless

-- ------------------------------------------------- a closing window finishes sending its last message --
do
  local net = require("libs.multidisplay.net")
  -- a socket that, while non-blocking, takes only 1000 bytes per call (like a full send buffer), and everything once
  -- it is given a timeout to wait with
  local fake = { got = {}, tmo = 0 }
  function fake:settimeout(t) self.tmo = t end
  function fake:setoption() end
  function fake:shutdown() end
  function fake:close() self.isClosed = true end
  function fake:send(data, i)
    i = i or 1
    if self.tmo == 0 then
      local n = math.min(1000, #data - i + 1)
      if n <= 0 then return nil, "timeout", i - 1 end
      self.got[#self.got + 1] = data:sub(i, i + n - 1)
      if i + n - 1 == #data then return #data end
      return nil, "timeout", i + n - 1
    end
    self.got[#self.got + 1] = data:sub(i)
    return #data
  end
  local conn = net.wrap(fake)
  ok("a big message is queued", conn:send({ text = string.rep("x", 200000) }))
  local before = #table.concat(fake.got)
  ok("a non-blocking send only gets part of it out", before < 200000)
  conn:drain(1)
  local all = table.concat(fake.got)
  local header, payload = all:match("^(%d+)\n(.*)$")
  ok("drain delivers the rest", header and tonumber(header) == #payload and #payload > 200000)
  eq("the queue is empty", #conn.queue, 0)
  eq("and the socket is back to non-blocking", fake.tmo, 0)
  conn:drain(1)   -- nothing queued: harmless
  conn:close("done"); ok("closes afterwards", fake.isClosed)
end

-- ----------------------------------------------------------------------- unsupported system --
love.system.getOS = function() return "Plan9" end
local odd = Popout.new{ love = love, socket = socket, args = {}, tools = tools, callbacks = {} }
ok("starts anyway", odd:start())
eq("but cannot pop out", odd.canPopOut, false)
r, why = odd:popOut("code")
eq("popOut refuses", r, false); ok("saying why", why:find("not supported", 1, true))
odd.store:close()

-- a child with no session file
love.system.getOS = function() return "Linux" end
local orphan = Popout.new{ love = love, socket = socket, tools = tools, args = { "--md-child=code", "--md-session=md-session-abcdef.dat", "--md-nonce=1" } }
r, why = orphan:start()
eq("a window with no session file does not start", r, false); ok("and says so", why:find("session", 1, true))

print(("popout: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

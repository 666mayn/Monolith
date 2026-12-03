-- suite/popout.lua
-- Pop-out windows: any Monolith tool can leave the main window and live in its own OS window, on any monitor.
--
-- LÖVE 11 has ONE window per process, so a popped-out tool is a second Monolith process started with
--   --md-child=<tool id> --md-session=<file> --md-nonce=<n> --md-geom=<display,x,y,w,h>
-- and the two (or more) processes are kept in sync over 127.0.0.1 with the multidisplay library
-- (libs/multidisplay: serial, net, sync, spawn, boot, display). This file is the Monolith side of that:
-- it knows nothing about Code / Map / UI, only about tool ids, so a tool that is added later can be popped
-- out with no extra code. suite/shell.lua is its only user.
--
-- WHO OWNS A TOOL
--   A tool lives in exactly one window at a time. The main window ("host") owns every tool that is not popped
--   out; a tool window ("child") owns only its own tool. While another window owns a tool, this window never
--   calls the tool's update / draw / input (shell.lua gates that), so there is never a second live copy.
--
-- WHAT IS SHARED  (host-authoritative key/value store + events, see libs/multidisplay/sync.lua)
--   project           name of the open project (any window may change it; every window follows)
--   dirty.<tool id>   true while that tool has unsaved work (written by the window that owns the tool)
--   blocks.<tool id>  true while that tool has unsaved work that belongs to the open project (blocksSwitch)
--   windowed.<id>     true while <id> is in its own window (written by the host only)
--   snap.<id>         the tool's saved view state, host -> its new window (see "snapshots")
--   events            "settings" (options changed: reload), "call" (run a tool method in the window that owns the
--                     tool), "switch" (a tool window asks the main window to show a tool), and e:<name> events that
--                     tools send with shell.broadcast()
--   Peers may only write `project`, their own `dirty.<id>` and their own `blocks.<id>`; the host refuses every other write.
--
-- SNAPSHOTS  (optional tool contract: snapshot() -> plain table, restore(table))
--   When a tool pops out, the host stores its snapshot() in snap.<id>; the new window calls restore() before the
--   tool is shown. When the window closes (or is docked) it sends its snapshot() back and the host restore()s it.
--   Tools without them simply start from the files on disk, and are refused (with a toast) while they hold
--   unsaved work, so nothing is ever lost by popping out. Snapshots are small plain data (<= 256 KB).
--
-- Nothing here touches the window except through the injected `love`, so it is testable without LÖVE
-- (tests/test_popout.lua); the real multi-process path is checked by hand (see README, "Pop-out windows").

local md = require("libs.multidisplay")
local sync, spawn, display, serial = md.sync, md.spawn, md.display, md.serial

local floor = math.floor

local Popout = {}
Popout.__index = Popout

Popout.FILE = "monolith-windows.dat"          -- remembered window positions + which tools were popped out
Popout.MAX_SNAPSHOT = 256 * 1024
Popout.DEFAULT_SIZE = { width = 1100, height = 700 }
Popout.LAUNCH_TIMEOUT = 12                    -- seconds a new window gets to connect
Popout.DOCK_TIMEOUT = 4                       -- seconds a window gets to close when asked to
Popout.CONNECT_TIMEOUT = 8                    -- a tool window that cannot reach the main window gives up
Popout.AUTOSNAP = 2                           -- seconds between safety snapshots of a tool window with unsaved work

-- statuses of a tool, as the host sees it
--   docked    in the main window
--   launching the window was requested, the process has not connected yet
--   windowed  in its own window
--   docking   the window was asked to close, it has not left yet
local AWAY = { launching = true, windowed = true, docking = true }

---------------------------------------------------------------- helpers --

local function isGeometry(g)
  if type(g) ~= "table" then return false end
  for _, k in ipairs({ "display", "x", "y", "w", "h" }) do
    local v = g[k]
    if type(v) ~= "number" or v ~= v or v < -100000 or v > 100000 then return false end
  end
  return true
end
Popout.isGeometry = isGeometry

local function sameGeometry(a, b)
  return a and b and a.display == b.display and a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h
end

-- hex from /dev/urandom; the fallback (Windows) is not cryptographic: it guards against stray local
-- connections, not against hostile software already running on the machine.
local function randomHex(self, bytes)
  local out = {}
  local f = io.open("/dev/urandom", "rb")
  if f then
    local data = f:read(bytes)
    f:close()
    if data and #data == bytes then
      for i = 1, bytes do out[i] = string.format("%02x", data:byte(i)) end
      return table.concat(out)
    end
  end
  local lv = self.love
  local random = lv.math and lv.math.newRandomGenerator and lv.math.newRandomGenerator()
  local address = tonumber((tostring({}):match("0x(%x+)") or "0"):sub(-7), 16) or 0
  local seed = floor((self.socket.gettime() * 1000000) % 2147483647)
  if random then random:setSeed((seed + address) % 2147483647) else math.randomseed((seed + address) % 2147483647) end
  for i = 1, bytes do
    out[i] = string.format("%02x", random and random:random(0, 255) or math.random(0, 255))
  end
  return table.concat(out)
end

local function safe(fn, ...)
  if not fn then return nil end
  local ok, a, b = pcall(fn, ...)
  if ok then return a, b end
  print("[monolith] popout callback failed: " .. tostring(a))
  return nil
end

-------------------------------------------------------------------- new --

--- opts:
---   love, socket      injected for tests (default: the real ones)
---   args              the game arguments (love.load's `args`); globalArgs: LÖVE's global `arg`
---   tools             function() -> list of tool tables { id, title, window = { width, height } }
---   file              the layout file (default Popout.FILE)
---   executable, execute, launch   how a window is started (tests): launch(toolArgs, id) -> ok, err
---   callbacks         { snapshot(id), restore(id, snap), canSnapshot(id), isDirty(id), changed(id, status),
---                       notify(text, kind), requestQuit(forced), ready(snap), call(id, method, args), switch(id),
---                       focus() }
function Popout.new(opts)
  opts = opts or {}
  local self = setmetatable({}, Popout)
  self.love = opts.love or love
  self.socket = opts.socket or require("socket")
  self.args = opts.args or {}
  self.globalArgs = opts.globalArgs
  self.listTools = opts.tools or function() return {} end
  self.file = opts.file or Popout.FILE
  self.executable, self.execute, self.launchFn = opts.executable, opts.execute, opts.launch
  self.cb = opts.callbacks or {}
  self.child = md.childInfo(self.args)
  if not self.child and opts.args == nil and opts.globalArgs then self.child = md.childInfo(opts.globalArgs) end
  self.role = self.child and "child" or "host"
  self.state = {}                 -- host: tool id -> { status, nonce, deadline }
  self.geometry = {}              -- host: tool id -> last known window geometry
  self.snaps = {}                 -- host: tool id -> latest snapshot a window sent
  self.autorestore = true
  self.launchCount, self.timer = 0, 0
  self.canPopOut = false
  return self
end

function Popout:isChild() return self.role == "child" end
function Popout:me() return self.role == "child" and self.child.tool or "host" end
function Popout:ownTool() return self.child and self.child.tool or nil end

local function findTool(self, id)
  for _, t in ipairs(self.listTools()) do if t.id == id then return t end end
end
function Popout:knows(id) return findTool(self, id) ~= nil end

local function note(self, text, kind)
  if self.cb.notify then safe(self.cb.notify, text, kind) else print("[monolith] " .. text) end
end

local function titleOf(self, id) local t = findTool(self, id); return t and t.title or id end

---------------------------------------------------------------- ownership --

function Popout:stateOf(id)
  local st = self.state[id]
  if not st then st = { status = "docked" }; self.state[id] = st end
  return st
end

-- docked | launching | windowed | docking   (host), docked | windowed (child: where the tool is, seen from here)
function Popout:status(id)
  if self.role == "child" then
    if id == self.child.tool then return "windowed" end
    local s = self.store and self.store:get("windowed." .. id)
    return s == true and "windowed" or "docked"
  end
  local st = self.state[id]
  return st and st.status or "docked"
end

-- Does ANOTHER window own this tool right now? (this window must not run it)
function Popout:away(id)
  if self.role == "child" then return id ~= self.child.tool end
  return AWAY[self:status(id)] == true
end
function Popout:owns(id) return not self:away(id) end

function Popout:geometryOf(id) return self.geometry[id] end

---------------------------------------------------------------- the store --

function Popout:validate(key, value, peer)
  if key == "project" then return type(value) == "string" and #value <= 200 end
  if key == "dirty." .. tostring(peer) or key == "blocks." .. tostring(peer) then return type(value) == "boolean" end
  return false
end

-- project ("" = none)
function Popout:setProject(name) if self.store then self.store:set("project", name or "") end end
function Popout:projectName() local v = self.store and self.store:get("project"); if v == nil or v == "" then return nil end return v end
function Popout:onProject(fn)
  if self.store then return self.store:on("project", function(v) fn(v ~= "" and v or nil) end) end
end

function Popout:setDirty(id, on) if self.store and self:owns(id) then self.store:set("dirty." .. id, on and true or false) end end
function Popout:isDirty(id) return self.store ~= nil and self.store:get("dirty." .. id) == true end

-- unsaved work that belongs to the open project (the tool's blocksSwitch): it stops another project being opened
function Popout:setBlocks(id, on) if self.store and self:owns(id) then self.store:set("blocks." .. id, on and true or false) end end
function Popout:isBlocking(id) return self.store ~= nil and self.store:get("blocks." .. id) == true end

-- shell.broadcast(name, data): reaches every OTHER window (never this one)
function Popout:broadcast(name, data) if self.store then self.store:emit("e:" .. name, data) end end
function Popout:listen(name, fn)
  if not self.store then return function() end end
  local me = self:me()
  return self.store:listen("e:" .. name, function(data, from) if from ~= me then fn(data, from) end end)
end

-- Run tool[method](...) in whichever window owns the tool. `args` is plain data. The owning window only
-- runs methods the tool lists in its `remote` table.
function Popout:callIn(id, method, args)
  if not self.store then return false end
  self.store:emit("call", { tool = id, method = method, args = args or {} })
  return true
end

-- host: ask a tool window to come to the front (the OS decides how: usually it flashes / is raised)
function Popout:focus(id)
  if self.role ~= "host" or not self.store or not self.store:isConnected(id) then return false end
  return self.store:send(id, { cmd = "focus" }) and true or false
end

-- a tool window asks the main window to show a tool
function Popout:requestSwitch(id) if self.store then self.store:emit("switch", { tool = id }) end end

-- a tool window asks the main window to quit the entire Monolith app (e.g. Updater applying a restart)
function Popout:requestHostQuit() if self.store then self.store:emit("quit_host", {}) end end

local function wire(self)
  local me = self:me()
  self.store:listen("call", function(d, from)
    if from == me or type(d) ~= "table" or type(d.tool) ~= "string" or type(d.method) ~= "string" then return end
    if self:owns(d.tool) and self.cb.call then safe(self.cb.call, d.tool, d.method, type(d.args) == "table" and d.args or {}) end
  end)
  if self.role == "host" then
    self.store:listen("switch", function(d, from)
      if from ~= me and type(d) == "table" and type(d.tool) == "string" and self.cb.switch then safe(self.cb.switch, d.tool) end
    end)
    self.store:listen("quit_host", function(_, from)
      if from ~= me and self.cb.requestQuit then safe(self.cb.requestQuit, true) end
    end)
  end
end

---------------------------------------------------------------- snapshots --

local function encodedSize(snap)
  local s = serial.encode(snap)
  return s and #s or nil
end

-- the tool's snapshot, ready to ship. Returns snap | nil (none), or false + reason (must not move)
function Popout:takeSnapshot(id)
  local snap
  if self.cb.snapshot then
    local ok, got = pcall(self.cb.snapshot, id)
    if ok and type(got) == "table" then
      local n = encodedSize(got)
      if n and n <= Popout.MAX_SNAPSHOT then snap = got end
    end
  end
  if not snap and self.cb.isDirty and safe(self.cb.isDirty, id) then
    return false, ("Save %s first - its unsaved work cannot move to another window"):format(titleOf(self, id))
  end
  return snap
end

function Popout:canSnapshot(id) return self.cb.canSnapshot ~= nil and safe(self.cb.canSnapshot, id) == true end

---------------------------------------------------------------- host: start --

function Popout:startHost()
  local lv = self.love
  self.store = sync.host({
    validate = function(key, value, peer) return self:validate(key, value, peer) end,
    authorize = function(name, hello)
      local st = self.state[name]
      return st ~= nil and st.status == "launching" and hello.nonce == st.nonce
    end,
    onJoin = function(name) self:joined(name) end,
    onLeave = function(name) self:left(name) end,
    onControl = function(name, data) self:control(name, data) end,
  })
  wire(self)
  self.store:set("project", "")
  local osName = lv.system and lv.system.getOS and lv.system.getOS() or "?"
  if not spawn.supported(osName) then
    self.why = "pop-out windows are not supported on " .. tostring(osName)
  else
    local token = randomHex(self, 24)
    local port, err = self.store:listenOn(self.socket, token)
    if not port then
      self.why = "cannot start the local bridge: " .. tostring(err)
    else
      self.sessionFile = "md-session-" .. randomHex(self, 6) .. ".dat"
      local ok, werr = lv.filesystem.write(self.sessionFile, serial.encode({ port = port, token = token }))
      if ok then self.canPopOut = true else self.why = "cannot write the session file: " .. tostring(werr) end
    end
  end
  self:loadLayout()
  return true
end

function Popout:startChild()
  local lv, info = self.love, self.child
  local text = info.session and lv.filesystem.read(info.session)
  local ok, session = serial.decode(text or "")
  if not ok or type(session) ~= "table" then return false, "the session file is missing" end
  local peer, err = sync.connect(self.socket, {
    port = session.port, token = session.token, name = info.tool, extra = { nonce = info.nonce },
    onReady = function() self:childReady() end,
    onControl = function(data)
      if type(data) ~= "table" then return end
      if data.cmd == "close" then
        self.closeAsked = true
        if self.cb.requestQuit then safe(self.cb.requestQuit, false) end
      elseif data.cmd == "focus" and self.cb.focus then
        safe(self.cb.focus)
      end
    end,
    onClose = function()
      if not self.finished then
        self.hostGone = true
        if self.cb.requestQuit then safe(self.cb.requestQuit, true) end
      end
    end,
  })
  if not peer then return false, "cannot reach the main window: " .. tostring(err) end
  self.store = peer
  self.startedAt = self.socket.gettime()
  wire(self)
  return true
end

function Popout:start()
  if self.role == "child" then return self:startChild() end
  return self:startHost()
end

-- host: window layouts remembered between runs
function Popout:loadLayout()
  -- a missing, unreadable or corrupt layout file must never stop Monolith from starting
  local rok, text = pcall(self.love.filesystem.read, self.file)
  if not rok or type(text) ~= "string" then return end
  local dok, ok, data = pcall(serial.decode, text)
  if not dok or not ok or type(data) ~= "table" or data.version ~= 1 then return end
  if type(data.geometry) == "table" then
    for id, g in pairs(data.geometry) do if type(id) == "string" and isGeometry(g) then self.geometry[id] = g end end
  end
  if data.autorestore == false then self.autorestore = false end
  self.wantPopped = {}
  if type(data.popped) == "table" then
    for id, on in pairs(data.popped) do if on == true then self.wantPopped[#self.wantPopped + 1] = id end end
    table.sort(self.wantPopped)
  end
end

-- host: reopen the windows that were open when Monolith last closed (call once everything is loaded)
function Popout:restoreWindows()
  local want = self.wantPopped
  self.wantPopped = nil
  if not want or not self.autorestore or not self.canPopOut then return 0 end
  local n = 0
  for _, id in ipairs(want) do
    if self:knows(id) and self:popOut(id) then n = n + 1 end
  end
  return n
end

function Popout:setAutorestore(on) self.autorestore = on and true or false; self:touch() end

function Popout:touch() self.dirtyAt = self.dirtyAt or self.socket.gettime() end

function Popout:save()
  if self.role ~= "host" then return end
  local data = { version = 1, geometry = self.geometry, popped = {}, autorestore = self.autorestore }
  for id, st in pairs(self.state) do
    local tool = findTool(self, id)
    if AWAY[st.status] and not (tool and tool.popoutOnly) then data.popped[id] = true end
  end
  local encoded = serial.encode(data)
  if encoded then pcall(self.love.filesystem.write, self.file, encoded) end
  self.dirtyAt = nil
end

---------------------------------------------------------------- host: events --

function Popout:joined(name)
  local st = self:stateOf(name)
  st.status = "windowed"
  self.store:set("windowed." .. name, true)
  self.store:set("snap." .. name, false)           -- the new window has read it
  self:touch()
  if self.cb.changed then safe(self.cb.changed, name, "windowed") end
end

function Popout:left(name)
  local st = self.state[name]
  if not st then return end
  st.status, st.deadline = "docked", nil
  self.store:set("windowed." .. name, false)
  self.store:set("dirty." .. name, false)
  self.store:set("blocks." .. name, false)
  local snap = self.snaps[name]
  self.snaps[name] = nil
  if snap and self.cb.restore then safe(self.cb.restore, name, snap) end
  self:touch()
  if self.cb.changed then safe(self.cb.changed, name, "docked") end
end

function Popout:control(name, data)
  if type(data) ~= "table" then return end
  if data.cmd == "geometry" and isGeometry(data.g) then
    self.geometry[name] = data.g
    self:touch()
  elseif data.cmd == "snapshot" and type(data.snap) == "table" then
    local n = encodedSize(data.snap)
    if n and n <= Popout.MAX_SNAPSHOT then self.snaps[name] = data.snap end
  elseif data.cmd == "refuse" then
    -- The window was asked to close but holds unsaved work that cannot travel, so it stayed open (see
    -- refuseClose). Stay "windowed": cutting it loose at the dock deadline would throw that work away.
    local st = self.state[name]
    if st and st.status == "docking" then
      st.status, st.deadline = "windowed", nil
      if self.cb.changed then safe(self.cb.changed, name, "windowed") end
      local why = type(data.why) == "string" and data.why:sub(1, 300) or nil
      note(self, why or (titleOf(self, name) .. " has unsaved work that cannot move - save it in its window first"), "error")
    end
  end
end

---------------------------------------------------------------- host: windows --

function Popout:defaultGeometry(id)
  local lv = self.love
  local tool = findTool(self, id)
  local _, _, here = lv.window.getPosition()
  local others, open = {}, 0
  for i = 1, lv.window.getDisplayCount() do if i ~= here then others[#others + 1] = i end end
  for other, st in pairs(self.state) do if other ~= id and AWAY[st.status] then open = open + 1 end end
  local target = #others > 0 and others[open % #others + 1] or here
  local dw, dh = lv.window.getDesktopDimensions(target)
  local size = (tool and tool.window) or Popout.DEFAULT_SIZE
  local w, h = size.width or Popout.DEFAULT_SIZE.width, size.height or Popout.DEFAULT_SIZE.height
  local step = 32 * (#others > 0 and floor(open / #others) or open)
  return display.clampGeometry(lv, { display = target, w = w, h = h,
    x = floor((dw - w) / 2) + step, y = floor((dh - h) / 2) + step })
end

--- Move a tool into its own OS window. `geometry` = {display, x, y, w, h}; x and y are relative to that
--- display and may point onto a neighbour. Returns true, or false + the reason.
function Popout:popOut(id, geometry)
  if self.role ~= "host" then return false, "only the main window opens tool windows" end
  if not self:knows(id) then return false, "unknown tool" end
  if not self.canPopOut then return false, self.why or "pop-out windows are unavailable here" end
  local st = self:stateOf(id)
  if st.status ~= "docked" then return false, "already in its own window" end
  local snap, why = self:takeSnapshot(id)
  if snap == false then return false, why end
  local g = geometry
  if not g then
    local saved = self.geometry[id]
    g = saved and display.clampGeometry(self.love, saved) or self:defaultGeometry(id)
  end
  self.launchCount = self.launchCount + 1
  st.nonce = tostring(self.launchCount)
  st.status = "launching"
  st.deadline = self.socket.gettime() + Popout.LAUNCH_TIMEOUT
  self.store:set("snap." .. id, snap or false)
  local toolArgs = {
    "--md-child=" .. id, "--md-session=" .. self.sessionFile, "--md-nonce=" .. st.nonce,
    string.format("--md-geom=%d,%d,%d,%d,%d", floor(g.display), floor(g.x), floor(g.y), floor(g.w), floor(g.h)),
  }
  local ok, err
  if self.launchFn then
    ok, err = self.launchFn(toolArgs, id)
  else
    ok, err = spawn.launch(self.love, { executable = self.executable, globalArgs = self.globalArgs,
      execute = self.execute, toolArgs = toolArgs })
  end
  if not ok then
    st.status = "docked"
    self.store:set("snap." .. id, false)
    return false, "could not open a window for " .. titleOf(self, id) .. ": " .. tostring(err)
  end
  self:touch()
  if self.cb.changed then safe(self.cb.changed, id, "launching") end
  return true
end

--- Close a tool's window and return the tool to the main window. Returns true, or false + the reason.
function Popout:dock(id)
  if self.role ~= "host" then return false, "only the main window docks tools" end
  local st = self.state[id]
  if not st or st.status == "docked" then return false, "not in its own window" end
  if st.status == "launching" then                 -- cancel: the window is refused when it arrives
    st.status = "docked"
    self.store:set("snap." .. id, false)
    if self.cb.changed then safe(self.cb.changed, id, "docked") end
    return true
  end
  if self:isDirty(id) and not self:canSnapshot(id) then
    return false, ("Save %s in its window first - it has unsaved work"):format(titleOf(self, id))
  end
  if st.status == "docking" then return true end
  st.status = "docking"
  st.deadline = self.socket.gettime() + Popout.DOCK_TIMEOUT
  if self.store:isConnected(id) then self.store:send(id, { cmd = "close" }) end
  self:touch()
  if self.cb.changed then safe(self.cb.changed, id, "docking") end
  return true
end

function Popout:toggle(id)
  if self:status(id) == "docked" then return self:popOut(id) end
  return self:dock(id)
end

function Popout:dockAll()
  for id, st in pairs(self.state) do if st.status ~= "docked" then self:dock(id) end end
end

--------------------------------------------------------------------- poll --

function Popout:windowGeometry()
  local lv = self.love
  if lv.window.isMinimized and lv.window.isMinimized() then return nil end
  if lv.window.getFullscreen and lv.window.getFullscreen() then return nil end
  local x, y, d = lv.window.getPosition()
  if not x or x <= -20000 or y <= -20000 then return nil end
  local w, h = lv.graphics.getDimensions()
  return { display = d, x = floor(x), y = floor(y), w = floor(w), h = floor(h) }
end

-- call every frame
function Popout:poll(dt)
  if not self.store then return end
  self.store:poll()
  local now = self.socket.gettime()
  self.timer = self.timer + (dt or 0)
  if self.role == "host" then
    for id, st in pairs(self.state) do
      if st.status == "launching" and now > st.deadline then
        st.status = "docked"
        self.store:set("snap." .. id, false)
        note(self, "The window for " .. titleOf(self, id) .. " did not open in time", "error")
        if self.cb.changed then safe(self.cb.changed, id, "docked") end
      elseif st.status == "docking" and now > st.deadline then
        -- it did not leave: cut it loose (the last snapshot it sent, if any, comes back)
        self.store:disconnect(id)
        self:left(id)
      end
    end
    if self.dirtyAt and now - self.dirtyAt > 1 then self:save() end
    return
  end
  -- child
  if self.store.closed then return end
  if not self.store.ready then
    if now - (self.startedAt or now) > Popout.CONNECT_TIMEOUT and self.cb.requestQuit then
      safe(self.cb.requestQuit, true)
    end
    return
  end
  if self.timer >= 0.25 then
    local t = self.timer
    self.timer = 0
    self.autoT = (self.autoT or 0) + t
    local g = self:windowGeometry()
    if g and not sameGeometry(g, self.sentGeometry) then
      self.sentGeometry = g
      self.store:send({ cmd = "geometry", g = g })
    end
    -- a safety copy of unsaved work, so a crashed window does not take it along
    if self.autoT >= Popout.AUTOSNAP then
      self.autoT = 0
      local id = self.child.tool
      if self.cb.isDirty and safe(self.cb.isDirty, id) and self.cb.snapshot then
        local snap = safe(self.cb.snapshot, id)
        if type(snap) == "table" then
          local s = serial.encode(snap)
          if s and #s <= Popout.MAX_SNAPSHOT and s ~= self.lastSnapText then
            self.lastSnapText = s
            self.store:send({ cmd = "snapshot", snap = snap })
          end
        end
      end
    end
  end
end

function Popout:childReady()
  self.ready = true
  local snap = self.store:get("snap." .. self.child.tool)
  if self.cb.ready then safe(self.cb.ready, type(snap) == "table" and snap or nil) end
end

function Popout:isReady() return self.role == "host" or self.ready == true end

---------------------------------------------------------------------- quit --

-- child: the main window asked this window to close (dock), but the tool holds unsaved work that cannot be handed
-- over (no snapshot, or one over MAX_SNAPSHOT). The window stays open and the main window is told, so it stops
-- waiting for the window to leave. The next close is the user's own and goes through the normal discard warning.
function Popout:refuseClose(why)
  self.closeAsked = false
  if self.store and not self.store.closed then
    self.store:send({ cmd = "refuse", why = type(why) == "string" and why or nil })
  end
end

-- child: the window is closing. Sends the tool's last state to the main window, then leaves.
function Popout:finishChild(snap)
  if self.finished or not self.store then return end
  self.finished = true
  if not self.store.closed then
    if type(snap) == "table" then
      local n = encodedSize(snap)
      if n and n <= Popout.MAX_SNAPSHOT then self.store:send({ cmd = "snapshot", snap = snap }) end
    end
    local g = self:windowGeometry()
    if g then self.store:send({ cmd = "geometry", g = g }) end
    self.store:close()
  end
end

-- host: Monolith is closing. Remembers the open windows, closes them and the bridge.
function Popout:quit()
  if self.role ~= "host" then return end
  if self.closed then return end
  self.closed = true
  self:save()
  for id in pairs(self.state) do
    if self.store:isConnected(id) then self.store:send(id, { cmd = "close" }) end
  end
  self.store:close()
  if self.sessionFile then pcall(self.love.filesystem.remove, self.sessionFile) end
end

return Popout

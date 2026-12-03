-- hotagent.lua : live code reload for a running LÖVE 11.x game (LuaJIT).
--
-- Save a .lua file and the running game picks it up: no restart, and the game's state survives.
-- It is OFF unless asked for: set MONOLITH_HOT=1 in the environment (a launcher such as Monolith's Run does
-- this), or pass --hot, or call start(). Otherwise this file does NOTHING (no hooks, no file watching),
-- so it is safe to leave in a release build.
--
-- USE (first line of main.lua, before anything else is required):
--
--     pcall(require, "hotagent")
--
-- You can also switch it on yourself:  love . --hot   (or  require("hotagent").start()  in code).
--
-- WHAT A SAVE DOES
--   * A module you already `require`d is re-run and merged INTO the existing module table, so every
--     file holding `local Player = require("player")` sees the new functions at once.
--   * Module-level locals keep their runtime value (`local score`, `local enemies = {}`) when the game
--     changed them. A local the game never touched takes your edited value (`local SPEED = 200` -> 300).
--     The same rule applies to plain fields of the module table.
--   * main.lua reloads too: love.update / love.draw / ... are swapped, their locals carried over.
--     love.load is NOT run again.
--   * A syntax error or a failing top level keeps the OLD code running. A runtime error in a love
--     callback pauses the game and shows it on screen (no crash, state kept); save a fix to resume.
--   * Output goes to stdout as `[hot] ...` lines plus the raw `file.lua:12: message`, which
--     Monolith's console turns into click / F8 jump targets.
--
-- LIMITS (every hot-swap system has these)
--   * Top-level side effects run again (e.g. a module that registers an event handler registers it twice).
--     Put `-- hot: skip` in the first lines of such a file (never reloaded) or `-- hot: fresh` (no state merge).
--   * A module that returns a function (not a table) is replaced; holders keep the old function.
--   * Functions that were copied into other tables or locals (`local f = M.f`) keep the old code.
--   * LÖVE objects created at a module's top level (images, fonts, worlds) are recreated on reload.
--   * Functions already running (a coroutine, a callback stored in a table of the game) keep their old code.
--   * main.lua's top level runs again on save, so a global it assigns (`score = 0`) is reset; locals are carried.
--   * conf.lua is only read at startup. Assets are not reloaded (see hot.onChange below).
--
-- API (all optional)
--   local hot = require("hotagent")
--   hot.setup{ interval = 0.25, overlay = true, catch = true, main = true, exts = {"lua","glsl"}, log = print }
--   hot.onChange = function(path) end        -- a watched file changed that is not a loaded module
--   hot.onReload = function(name, path) end  -- after a module was reloaded
--   module.on_hot_reload = function(self) end -- a module's own hook, called after ITS reload
--   hot.reload("player.lua")                 -- force one file now        hot.status() -> table

local M = { version = "0.1.0", enabled = false, active = false }

local loadchunk = loadstring or load
local getupvalue, upvalueid, upvaluejoin = debug.getupvalue, debug.upvalueid, debug.upvaluejoin
local CAPABLE = getupvalue and upvalueid and upvaluejoin and debug.getinfo and true or false   -- LuaJIT / Lua 5.2+

local cfg = {
  interval = 0.25,                 -- seconds between checks of the known files
  scanEvery = 2.0,                 -- seconds between directory scans (finds new files)
  settle = 0.12,                   -- a changed file must stay unchanged this long (a half-written save is skipped)
  overlay = true,                  -- on-screen notice in the game window
  catch = true,                    -- catch errors in love callbacks instead of crashing
  main = true,                     -- reload main.lua too
  exts = { lua = true },
  skipDirs = { [".git"] = true, node_modules = true, build = true, exports = true },
  log = function(s) print(s) end,
}
local RECENT = 3                   -- seconds: a file saved this recently is also compared by content (same-second saves)

local files, mods, byPath = {}, {}, {}   -- watched files / per-module load baseline / path -> module name
local user = {}                          -- the game's own love callbacks (we sit in front of them)
local clock, tAcc, nextScan = 0, 0, 0
local paused, errInfo, mainRec = false, nil, nil
local notice                             -- { text, bad, till }
local realRequire

local function out(s) pcall(cfg.log, s) end
local function note(text, bad, secs) notice = { text = text, bad = bad, till = clock + (secs or 2.5) } end

---------------------------------------------------------------------------------------- snapshots --
-- A snapshot records what the SOURCE defined (primitives by value, tables structurally, functions /
-- userdata as a kind). "Untouched at runtime" is then `same(currentValue, snapshot)`.

local NILV = { kind = "nil" }

local function isPrimKey(k) local t = type(k); return t == "string" or t == "number" or t == "boolean" end

local function snapshot(v, st, depth)
  local t = type(v)
  if t == "table" then
    st = st or { budget = 4000, seen = {} }
    if st.seen[v] then return st.seen[v] end
    local node = { kind = "table", map = {} }
    st.seen[v] = node
    depth = (depth or 0) + 1
    if depth > 40 or st.budget <= 0 then node.big = true; node.map = nil; return node end
    st.budget = st.budget - 1
    for k, x in next, v do
      if isPrimKey(k) then
        st.budget = st.budget - 1
        if st.budget <= 0 then node.big = true; node.map = nil; return node end
        node.map[k] = snapshot(x, st, depth)
      end
    end
    return node
  elseif t == "function" then return { kind = "func" }
  elseif t == "userdata" or t == "thread" then return { kind = "other" }
  elseif t == "nil" then return NILV
  end
  return v                                    -- number / string / boolean
end

local function same(cur, sn, seen)
  local t = type(cur)
  if t == "table" then
    if type(sn) ~= "table" or sn.kind ~= "table" or sn.big then return false end
    seen = seen or {}
    if seen[cur] then return true end
    seen[cur] = true
    local map = sn.map
    for k, x in next, cur do
      if isPrimKey(k) then
        local m = map[k]
        if m == nil or not same(x, m, seen) then return false end
      end
    end
    for k in next, map do if rawget(cur, k) == nil then return false end end
    return true
  elseif t == "function" then return type(sn) == "table" and sn.kind == "func"
  elseif t == "userdata" or t == "thread" then return type(sn) == "table" and sn.kind == "other"
  elseif t == "nil" then return sn == NILV
  end
  return cur == sn
end

---------------------------------------------------------------------------------------- function walk --

local function isC(f) local i = debug.getinfo(f, "S"); return not i or i.what == "C" end

-- tables the walk must not enter: the standard library, LÖVE, and every OTHER loaded module
local function skipSet(a, b)
  local s = { [_G] = true, [package] = true, [package.loaded] = true }
  for _, n in ipairs({ "string", "table", "math", "os", "io", "debug", "coroutine", "bit", "jit", "ffi", "love" }) do
    local v = rawget(_G, n); if type(v) == "table" then s[v] = true end
  end
  for _, v in pairs(package.loaded) do if type(v) == "table" then s[v] = true end end
  if a then s[a] = nil end
  if b then s[b] = nil end
  return s
end

-- keys of `t` whose value is a table or function, in a fixed order: the OLD and the NEW load of a module must
-- visit things in the same order, or a function shared by several others would get different paths in each
local function sortedKeys(t)
  local ks, n = {}, 0
  for k, v in next, t do
    local tv = type(v)
    if tv == "function" or tv == "table" then n = n + 1; ks[n] = k end
  end
  table.sort(ks, function(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta < tb end
    if ta == "string" or ta == "number" then return a < b end
    return tostring(a) < tostring(b)
  end)
  return ks
end

-- every Lua function reachable from `root` (table fields, and the upvalues of those functions), by
-- stable paths, so the OLD and the NEW version of a module can be paired function by function
local function collectFuncs(root, skip)
  local funcs, seenT, seenF, budget = {}, {}, {}, 30000
  local queue, qi = {}, 1
  local addFunc
  local function addTable(t, path, depth)
    if type(t) == "table" and not seenT[t] and not skip[t] and depth <= 10 then
      seenT[t] = true; queue[#queue + 1] = { t, path, depth }
    end
  end
  function addFunc(f, path, depth)
    if isC(f) then return end
    while funcs[path] and funcs[path] ~= f do path = path .. "'" end
    funcs[path] = f                               -- EVERY path to a function is kept (not just the first), so a helper
    if seenF[f] or depth > 14 or budget <= 0 then return end   -- shared by several callers pairs up via any of them
    seenF[f] = true
    budget = budget - 1
    local i = 1
    while true do
      local n, v = getupvalue(f, i)
      if not n then break end
      local tv = type(v)
      if tv == "function" then addFunc(v, path .. "^" .. n, depth + 1)
      elseif tv == "table" then addTable(v, path .. "^" .. n, depth + 1) end
      i = i + 1
    end
  end
  addTable(root, "", 0)
  while queue[qi] do
    local t, path, depth = queue[qi][1], queue[qi][2], queue[qi][3]
    qi = qi + 1
    budget = budget - 1
    if budget <= 0 then break end
    for _, k in ipairs(sortedKeys(t)) do
      local v = t[k]
      local p = path .. "." .. tostring(k)
      if type(v) == "function" then addFunc(v, p, depth + 1) else addTable(v, p, depth + 1) end
    end
  end
  return funcs
end

-- load-time snapshot of every upvalue cell the functions use (keyed by the cell's identity)
local function upSnaps(funcs, skip, into)
  local ups = into or {}
  for _, f in pairs(funcs) do
    local i = 1
    while true do
      local n, v = getupvalue(f, i)
      if not n then break end
      local id = upvalueid(f, i)
      if ups[id] == nil and not (type(v) == "table" and skip[v]) then ups[id] = snapshot(v) end
      i = i + 1
    end
  end
  return ups
end

-- keep the old cell (the runtime state) or take the new one (the source's value)?
local function shouldJoin(ov, nv, prev, map)
  if nv == nil or rawequal(ov, nv) then return true end    -- not initialised by the top level: keep what the game put there
  local tn = type(nv)
  if tn == "function" or tn == "userdata" or tn == "thread" then return false end   -- the new helper / a recreated object
  if tn == "table" and map[nv] == ov then return true end  -- the module table itself (merged in place)
  if prev == nil then return true end                      -- no baseline: keep the runtime value
  return not same(ov, prev)                                -- changed by the game -> keep; untouched -> take the edit
end

-- `cells` collects every NEW cell that was joined to an old one (new cell id -> old function + index), so the
-- functions that have no old counterpart (added by this edit) can be pointed at the same old cell afterwards
local function joinUps(of, nf, map, prevUps, joined, cells)
  local count, seenName = 0, {}
  local i = 1
  while true do
    local n, nv = getupvalue(nf, i)
    if not n then break end
    if n ~= "_ENV" and n ~= "" then
      seenName[n] = (seenName[n] or 0) + 1
      local want, j, k = seenName[n], 1, 0
      local found
      while true do                                         -- the same-named upvalue (nth occurrence) of the old function
        local on = getupvalue(of, j)
        if not on then break end
        if on == n then k = k + 1; if k == want then found = j; break end end
        j = j + 1
      end
      if found then
        local _, ov = getupvalue(of, found)
        local id = upvalueid(of, found)
        if shouldJoin(ov, nv, prevUps[id], map) then
          local newId = upvalueid(nf, i)
          if cells[newId] == nil then cells[newId] = { of, found } end
          upvaluejoin(nf, i, of, found)
          if not joined[id] then joined[id] = true; count = count + 1 end
        end
      end
    end
    i = i + 1
  end
  return count
end

-- pair old / new functions (path -> function sets) and carry the runtime locals over;
-- returns the new baseline and how many cells were kept
local function carryLocals(oldF, newF, rec, map)
  local prev, joined, kept, cells = (rec and rec.ups) or {}, {}, 0, {}
  for path, nf in pairs(newF) do
    local of = oldF[path]
    if of and of ~= nf then kept = kept + joinUps(of, nf, map, prev, joined, cells) end
  end
  for _, nf in pairs(newF) do                       -- one local, one cell: also for functions the edit added
    local i = 1
    while true do
      local n = getupvalue(nf, i)
      if not n then break end
      local c = cells[upvalueid(nf, i)]
      if c then upvaluejoin(nf, i, c[1], c[2]) end
      i = i + 1
    end
  end
  local ups = {}
  for _, nf in pairs(newF) do
    local i = 1
    while true do
      local n, v = getupvalue(nf, i)
      if not n then break end
      local id = upvalueid(nf, i)
      if ups[id] == nil then
        if prev[id] ~= nil then ups[id] = prev[id]
        elseif not (type(v) == "table" and map.skip[v]) then ups[id] = snapshot(v) end
      end
      i = i + 1
    end
  end
  return ups, kept
end

---------------------------------------------------------------------------------------- table merge --

-- merge `new` INTO `old` (identity of `old` and of its sub-tables is kept)
local function merge(old, new, sn, map, seen)
  if seen[new] then return end
  seen[new] = true
  map[new] = old
  local snm = sn and sn.kind == "table" and sn.map or nil
  for k, nv in next, new do
    local ov = rawget(old, k)
    local skn = snm and isPrimKey(k) and snm[k] or nil
    local tn = type(nv)
    if tn == "function" then
      rawset(old, k, nv)
    elseif tn == "table" and type(ov) == "table" and ov ~= nv then
      merge(ov, nv, skn, map, seen)
    elseif ov == nil then
      rawset(old, k, nv)
    elseif not rawequal(ov, nv) then
      if skn ~= nil and same(ov, skn) then rawset(old, k, nv) end   -- the game never touched it: take the edit
    end
  end
  if snm then                                                       -- keys deleted from the source
    for k, ov in next, old do
      if rawget(new, k) == nil and isPrimKey(k) then
        local skn = snm[k]
        if skn ~= nil and (type(ov) == "function" or same(ov, skn)) then rawset(old, k, nil) end
      end
    end
  end
  local okn, nmt = pcall(getmetatable, new)
  if okn and type(nmt) == "table" then
    local oko, omt = pcall(getmetatable, old)
    if oko and type(omt) == "table" then
      if omt ~= nmt then merge(omt, nmt, nil, map, seen) end
    elseif oko and omt == nil then
      setmetatable(old, nmt)
    end
  end
end

---------------------------------------------------------------------------------------- love callbacks --

local PROXIED = {}
for _, n in ipairs({ "load", "update", "draw", "keypressed", "keyreleased", "textinput", "textedited", "mousepressed",
  "mousereleased", "mousemoved", "wheelmoved", "touchpressed", "touchreleased", "touchmoved", "gamepadpressed",
  "gamepadreleased", "gamepadaxis", "joystickadded", "joystickremoved", "joystickpressed", "joystickreleased",
  "joystickaxis", "joystickhat", "resize", "focus", "visible", "mousefocus", "filedropped", "directorydropped",
  "lowmemory", "displayrotated" }) do PROXIED[n] = true end

local installed, wrappers = false, {}

local function trace(e) return debug.traceback(tostring(e), 2) end

local function snapMain()
  if mainRec then return end
  local root = {}
  for k, v in pairs(user) do root[k] = v end
  local skip = skipSet()
  mainRec = { ups = upSnaps(collectFuncs(root, skip), skip) }
end

local function graphicsRecover()
  local g = love.graphics
  if not g then return end
  pcall(g.reset)
  pcall(function() while g.getStackDepth() > 0 do g.pop() end end)
end

local function runtimeError(name, tb)
  paused = true
  errInfo = { where = name, msg = (tostring(tb):match("^[^\n]*") or ""), trace = tb }
  out("[hot] error in love." .. name .. " - the game is paused; save a fix to resume (its state is kept)")
  out(tostring(tb))
  note("error in love." .. name, true, 1e9)
end

local font
local function drawOverlay()
  local g = love.graphics
  if not (cfg.overlay and g and g.newFont) then return end
  local lines = {}
  if paused and errInfo then
    lines[#lines + 1] = { "HOT RELOAD: error in love." .. errInfo.where .. " - game paused. Save a fix to resume.", true }
    lines[#lines + 1] = { errInfo.msg:sub(1, 300), true }
  end
  if M.failure then
    lines[#lines + 1] = { "HOT RELOAD: could not reload " .. M.failure.file .. " (old code still running)", true }
    lines[#lines + 1] = { (M.failure.msg:match("^[^\n]*") or ""):sub(1, 300), true }
  end
  if notice and not notice.bad and clock < notice.till then lines[#lines + 1] = { notice.text, false } end
  if #lines == 0 then return end
  pcall(function()
    g.push("all")
    g.origin(); g.setScissor(); g.setBlendMode("alpha"); g.setShader()
    font = font or g.newFont(13)
    g.setFont(font)
    local w = g.getWidth()
    local y = 6
    for _, l in ipairs(lines) do
      local _, wrapped = font:getWrap(l[1], w - 24)
      local h = #wrapped * font:getHeight() + 6
      g.setColor(l[2] and 0.45 or 0.05, l[2] and 0.05 or 0.30, 0.05, 0.88)
      g.rectangle("fill", 6, y, w - 12, h)
      g.setColor(1, 1, 1, 1)
      g.printf(l[1], 12, y + 3, w - 24)
      y = y + h + 2
    end
    g.pop()
  end)
end

local function wrapperFor(name)
  if wrappers[name] then return wrappers[name] end
  local w
  if name == "update" then
    w = function(dt)
      snapMain()
      M.poll(dt)
      local f = user.update
      if f and not paused then
        if not cfg.catch then return f(dt) end
        local ok, e = xpcall(f, trace, dt)
        if not ok then runtimeError("update", e) end
      end
    end
  elseif name == "draw" then
    w = function()
      local f = user.draw
      if f and not paused then
        if not cfg.catch then f() else
          local ok, e = xpcall(f, trace)
          if not ok then graphicsRecover(); runtimeError("draw", e) end
        end
      end
      drawOverlay()
    end
  elseif name == "load" then
    w = function(...)
      snapMain()
      local f = user.load
      if f then return f(...) end
    end
  else
    w = function(a, b, c, d, e, f)
      local fn = user[name]
      if not fn or paused then return end
      if not cfg.catch then return fn(a, b, c, d, e, f) end
      local ok, err = xpcall(fn, trace, a, b, c, d, e, f)
      if not ok then runtimeError(name, err) end
    end
  end
  wrappers[name] = w
  return w
end

local function install()
  if installed then return end
  installed = true
  local mt = getmetatable(love) or {}
  local prevIndex, prevNew = mt.__index, mt.__newindex
  for name in pairs(PROXIED) do
    local v = rawget(love, name)
    if v ~= nil then user[name] = v; rawset(love, name, nil) end
  end
  mt.__index = function(t, k)
    if PROXIED[k] then
      if k == "update" or k == "draw" or user[k] ~= nil then return wrapperFor(k) end
      return nil
    end
    if type(prevIndex) == "function" then return prevIndex(t, k) end
    if type(prevIndex) == "table" then return prevIndex[k] end
  end
  mt.__newindex = function(t, k, v)
    if PROXIED[k] then user[k] = v; return end
    if type(prevNew) == "function" then return prevNew(t, k, v) end
    if type(prevNew) == "table" then prevNew[k] = v; return end
    rawset(t, k, v)
  end
  setmetatable(love, mt)
end

---------------------------------------------------------------------------------------- reloading --

local function compile(src, rel)
  return loadchunk(src, "@" .. rel)
end

local function fail(rel, err)
  M.failure = { file = rel, msg = tostring(err) }
  out("[hot] could not reload " .. rel .. " - the old code keeps running")
  out(tostring(err))
  note("could not reload " .. rel, true, 1e9)
end

local function succeed(rel, text)
  if M.failure and M.failure.file == rel then M.failure = nil end
  if paused then paused, errInfo = false, nil; out("[hot] resumed") end
  out("[hot] reloaded " .. rel .. text)
  note("reloaded " .. rel, false, 2)
end

local function readDirective(src)
  local n = 0
  for line in src:sub(1, 800):gmatch("[^\n]+") do
    n = n + 1
    local d = line:match("^%s*%-%-%s*hot:%s*(%a+)")
    if d then return d:lower() end
    if n >= 10 then break end
  end
end

local function findPath(name)
  local fs = love.filesystem
  local base = tostring(name):gsub("%.", "/")
  if fs.getInfo(base .. ".lua") then return base .. ".lua" end
  if fs.getInfo(base .. "/init.lua") then return base .. "/init.lua" end
end

local function loadedNameFor(rel)
  local base = rel:gsub("%.lua$", "")
  local cands = {}
  local dir = base:match("^(.*)/init$")
  if dir then cands[#cands + 1] = (dir:gsub("/", ".")); cands[#cands + 1] = dir end
  cands[#cands + 1] = (base:gsub("/", ".")); cands[#cands + 1] = base
  for _, c in ipairs(cands) do if package.loaded[c] ~= nil then return c end end
end

local function recordLoad(name)
  local rel = findPath(name)
  if not rel then return end
  local mod = package.loaded[name]
  local rec = { rel = rel }
  if type(mod) == "table" then
    local skip = skipSet(mod)
    rec.snap = snapshot(mod)
    rec.ups = upSnaps(collectFuncs(mod, skip), skip)
  end
  mods[name], byPath[rel] = rec, name
end

local function reloadModule(name, rel, src, directive)
  local chunk, err = compile(src, rel)
  if not chunk then return fail(rel, err) end
  local t0 = os.clock()
  local old = package.loaded[name]
  local ok, ret = pcall(chunk, name, rel)
  if not ok then return fail(rel, ret) end
  local new = ret
  if new == nil then
    local now = package.loaded[name]
    new = (now ~= nil and now ~= old) and now or old
    if new == nil then new = true end
  end
  local rec = mods[name]
  local kept, how = 0, ""
  if directive ~= "fresh" and type(old) == "table" and type(new) == "table" and old ~= new then
    local skip = skipSet(old, new)
    local newSnap = snapshot(new)
    local map = { skip = skip }
    local oldF = collectFuncs(old, skip)                   -- the OLD functions, before the merge replaces them
    local newF = collectFuncs(new, skip)
    merge(old, new, rec and rec.snap, map, {})
    local ups
    ups, kept = carryLocals(oldF, newF, rec, map)
    package.loaded[name] = old
    mods[name] = { rel = rel, snap = newSnap, ups = ups }
  else
    package.loaded[name] = new
    if type(new) == "table" and old == new then how = ", same table (state not merged)"
    elseif type(new) ~= "table" then how = ", module is not a table: holders of the old value keep it" end
    local skip = type(new) == "table" and skipSet(new) or skipSet()
    local r = { rel = rel }
    if type(new) == "table" then r.snap = snapshot(new); r.ups = upSnaps(collectFuncs(new, skip), skip) end
    mods[name] = r
  end
  byPath[rel] = name
  local final = package.loaded[name]
  if type(final) == "table" and type(final.on_hot_reload) == "function" then
    local hok, herr = pcall(final.on_hot_reload, final)
    if not hok then out("[hot] on_hot_reload of " .. name .. " failed:"); out(tostring(herr)) end
  end
  if M.onReload then pcall(M.onReload, name, rel) end
  succeed(rel, ("  (%.1f ms%s%s)"):format((os.clock() - t0) * 1000,
    kept > 0 and (", kept " .. kept .. " module local" .. (kept > 1 and "s" or "")) or "", how))
end

local function reloadMain(rel, src)
  if not cfg.main then out("[hot] " .. rel .. " changed - main reload is off; restart to apply"); return end
  local chunk, err = compile(src, rel)
  if not chunk then return fail(rel, err) end
  snapMain()
  local saved = {}
  for k, v in pairs(user) do saved[k] = v end
  local t0 = os.clock()
  local ok, e = pcall(chunk)
  if not ok then
    for k in pairs(user) do user[k] = nil end
    for k, v in pairs(saved) do user[k] = v end
    return fail(rel, e)
  end
  local fresh = {}
  for k, v in pairs(user) do fresh[k] = v end
  local skip = skipSet()
  local ups, kept = carryLocals(collectFuncs(saved, skip), collectFuncs(fresh, skip), mainRec, { skip = skip })
  mainRec = { ups = ups }
  succeed(rel, ("  (%.1f ms%s; love.load is not run again)"):format((os.clock() - t0) * 1000,
    kept > 0 and (", kept " .. kept .. " main.lua local" .. (kept > 1 and "s" or "")) or ""))
end

local function notifyChange(rel)
  if M.onChange then
    local ok, e = pcall(M.onChange, rel)
    if not ok then out("[hot] onChange failed:"); out(tostring(e)) end
  end
end

local function sigOf(info) return tostring(info.modtime or 0) .. ":" .. tostring(info.size or 0) end

function M.reload(rel)
  local fs = love.filesystem
  local src = fs.read(rel)
  local rec, info = files[rel], fs.getInfo(rel)
  if rec and info then rec.src, rec.sig, rec.pend = src, sigOf(info), nil end   -- the poll must not fire for this save again
  if not src then return false end
  if not rel:match("%.lua$") then out("[hot] changed " .. rel); notifyChange(rel); return true end
  local directive = readDirective(src)
  if rel == "conf.lua" then
    out("[hot] conf.lua changed - it is only read at startup; restart to apply (Ctrl+F5)"); return true
  end
  if directive == "skip" then out("[hot] " .. rel .. " is marked '-- hot: skip' - restart to apply"); return true end
  if rel == "main.lua" then reloadMain(rel, src); return true end
  local name = byPath[rel]
  if not name or package.loaded[name] == nil then name = loadedNameFor(rel) end
  if not name then notifyChange(rel); return true end    -- not a loaded module (data file, not required yet)
  reloadModule(name, rel, src, directive)
  return true
end

---------------------------------------------------------------------------------------- watching --

local function watched(name)
  local e = name:match("%.(%w+)$")
  return e and cfg.exts[e:lower()] or false
end

local function scanDir(dir, out_, depth)
  local fs = love.filesystem
  for _, name in ipairs(fs.getDirectoryItems(dir)) do
    local rel = dir == "" and name or (dir .. "/" .. name)
    local info = fs.getInfo(rel)
    if info then
      if info.type == "directory" then
        if depth < 12 and not cfg.skipDirs[name] and name:sub(1, 1) ~= "." then scanDir(rel, out_, depth + 1) end
      elseif info.type == "file" and watched(name) then
        out_[rel] = info
      end
    end
  end
end

local function rescan(first)
  local found = {}
  scanDir("", found, 1)
  for rel, info in pairs(found) do
    if not files[rel] then
      local r = { sig = sigOf(info) }
      if os.time() - (info.modtime or 0) <= RECENT then r.src = love.filesystem.read(rel) end
      files[rel] = r
    end
  end
  for rel, rec in pairs(files) do                  -- a file is dropped after it was missing from two scans in a row
    if found[rel] then rec.gone = nil
    elseif rec.gone then files[rel] = nil
    else rec.gone = true end                       -- (an editor's save may delete + recreate it: keep the baseline)
  end
  nextScan = clock + cfg.scanEvery
  return first and next(found) ~= nil
end

local function check()
  local fs, ready = love.filesystem, nil
  for rel, rec in pairs(files) do
    local info = fs.getInfo(rel)
    if info then
      rec.gone = nil
      local sig = sigOf(info)
      if rec.pend then
        if sig ~= rec.pend then rec.pend, rec.pendAt = sig, clock + cfg.settle
        elseif clock >= rec.pendAt then
          rec.sig, rec.pend = sig, nil
          ready = ready or {}; ready[#ready + 1] = rel
        end
      elseif sig ~= rec.sig then
        rec.pend, rec.pendAt = sig, clock + cfg.settle
      elseif os.time() - (info.modtime or 0) <= RECENT then
        -- two saves in the same second with the same size look identical to stat(): compare the text too
        local src = fs.read(rel)
        if rec.src == nil then rec.src = src
        elseif src ~= nil and src ~= rec.src then rec.src = src; rec.pend, rec.pendAt = sig, clock + cfg.settle end
      else
        rec.src = nil
      end
    end
  end
  if ready then
    table.sort(ready)
    for _, rel in ipairs(ready) do
      local ok, e = pcall(M.reload, rel)
      if not ok then out("[hot] internal error while reloading " .. rel .. ":"); out(tostring(e)) end
    end
  end
end

function M.poll(dt)
  if not M.active then return end
  dt = dt or 0
  clock = clock + dt
  tAcc = tAcc + dt
  if tAcc >= cfg.interval then
    tAcc = 0
    local ok, e = pcall(check)
    if not ok then out("[hot] internal error: " .. tostring(e)) end
  end
  if clock >= nextScan then pcall(rescan) end
end

---------------------------------------------------------------------------------------- start / config --

function M.setup(opts)
  if type(opts) ~= "table" then return M end
  for k, v in pairs(opts) do
    if k == "exts" then
      cfg.exts = { lua = true }
      for _, e in ipairs(v) do cfg.exts[tostring(e):lower():gsub("^%.", "")] = true end
    elseif k == "skipDirs" then
      for _, d in ipairs(v) do cfg.skipDirs[d] = true end
    elseif cfg[k] ~= nil or k == "log" then cfg[k] = v end
  end
  return M
end

function M.start(opts)
  if opts then M.setup(opts) end
  if M.active then return M end
  if not (love and love.filesystem and love.filesystem.getInfo) then return M end
  if not CAPABLE then
    out("[hot] hot reload needs debug.upvaluejoin (LuaJIT, which LÖVE ships, or Lua 5.2+); it stays off")
    return M
  end
  M.enabled, M.active = true, true
  pcall(function() io.stdout:setvbuf("no") end)     -- lines reach Monolith's console at once
  if not realRequire then
    realRequire = require
    _G.require = function(name, ...)
      local was = package.loaded[name]
      local a, b = realRequire(name, ...)
      if was == nil and package.loaded[name] ~= nil then pcall(recordLoad, name) end
      return a, b
    end
  end
  install()
  rescan(true)
  local n = 0; for _ in pairs(files) do n = n + 1 end
  out(("[hot] hot reload is on (watching %d files, version %s)"):format(n, M.version))
  return M
end

function M.status()
  local n = 0; for _ in pairs(files) do n = n + 1 end
  return { active = M.active, files = n, paused = paused, error = errInfo, failure = M.failure }
end

local function wanted()
  if os.getenv and os.getenv("MONOLITH_HOT") == "1" then return true end
  local a = rawget(_G, "arg")
  if type(a) == "table" then for _, v in pairs(a) do if v == "--hot" then return true end end end
  return rawget(_G, "HOTAGENT") == true
end

if wanted() then M.start() end

return M

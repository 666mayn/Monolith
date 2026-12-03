-- suite/restarter.lua
-- Special restarter for Monolith itself, used by the Updater tool (suite/tools/updater.lua)
-- so pulled updates can be applied cleanly by restarting the main Monolith process.
--
-- Can be required as a module (`require("suite.restarter")`) or executed directly as a
-- detached helper script (`luajit suite/restarter.lua --run-restart --delay=1 --os=Linux -- <exe> [args...]`).

local spawn = require("libs.multidisplay.spawn")

local Restarter = {}

local function quoteUnix(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function quoteWindows(s)
  if s:find('["%%]') then return nil, 'path contains " or %, which cmd.exe cannot pass safely' end
  local trailing = s:match("\\*$")
  return '"' .. s .. trailing .. '"'
end

local function quoteForOS(osName, s)
  if type(s) ~= "string" or s == "" or s:find("[\r\n]") or s:find("\0", 1, true) then
    return nil, "invalid launch argument"
  end
  if osName == "Windows" then return quoteWindows(s) end
  return quoteUnix(s)
end

-- Strip child-window flags (--md-child, --md-session, --md-nonce, --md-geom) so a restart
-- always launches the main Monolith window rather than an orphaned tool window.
function Restarter.filterArgs(args)
  local out = {}
  for _, a in ipairs(args or {}) do
    if type(a) == "string" and a ~= "" and not a:match("^%-%-md%-") then
      out[#out + 1] = a
    end
  end
  return out
end

-- Build the relaunch arguments for Monolith (the source folder if unfused + filtered user args).
function Restarter.buildArgs(lv, globalArgs)
  local args = {}
  local isFused = lv and lv.filesystem and lv.filesystem.isFused and lv.filesystem.isFused()
  if not isFused and lv and lv.filesystem and lv.filesystem.getSource then
    local src = lv.filesystem.getSource()
    if src and src ~= "" then args[#args + 1] = src end
  end
  for _, a in ipairs(Restarter.filterArgs(globalArgs)) do
    -- avoid duplicating the source folder if it was already in globalArgs
    if a ~= args[1] then args[#args + 1] = a end
  end
  return args
end

-- Locate a Lua/LuaJIT binary on PATH when available, or nil to use shell-level delay fallback.
function Restarter.findLua(osName, popen)
  popen = popen or io.popen
  if not popen then return nil end
  local probe = osName == "Windows" and "where luajit 2>nul || where lua 2>nul" or "command -v luajit || command -v lua"
  local ok, f = pcall(popen, probe)
  if not ok or not f then return nil end
  local line = f:read("*l")
  f:close()
  if line and line ~= "" then return (line:match("^%s*(.-)%s*$")) end
  return nil
end

-- Build the detached OS command that waits `delay` seconds and relaunches Monolith.
function Restarter.buildCommand(osName, exe, args, opts)
  opts = opts or {}
  if not spawn.supported(osName) then return nil, "unsupported platform: " .. tostring(osName) end
  local delay = math.max(1, math.floor(tonumber(opts.delay) or 1))
  local qExe, err = quoteForOS(osName, exe)
  if not qExe then return nil, err end

  local qArgs = {}
  for i, a in ipairs(args or {}) do
    local qa, qerr = quoteForOS(osName, a)
    if not qa then return nil, qerr end
    qArgs[i] = qa
  end

  if opts.luaBin and opts.scriptPath then
    local qlua, lerr = quoteForOS(osName, opts.luaBin)
    local qscr, serr = quoteForOS(osName, opts.scriptPath)
    if qlua and qscr then
      local cmdArgs = { qlua, qscr, "--run-restart", "--delay=" .. delay, "--os=" .. osName, "--", qExe }
      for _, qa in ipairs(qArgs) do cmdArgs[#cmdArgs + 1] = qa end
      local line = table.concat(cmdArgs, " ")
      if osName == "Windows" then return 'start "" /b ' .. line end
      return line .. " >/dev/null 2>&1 &"
    end
  end

  local launchParts = { qExe }
  for _, qa in ipairs(qArgs) do launchParts[#launchParts + 1] = qa end
  local launchLine = table.concat(launchParts, " ")
  if osName == "Windows" then
    return string.format('start "" cmd /c "ping -n %d 127.0.0.1 > nul & start "" %s"', delay + 1, launchLine)
  end
  return string.format('(sleep %d && %s) >/dev/null 2>&1 &', delay, launchLine)
end

-- Spawn the detached restarter. Returns true, or false + reason.
function Restarter.restart(opts)
  opts = opts or {}
  local lv = opts.love or love
  if not lv or not lv.system then return false, "LÖVE system API unavailable" end
  local osName = lv.system.getOS()
  local globalArgs = opts.globalArgs or rawget(_G, "arg")
  local exe = opts.executable or spawn.executable(lv, globalArgs)
  if not exe or exe == "" then return false, "could not find the LÖVE executable" end
  local args = opts.args or Restarter.buildArgs(lv, globalArgs)

  local scriptPath = opts.scriptPath
  if not scriptPath and lv.filesystem and lv.filesystem.getSource then
    local src = lv.filesystem.getSource()
    if src and src ~= "" then scriptPath = src:gsub("[/\\]+$", "") .. "/suite/restarter.lua" end
  end
  local luaBin = opts.luaBin
  if luaBin == nil and scriptPath then luaBin = Restarter.findLua(osName, opts.popen) end

  local cmd, err = Restarter.buildCommand(osName, exe, args, {
    delay = opts.delay or 1,
    luaBin = luaBin,
    scriptPath = scriptPath,
  })
  if not cmd then return false, err end
  local execute = opts.execute or os.execute
  execute(cmd)
  return true
end

-- Standalone CLI entry point when invoked as a detached restarter process.
function Restarter.main(cliArgs, execute)
  execute = execute or os.execute
  local delay, osName, sep = 1, "Linux", nil
  for i, a in ipairs(cliArgs or {}) do
    if a == "--" then sep = i; break end
    local d = a:match("^%-%-delay=(%d+)$")
    if d then delay = tonumber(d) or 1 end
    local o = a:match("^%-%-os=(.+)$")
    if o then osName = o end
  end
  if not sep or not cliArgs[sep + 1] then return false, "missing executable" end
  local exe = cliArgs[sep + 1]
  local launchArgs = {}
  for i = sep + 2, #cliArgs do launchArgs[#launchArgs + 1] = cliArgs[i] end

  if delay > 0 then
    if osName == "Windows" then
      execute(("ping -n %d 127.0.0.1 > nul"):format(delay + 1))
    else
      execute(("sleep %d"):format(delay))
    end
  end
  local cmd, err = spawn.command(osName, exe, launchArgs)
  if not cmd then return false, err end
  execute(cmd)
  return true
end

if not package.loaded["suite.restarter"] and type(arg) == "table" and arg[1] == "--run-restart" then
  local ok, err = Restarter.main(arg)
  if not ok then io.stderr:write("[restarter] " .. tostring(err) .. "\n"); os.exit(1) end
  os.exit(0)
end

return Restarter

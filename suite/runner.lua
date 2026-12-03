-- suite/runner.lua
-- Starts, stops and tails a LOVE game as its own process. Split out of suite/glue.lua .
-- Standalone: it knows nothing about projects or the editor; the caller validates the folder first.
--
-- CONTRACT
--   Runner.start(root, env) -> job | nil, err   env = { saveReal, isWindows, shellQuote, hot, agentDir } (hot ~= false sets MONOLITH_HOT=1 and, with agentDir,
--                                                 LUA_PATH so the game finds hotagent.lua in Monolith's own folder)
--   Runner.stop(job, isWindows) -> bool         kills the game if a live pid is known
--   Runner.readLog(job) -> text                 output since the last call (at most Runner.MAX_READ_BYTES); marks job.exited on the exit line
--   Runner.loveExe() -> path                    the love executable this process runs under, or "love"
-- Cleanup: a finished game's pid file is removed by readLog; stop() never signals an exited job.

local Runner = {}

-- Run Project: start `love <projectRoot>` as its own process, stdout+stderr into a log file in the save
-- folder (the console panel tails it), and a pid file so Stop can kill it. A tiny wrapper script (written
-- fresh each time, so there is no quoting to get wrong) runs the game and appends an
-- "[monolith] game exited (code N)" line when it ends: the editor learns the game is over from the log,
-- with no polling of the process table.
-- As of v0.0.8: the Windows launcher (PowerShell + .bat, including the LUA_PATH hot-reload hookup) is confirmed on a real
-- machine; the sh launcher (Linux/macOS) is covered by the mock tests and awaits its live Linux pass.

local RUN_LOG, RUN_PID = "run.log", "run.pid"

-- stdout redirected to a file is block-buffered, so a crashing game's traceback could sit in a buffer while its error
-- screen stays open. stdbuf (Linux coreutils) turns the buffering off; elsewhere the game can do it itself
-- with io.stdout:setvbuf("no") (see the README).
local SH = [[#!/bin/sh
if [ "$5" = "hot" ]; then
  MONOLITH_HOT=1; export MONOLITH_HOT
  # hotagent.lua lives in Monolith (the shell), never in the project: the game finds it through LUA_PATH
  if [ -n "$6" ]; then LUA_PATH="$6/?.lua;;"; export LUA_PATH; fi
fi
if command -v stdbuf >/dev/null 2>&1; then
  stdbuf -o0 -e0 "$1" "$2" > "$3" 2>&1 &
else
  "$1" "$2" > "$3" 2>&1 &
fi
pid=$!
echo $pid > "$4"
wait $pid
echo "[monolith] game exited (code $?)" >> "$3"
]]

local BAT = "@echo off\r\nif \"%~4\"==\"hot\" set MONOLITH_HOT=1\r\nif \"%~4\"==\"hot\" if not \"%~5\"==\"\" set \"LUA_PATH=%~5\\?.lua;;\"\r\n\"%~1\" \"%~2\" > \"%~3\" 2>&1\r\necho [monolith] game exited (code %errorlevel%) >> \"%~3\"\r\n"

local PS1 = [[param($exe, $root, $log, $pidfile, $bat, $hot, $agent)
$p = Start-Process -FilePath $bat -ArgumentList @("`"$exe`"", "`"$root`"", "`"$log`"", "`"$hot`"", "`"$agent`"") -WindowStyle Hidden -PassThru
Set-Content -Path $pidfile -Value $p.Id
]]

-- the love executable this editor runs under (the lowest arg index), or "love" from PATH
function Runner.loveExe()
  if love.filesystem.isFused and love.filesystem.isFused() then return "love" end   -- a fused Monolith cannot run other games
  local a = rawget(_G, "arg")
  if type(a) == "table" then
    local lo
    for k in pairs(a) do if type(k) == "number" and (not lo or k < lo) then lo = k end end
    if lo and lo < 0 and type(a[lo]) == "string" and a[lo] ~= "" then return (a[lo]:gsub("\\", "/")) end
  end
  return "love"
end

-- Start `love <root>` (root: real path of a project folder the CALLER has already validated).
-- env = { saveReal(name) -> real path in LOVE's save folder | nil, isWindows() -> bool, shellQuote(s) -> s }
-- Returns a job { log, pid, offset, root }, or nil + a message.
function Runner.start(root, env)
  local saveReal, isWindows, shellQuote = env.saveReal, env.isWindows, env.shellQuote
  love.filesystem.write(RUN_LOG, "")
  local log = saveReal(RUN_LOG)
  if not log then return nil, "No save folder to write the run log to" end
  local pidfile = saveReal(RUN_PID)
  os.remove(pidfile)
  local f = io.open(log, "wb"); if f then f:close() end
  local exe = Runner.loveExe()
  -- hot reload (libs/hotagent.lua) is ON unless the caller passes env.hot = false: the game gets MONOLITH_HOT=1
  local hot = (env.hot == false) and "cold" or "hot"
  local agentDir = env.agentDir or ""   -- real path of the folder holding hotagent.lua (Monolith's libs/)
  if isWindows() then
    local bat, ps1 = saveReal("run.bat"), saveReal("run.ps1")
    local function put(path, text) local h = io.open(path, "wb"); if not h then return false end h:write(text); h:close(); return true end
    if not (put(bat, BAT) and put(ps1, PS1)) then return nil, "Cannot write the launcher scripts" end
    local w = function(p) return (p:gsub("/", "\\")) end
    local cmd = ('powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%s" -exe "%s" -root "%s" -log "%s" -pidfile "%s" -bat "%s" -hot "%s" -agent "%s"')
      :format(w(ps1), w(exe), w(root), w(log), w(pidfile), w(bat), hot, w(agentDir))
    pcall(os.execute, cmd)
  else
    local sh = saveReal("run.sh")
    local h = io.open(sh, "wb")
    if not h then return nil, "Cannot write the launcher script" end
    h:write(SH); h:close()
    pcall(os.execute, ("sh %s %s %s %s %s %s %s >/dev/null 2>&1 &"):format(shellQuote(sh), shellQuote(exe), shellQuote(root), shellQuote(log), shellQuote(pidfile), hot, shellQuote(agentDir)))
  end
  return { log = log, pid = pidfile, offset = 0, root = root }
end

local function readPid(job)
  if type(job) ~= "table" or type(job.pid) ~= "string" then return nil end
  local f = io.open(job.pid, "rb")
  if not f then return nil end
  local t = f:read("*a"); f:close()
  return tonumber((t or ""):match("%d+"))
end

-- kill the game. true when a pid was known (the exit line may or may not follow, see the console tool)
function Runner.stop(job, isWindows)
  -- a game that already exited leaves its pid behind: the number may belong to some other program by now
  local pid = job and not job.exited and readPid(job)
  if not pid or pid < 2 then return false end
  if isWindows() then pcall(os.execute, ("taskkill /PID %d /T /F >nul 2>nul"):format(pid))
  else pcall(os.execute, ("kill %d >/dev/null 2>&1"):format(pid)) end
  return true
end

-- At most this many bytes come back per poll, so a game that spams its output can never become one giant string.
-- The rest is read by the next polls (job.offset only advances by what was returned).
Runner.MAX_READ_BYTES = 64 * 1024
local EXIT_MARK = "[monolith] game exited"

-- text appended to the log since the last call, at most MAX_READ_BYTES of it (advances job.offset)
function Runner.readLog(job)
  if type(job) ~= "table" or type(job.log) ~= "string" then return "" end
  local f = io.open(job.log, "rb")
  if not f then return "" end
  local size = f:seek("end")
  if size < job.offset then job.offset, job.carry = 0, nil end   -- the log was truncated: start over
  if size == job.offset then f:close(); return "" end
  f:seek("set", job.offset)
  local want = size - job.offset
  local capped = want > Runner.MAX_READ_BYTES
  if capped then want = Runner.MAX_READ_BYTES end
  local text = f:read(want) or ""
  f:close()
  if capped then                                              -- end on a line boundary when there is one (no split lines / UTF-8)
    local whole = text:match("^(.*\n)")
    if whole then text = whole end
  end
  job.offset = job.offset + #text
  -- the exit line may straddle two chunks (only possible inside one giant line): look at the end of the last chunk too
  local seen = (job.carry or "") .. text
  job.carry = seen:sub(-(#EXIT_MARK - 1))
  if seen:find(EXIT_MARK, 1, true) then                       -- the game is over: its pid must never be killed again
    job.exited = true
    if job.pid then os.remove(job.pid) end
  end
  return text
end

return Runner

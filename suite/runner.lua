local Runner = {}

local RUN_LOG, RUN_PID = "run.log", "run.pid"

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

function Runner.start(root, env)
  local saveReal, isWindows, shellQuote = env.saveReal, env.isWindows, env.shellQuote
  love.filesystem.write(RUN_LOG, "")
  local log = saveReal(RUN_LOG)
  if not log then return nil, "No save folder to write the run log to" end
  local pidfile = saveReal(RUN_PID)
  os.remove(pidfile)
  local f = io.open(log, "wb"); if f then f:close() end
  local exe = Runner.loveExe()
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

function Runner.stop(job, isWindows)
  local pid = job and not job.exited and readPid(job)
  if not pid or pid < 2 then return false end
  if isWindows() then pcall(os.execute, ("taskkill /PID %d /T /F >nul 2>nul"):format(pid))
  else pcall(os.execute, ("kill %d >/dev/null 2>&1"):format(pid)) end
  return true
end

Runner.MAX_READ_BYTES = 64 * 1024
local EXIT_MARK = "[monolith] game exited"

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
  local seen = (job.carry or "") .. text
  job.carry = seen:sub(-(#EXIT_MARK - 1))
  if seen:find(EXIT_MARK, 1, true) then                       -- the game is over: its pid must never be killed again
    job.exited = true
    if job.pid then os.remove(job.pid) end
  end
  return text
end

return Runner

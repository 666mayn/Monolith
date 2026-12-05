local glue = require("suite.glue")
local restarter = require("suite.restarter")

local EXPERIMENTAL_WARNING = "You are on an experimental version of Monolith installed from the development branch of the repo, use with caution. Check README for more information..."
local OPTIONS_FILE = "monolith_updater_options.txt"
local LOG_FILE = "monolith_updater.log"
local LOG_MAX_BYTES = 262144

local Updater = {
  id = "updater",
  title = "Updater",
  popoutOnly = true,
  window = { width = 780, height = 560 },
  REPO = "666mayn/Monolith",
  REPO_URL = "https://github.com/666mayn/Monolith.git",
  BRANCH = "main",
  EARLY_ACCESS_BRANCH = "shell",
  EXPERIMENTAL_WARNING = EXPERIMENTAL_WARNING,
  IGNORED_PREFIXES = { "reference_screenshots/" },
}

local T = {
  bg      = { 0.08, 0.09, 0.115, 1 },
  panel   = { 0.12, 0.135, 0.175, 1 },
  bar     = { 0.10, 0.11, 0.145, 1 },
  border  = { 0.24, 0.28, 0.38, 1 },
  accent  = { 0.35, 0.55, 0.95, 1 },
  accentHi= { 0.42, 0.64, 1.00, 1 },
  selected= { 0.22, 0.34, 0.60, 1 },
  text    = { 0.90, 0.92, 0.96, 1 },
  dim     = { 0.54, 0.58, 0.67, 1 },
  ok      = { 0.45, 0.85, 0.55, 1 },
  warn    = { 0.95, 0.78, 0.35, 1 },
  err     = { 0.95, 0.40, 0.40, 1 },
}

local shell
local state = "idle"       -- idle | busy | up_to_date | available | updated | error
local statusMsg = "Ready. Click 'Check Updates' to compare with 666mayn/Monolith (main)."
local earlyAccess = false
local localHead = nil
local remoteHead = nil
local behindCount = 0
local localRelease = { version = "v0.0.9-alpha-dev", notes = {} }
local remoteRelease = nil
local diffFiles = {}       -- { { path, kind, selected } }
local hasLocalDirty = false
local customBuildPrompt = "none" -- none | ask | custom | select
local logLines = {}
local logScroll = 0
local diffScroll = 0
local diffBoxRect = nil
local buttons = {}
local activeJob = nil      -- { kind, thread, reqCh, resCh, id }
local nextReqId = 0

local THREAD_CODE = [[
local reqCh, resCh = ...
local function quoteArg(s, isWin)
  if isWin then return '"' .. s:gsub('"', '\\"') .. '"' end
  return "'" .. s:gsub("'", "'\\''") .. "'"
end
local function runGit(root, gitArgs, isWin, gitDir)
  local prefix
  if gitDir then
    prefix = "git --git-dir=" .. quoteArg(gitDir, isWin) .. " --work-tree=" .. quoteArg(root, isWin)
  else
    prefix = "git -C " .. quoteArg(root, isWin)
  end
  local cmd = prefix .. " " .. gitArgs .. " 2>&1"
  local f = io.popen(cmd)
  if not f then return false, "failed to run git" end
  local out = f:read("*a") or ""
  local ok = f:close()
  return (ok == true or ok == 0), out
end
local function ensureGitDir(gitDir, isWin)
  if not gitDir then return true end
  local f = io.open(gitDir .. "/HEAD", "r")
  if f then f:close(); return true end
  if isWin then
    os.execute('mkdir "' .. gitDir:gsub("/", "\\") .. '" 2>nul')
  else
    os.execute("mkdir -p " .. quoteArg(gitDir, false))
  end
  local ok, out = (function()
    local cmd = "git --git-dir=" .. quoteArg(gitDir, isWin) .. " init -q 2>&1"
    local p = io.popen(cmd)
    if not p then return false, "failed to run git init" end
    local s = p:read("*a") or ""
    local r = p:close()
    return (r == true or r == 0), s
  end)()
  return ok, out
end
local function checkoutFiles(root, files, isWin, gitDir)
  local logs = {}
  local batch = {}
  local function flush()
    if #batch == 0 then return true end
    local args = "checkout FETCH_HEAD --"
    for _, p in ipairs(batch) do
      args = args .. " " .. quoteArg(p, isWin)
    end
    local ok, out = runGit(root, args, isWin, gitDir)
    if out and out ~= "" then logs[#logs + 1] = out end
    batch = {}
    return ok
  end
  for _, item in ipairs(files or {}) do
    if item.kind == "deleted_remote" then
      local ok, out = runGit(root, "rm -f -- " .. quoteArg(item.path, isWin), isWin, gitDir)
      if out and out ~= "" then logs[#logs + 1] = out end
      if not ok then
        local full = root .. "/" .. item.path
        os.remove(full)
      end
    else
      batch[#batch + 1] = item.path
      if #batch >= 20 then
        if not flush() then return false, table.concat(logs, "\n") end
      end
    end
  end
  local ok = flush()
  return ok, table.concat(logs, "\n")
end
while true do
  local req = reqCh:demand()
  if not req or req.stop then break end
  local ok, out = true, ""
  local remoteDiffOut, workDiffOut, statusOut, remoteReleaseOut
  local remoteOk, remoteOut, countOut
  if req.gitDir then
    local initOk, initOut = ensureGitDir(req.gitDir, req.isWin)
    if not initOk then ok = false; out = initOut or "git init failed" end
  end
  if ok and req.kind == "check" then
    ok, out = runGit(req.root, req.gitArgs, req.isWin, req.gitDir)
    if ok and req.fetchRemote then
      remoteOk, remoteOut = runGit(req.root, "rev-parse --short FETCH_HEAD", req.isWin, req.gitDir)
      local hasHead = runGit(req.root, "rev-parse --verify -q HEAD", req.isWin, req.gitDir)
      if hasHead then
        local _, cOut = runGit(req.root, "rev-list --count HEAD..FETCH_HEAD", req.isWin, req.gitDir)
        countOut = tonumber((cOut or ""):match("(%d+)")) or 0
        local _, rd = runGit(req.root, "-c core.fileMode=false diff --no-renames --name-status HEAD..FETCH_HEAD", req.isWin, req.gitDir)
        remoteDiffOut = rd
      else
        countOut = 0
        remoteDiffOut = ""
      end
      if req.noGit then
        runGit(req.root, "add -A", req.isWin, req.gitDir)
        local _, wd = runGit(req.root, "-c core.fileMode=false diff --no-renames --name-status --diff-filter=MD FETCH_HEAD", req.isWin, req.gitDir)
        workDiffOut = wd
        statusOut = ""
      else
        local _, wd = runGit(req.root, "-c core.fileMode=false diff --no-renames --name-status FETCH_HEAD", req.isWin, req.gitDir)
        workDiffOut = wd
        local _, st = runGit(req.root, "-c core.fileMode=false status --porcelain", req.isWin, req.gitDir)
        statusOut = st
      end
      local rOk, rel
      if req.earlyAccess then
        rOk, rel = runGit(req.root, "show FETCH_HEAD:optin-release.txt", req.isWin, req.gitDir)
      end
      if not rOk then
        rOk, rel = runGit(req.root, "show FETCH_HEAD:release.txt", req.isWin, req.gitDir)
      end
      if rOk then remoteReleaseOut = rel end
    end
  elseif ok and req.kind == "pull" then
    if req.installMode == "checkout" then
      local fOk, fOut = runGit(req.root, "fetch " .. req.repoUrl .. " " .. req.branch, req.isWin, req.gitDir)
      if fOut and fOut ~= "" then out = fOut end
      if not fOk then
        ok = false
      else
        local cOk, cOut = checkoutFiles(req.root, req.files, req.isWin, req.gitDir)
        ok = cOk
        if cOut and cOut ~= "" then out = out .. "\n" .. cOut end
        if ok and req.advanceHead then
          local hasHead = runGit(req.root, "rev-parse --verify -q HEAD", req.isWin, req.gitDir)
          local canReset = not hasHead or runGit(req.root, "merge-base --is-ancestor HEAD FETCH_HEAD", req.isWin, req.gitDir)
          if canReset then
            local rOk, rOut = runGit(req.root, "reset -q --mixed FETCH_HEAD", req.isWin, req.gitDir)
            if rOut and rOut ~= "" then out = out .. "\n" .. rOut end
            if not rOk then ok = false end
          end
        end
      end
    else
      ok, out = runGit(req.root, req.gitArgs, req.isWin, req.gitDir)
    end
  end
  local headOk, headOut = runGit(req.root, "rev-parse --short HEAD", req.isWin, req.gitDir)
  resCh:push({
    id = req.id,
    kind = req.kind,
    ok = ok,
    out = out,
    localHead = headOk and (headOut:match("([%x]+)")) or nil,
    remoteHead = remoteOk and (remoteOut:match("([%x]+)")) or nil,
    behind = countOut,
    remoteDiffOut = remoteDiffOut,
    workDiffOut = workDiffOut,
    statusOut = statusOut,
    remoteReleaseOut = remoteReleaseOut,
  })
end
]]

local function persistLogLine(line)
  if not (love and love.filesystem) then return end
  local stamp = os.date("%Y-%m-%d %H:%M:%S")
  local entry = ("[%s] %s\n"):format(stamp, line)
  local info = love.filesystem.getInfo and love.filesystem.getInfo(LOG_FILE)
  if info and (info.size or 0) > LOG_MAX_BYTES and love.filesystem.write then
    love.filesystem.write(LOG_FILE, entry)
  elseif love.filesystem.append then
    love.filesystem.append(LOG_FILE, entry)
  elseif love.filesystem.write then
    love.filesystem.write(LOG_FILE, entry)
  end
end

local function addLog(text)
  for line in tostring(text or ""):gmatch("[^\r\n]+") do
    logLines[#logLines + 1] = line
    persistLogLine(line)
  end
  while #logLines > 200 do table.remove(logLines, 1) end
end

local function repoRoot()
  return glue.editorRoot()
end

local function hasGitRepo(root)
  if not root then return false end
  if love and love.filesystem and love.filesystem.getInfo then
    local i = love.filesystem.getInfo(".git")
    if i then return true end
  end
  local f = io.open(root .. "/.git/HEAD", "r")
  if f then f:close(); return true end
  return false
end

function Updater.parseRelease(text)
  if type(text) ~= "string" or text == "" then return nil end
  local version, notes = nil, {}
  for line in text:gmatch("[^\r\n]+") do
    local trimmed = line:match("^%s*(.-)%s*$")
    if trimmed ~= "" then
      if not version then
        version = trimmed:gsub("^Monolith%-", "")
      else
        notes[#notes + 1] = trimmed
      end
    end
  end
  if not version then return nil end
  return { version = version, notes = notes }
end

local function readReleaseFile(filename)
  local text = nil
  if love and love.filesystem and love.filesystem.read then
    text = love.filesystem.read(filename)
  end
  if not text then
    local root = repoRoot()
    if root then
      local f = io.open(root .. "/" .. filename, "rb")
      if f then text = f:read("*a"); f:close() end
    end
  end
  return text
end

local function readLocalRelease()
  local text = earlyAccess and readReleaseFile("optin-release.txt") or nil
  if not text then text = readReleaseFile("release.txt") end
  local parsed = Updater.parseRelease(text)
  if parsed then localRelease = parsed end
  return localRelease
end

local function parseNameStatus(out)
  local map = {}
  for line in tostring(out or ""):gmatch("[^\r\n]+") do
    local st, path = line:match("^([AMDUTRC%d]+)%s+(.+)$")
    if st and path then
      path = path:match("^%s*(.-)%s*$")
      map[path] = st:sub(1, 1)
    end
  end
  return map
end

local function isIgnoredPath(path)
  if type(path) ~= "string" then return false end
  for _, prefix in ipairs(Updater.IGNORED_PREFIXES or {}) do
    if path:sub(1, #prefix) == prefix then return true end
  end
  return false
end

function Updater.classifyDiffs(remoteDiffOut, workDiffOut, statusOut)
  local remoteMap = parseNameStatus(remoteDiffOut)
  local workMap = parseNameStatus(workDiffOut)
  local dirtyMap = {}
  local dirty = false
  for line in tostring(statusOut or ""):gmatch("[^\r\n]+") do
    if #line >= 4 then
      local xy = line:sub(1, 2)
      local path = line:sub(4):match("^%s*(.-)%s*$")
      if xy ~= "??" and path ~= "" and not isIgnoredPath(path) then
        dirtyMap[path] = xy
        dirty = true
      end
    end
  end

  local seen, list = {}, {}
  local function add(path, kind)
    if not path or path == "" or seen[path] or isIgnoredPath(path) then return end
    seen[path] = true
    list[#list + 1] = { path = path, kind = kind, selected = true }
  end

  for path, wst in pairs(workMap) do
    local rst = remoteMap[path]
    if wst == "D" or rst == "A" then
      add(path, "missing")
    elseif rst == "D" then
      add(path, "deleted_remote")
    elseif rst == "M" and not dirtyMap[path] then
      add(path, "outdated")
    else
      add(path, "modified")
    end
  end

  table.sort(list, function(a, b) return a.path < b.path end)
  return list, dirty
end

local function toastCurrentVersion()
  if not shell then return end
  if earlyAccess then
    shell.toast(EXPERIMENTAL_WARNING, 6, "warn")
  else
    local ver = (localRelease and localRelease.version) or "v0.0.9-alpha-dev"
    shell.toast("Monolith " .. ver, 4, "info")
  end
end

local function loadOptions()
  if not (love and love.filesystem and love.filesystem.read) then return end
  local raw = love.filesystem.read(OPTIONS_FILE)
  if type(raw) ~= "string" then return end
  local ea = raw:match("early_access=(%S+)")
  if ea == "on" then
    earlyAccess = true
    Updater.BRANCH = Updater.EARLY_ACCESS_BRANCH
  elseif ea == "off" then
    earlyAccess = false
    Updater.BRANCH = "main"
  end
end

local function saveOptions()
  if not (love and love.filesystem and love.filesystem.write) then return end
  love.filesystem.write(OPTIONS_FILE, "early_access=" .. (earlyAccess and "on" or "off") .. "\n")
end

function Updater.isEarlyAccess()
  return earlyAccess
end

function Updater.setEarlyAccess(on, quiet)
  on = not not on
  earlyAccess = on
  Updater.BRANCH = on and Updater.EARLY_ACCESS_BRANCH or "main"
  diffFiles = {}
  customBuildPrompt = "none"
  remoteHead = nil
  remoteRelease = nil
  behindCount = 0
  state = "idle"
  readLocalRelease()
  if on then
    statusMsg = "Early Access [shell] enabled. Click 'Check Updates' to compare with shell."
    addLog("Switched to Early Access updater (branch: shell).")
  else
    statusMsg = "Standard updater [main]. Click 'Check Updates' to compare with main."
    addLog("Switched to Standard updater (branch: main).")
  end
  saveOptions()
  if not quiet then toastCurrentVersion() end
end

function Updater.answerCustomBuild(isCustom)
  if isCustom then
    customBuildPrompt = "custom"
    statusMsg = "Custom Monolith build — versioning left alone."
    addLog("User confirmed custom Monolith build: leaving versioning alone.")
    if shell and not earlyAccess then
      shell.toast("Custom build: versioning left alone.", 3, "info")
    elseif shell and earlyAccess then
      toastCurrentVersion()
    end
  else
    customBuildPrompt = "select"
    statusMsg = ("Select files to install from %s (%d available)."):format(Updater.BRANCH, #diffFiles)
    addLog("Select files to install and click 'Install & Restart'.")
  end
end

function Updater.toggleFileSelection(index)
  local item = diffFiles[index]
  if item then item.selected = not item.selected end
end

function Updater.selectAllFiles(on)
  on = not not on
  for _, item in ipairs(diffFiles) do item.selected = on end
end

function Updater.getSelectedFiles()
  local out = {}
  for _, item in ipairs(diffFiles) do
    if item.selected then out[#out + 1] = item end
  end
  return out
end

function Updater.getState()
  return {
    state = state,
    statusMsg = statusMsg,
    branch = Updater.BRANCH,
    earlyAccess = earlyAccess,
    customBuildPrompt = customBuildPrompt,
    diffFiles = diffFiles,
    localRelease = localRelease,
    remoteRelease = remoteRelease,
    behindCount = behindCount,
    hasLocalDirty = hasLocalDirty,
  }
end

local function updaterGitDir()
  if love and love.filesystem and love.filesystem.getSaveDirectory then
    local save = love.filesystem.getSaveDirectory()
    if save and save ~= "" then return save .. "/updater_git" end
  end
  return nil
end

local function startGitJob(kind, gitArgs, opts)
  opts = opts or {}
  if activeJob then
    if shell then shell.toast("Updater is already running a task...", 2) end
    return false
  end
  local root = repoRoot()
  local hasGit = root and hasGitRepo(root)
  local gitDir = (root and not hasGit) and updaterGitDir() or nil
  if not root or (not hasGit and not gitDir) then
    state = "error"
    statusMsg = "No .git repository found in Monolith folder."
    addLog("Error: " .. statusMsg)
    return false
  end
  local isWin = love and love.system and love.system.getOS and love.system.getOS() == "Windows"
  nextReqId = nextReqId + 1
  if love and love.thread then
    local reqCh = love.thread.newChannel()
    local resCh = love.thread.newChannel()
    local thread = love.thread.newThread(THREAD_CODE)
    thread:start(reqCh, resCh)
    reqCh:push({
      id = nextReqId,
      kind = kind,
      root = root,
      gitDir = gitDir,
      noGit = not hasGit,
      gitArgs = gitArgs,
      fetchRemote = opts.fetchRemote,
      installMode = opts.installMode,
      advanceHead = opts.advanceHead,
      files = opts.files,
      repoUrl = Updater.REPO_URL,
      branch = Updater.BRANCH,
      earlyAccess = earlyAccess,
      isWin = isWin,
    })
    activeJob = { kind = kind, thread = thread, reqCh = reqCh, resCh = resCh, id = nextReqId }
    state = "busy"
    statusMsg = kind == "check"
      and ("Checking %s (%s)..."):format(Updater.REPO, Updater.BRANCH)
      or ("Installing from %s (%s)..."):format(Updater.REPO, Updater.BRANCH)
    return true
  end
  state = "error"
  statusMsg = "Thread support unavailable."
  return false
end

local function applyRestart()
  local ok, err = restarter.restart({ delay = 1 })
  if not ok then
    state = "error"
    statusMsg = "Restart failed: " .. tostring(err)
    addLog(statusMsg)
    if shell then shell.toast(statusMsg, 5, "error") end
    return false
  end
  addLog("Restarter launched. Closing Monolith to apply update...")
  local popout = shell and shell.popout and shell.popout()
  if popout and popout.requestHostQuit then popout:requestHostQuit() end
  if shell and shell.closeWindow then shell.closeWindow() end
  return true
end

local function finishJob(res)
  if activeJob and activeJob.reqCh then activeJob.reqCh:push({ stop = true }) end
  activeJob = nil
  if res.localHead then localHead = res.localHead end
  if res.remoteHead then remoteHead = res.remoteHead end
  if res.out and res.out ~= "" then addLog(res.out) end

  if not res.ok then
    state = "error"
    statusMsg = "Git failed. See log below."
    if shell then shell.toast("Updater: git operation failed", 4, "error") end
    return
  end

  if res.kind == "check" then
    behindCount = res.behind or 0
    if res.remoteReleaseOut then
      remoteRelease = Updater.parseRelease(res.remoteReleaseOut)
    end
    diffFiles, hasLocalDirty = Updater.classifyDiffs(res.remoteDiffOut, res.workDiffOut, res.statusOut)
    diffScroll = 0
    if #diffFiles > 0 or behindCount > 0 then
      state = "available"
      customBuildPrompt = "ask"
      local missingCount = 0
      for _, f in ipairs(diffFiles) do
        if f.kind == "missing" then missingCount = missingCount + 1 end
      end
      statusMsg = ("Differences found vs %s: %d file(s) (%d missing), %d commit(s) behind."):format(
        Updater.BRANCH, #diffFiles, missingCount, behindCount)
      addLog(statusMsg)
    else
      state = "up_to_date"
      customBuildPrompt = "none"
      statusMsg = ("Monolith matches %s (%s)."):format(Updater.REPO, Updater.BRANCH)
    end
    toastCurrentVersion()
  elseif res.kind == "pull" then
    state = "updated"
    statusMsg = ("Installed from %s. Restarting Monolith..."):format(Updater.BRANCH)
    if earlyAccess and shell then
      shell.toast(EXPERIMENTAL_WARNING, 4, "warn")
    end
    applyRestart()
  end
end

function Updater.check()
  addLog("> git fetch " .. Updater.REPO_URL .. " " .. Updater.BRANCH)
  return startGitJob("check", "fetch " .. Updater.REPO_URL .. " " .. Updater.BRANCH, { fetchRemote = true })
end

function Updater.pullAndRestart()
  if customBuildPrompt == "custom" then
    if shell then shell.toast("Custom build active — versioning left alone.", 3, "info") end
    return false
  end
  if #diffFiles > 0 then
    local selected = Updater.getSelectedFiles()
    if #selected == 0 then
      if shell then shell.toast("No files selected to install.", 3, "warn") end
      return false
    end
    local allSelected = (#selected == #diffFiles)
    local root = repoRoot()
    if root and hasGitRepo(root) and allSelected and not hasLocalDirty and behindCount > 0 then
      addLog("> git pull --ff-only " .. Updater.REPO_URL .. " " .. Updater.BRANCH)
      return startGitJob("pull", "pull --ff-only " .. Updater.REPO_URL .. " " .. Updater.BRANCH, { installMode = "pull" })
    end
    addLog(("> Installing %d selected file(s) from %s..."):format(#selected, Updater.BRANCH))
    return startGitJob("pull", "", { installMode = "checkout", files = selected, advanceHead = allSelected })
  end
  if hasLocalDirty and behindCount > 0 then
    addLog("> Advancing HEAD to " .. Updater.BRANCH .. "...")
    return startGitJob("pull", "", { installMode = "checkout", files = {}, advanceHead = true })
  end
  addLog("> git pull --ff-only " .. Updater.REPO_URL .. " " .. Updater.BRANCH)
  return startGitJob("pull", "pull --ff-only " .. Updater.REPO_URL .. " " .. Updater.BRANCH, { installMode = "pull" })
end

local function urlEncode(str)
  return (tostring(str or ""):gsub("([^%w%-_%.~])", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

local function sanitizeLog(text)
  local out = tostring(text or "")
  local root = repoRoot()
  if root and root ~= "" then
    out = out:gsub(root:gsub("([^%w])", "%%%1"), "<MONOLITH_ROOT>")
  end
  if love and love.filesystem and love.filesystem.getSaveDirectory then
    local save = love.filesystem.getSaveDirectory()
    if save and save ~= "" then
      out = out:gsub(save:gsub("([^%w])", "%%%1"), "<SAVE_DIR>")
    end
  end
  return out
end

function Updater.buildIssueUrl(reason)
  local ver = (localRelease and localRelease.version) or "unknown"
  local osName = (love and love.system and love.system.getOS and love.system.getOS()) or "unknown"
  local title = reason and reason ~= ""
    and ("[Updater] %s (%s / %s)"):format(reason, ver, Updater.BRANCH)
    or ("[Updater Report] %s (%s / %s)"):format(ver, Updater.BRANCH, osName)
  local tail = {}
  local startIdx = math.max(1, #logLines - 24)
  for i = startIdx, #logLines do
    tail[#tail + 1] = sanitizeLog(logLines[i])
  end
  local logBlock = #tail > 0 and table.concat(tail, "\n") or "(no log entries)"
  if #logBlock > 1200 then logBlock = "..." .. logBlock:sub(-1197) end
  local body = table.concat({
    "**Monolith Version:** " .. ver,
    "**Branch:** " .. Updater.BRANCH .. (earlyAccess and " (early access)" or ""),
    "**OS:** " .. osName,
    "**HEAD:** " .. (localHead or "(unknown)") .. " -> " .. (remoteHead or "(not checked)") .. (" (%d behind)"):format(behindCount or 0),
    "**Status:** " .. sanitizeLog(statusMsg),
    "",
    "**Updater Log:**",
    "```",
    logBlock,
    "```",
  }, "\n")
  return ("https://github.com/%s/issues/new?title=%s&body=%s"):format(
    Updater.REPO, urlEncode(title), urlEncode(body))
end

function Updater.reportIssue(reason)
  local url = Updater.buildIssueUrl(reason)
  addLog("> Opening GitHub issue report...")
  if love and love.system and love.system.openURL then
    local ok = love.system.openURL(url)
    if shell then
      shell.toast(ok ~= false and "Opening GitHub issue report..." or "Could not open browser", 3, ok ~= false and "info" or "error")
    end
    return ok ~= false, url
  end
  return false, url
end

function Updater.restartOnly()
  addLog("> Launching suite/restarter.lua...")
  return applyRestart()
end

function Updater.load(sh)
  shell = sh
  loadOptions()
  readLocalRelease()
end

-- Quotes a filesystem path for io.popen / os.execute. POSIX shells expand $ and backticks inside double
-- quotes, so paths are single-quoted there; cmd.exe only understands double quotes.
local function quotePath(p)
  if package.config:sub(1, 1) == "\\" then return '"' .. p:gsub('"', '\\"') .. '"' end
  return "'" .. p:gsub("'", "'\\''") .. "'"
end

function Updater.enter(sh)
  shell = sh or shell
  readLocalRelease()
  local root = repoRoot()
  if root and hasGitRepo(root) and not localHead then
    local f = io.popen("git -C " .. quotePath(root) .. " rev-parse --short HEAD 2>/dev/null")
    if f then
      local out = f:read("*l")
      f:close()
      if out and out:match("%x+") then localHead = out:match("(%x+)") end
    end
  end
  toastCurrentVersion()
end

function Updater.leave()
  if activeJob and activeJob.reqCh then activeJob.reqCh:push({ stop = true }) end
  activeJob = nil
end

function Updater.update()
  if not activeJob then return end
  local res = activeJob.resCh:pop()
  if res then finishJob(res) end
  local err = activeJob and activeJob.thread and activeJob.thread:getError()
  if err then
    activeJob = nil
    state = "error"
    statusMsg = "Updater thread error: " .. tostring(err)
    addLog(statusMsg)
  end
end

function Updater.status()
  local ver = earlyAccess and "EARLY ACCESS [shell]" or ((localRelease and localRelease.version) or "unknown")
  return ("Updater  |  %s (%s)  |  %s  |  %s"):format(Updater.REPO, Updater.BRANCH, ver, statusMsg)
end

local function inRect(r, x, y)
  return r ~= nil and x >= r[1] and x < r[1] + r[3] and y >= r[2] and y < r[2] + r[4]
end

local function stateColor()
  if state == "up_to_date" or state == "updated" then return T.ok end
  if state == "available" or state == "busy" then return T.warn end
  if state == "error" then return T.err end
  return T.dim
end

local function kindColor(kind)
  if kind == "missing" then return T.err end
  if kind == "outdated" then return T.warn end
  if kind == "deleted_remote" then return T.dim end
  return T.accentHi
end

local function kindTag(kind)
  if kind == "missing" then return "MISSING " end
  if kind == "outdated" then return "OUTDATED" end
  if kind == "deleted_remote" then return "REMOVED " end
  return "MODIFIED"
end

function Updater.draw(x, y, w, h)
  local d, lh = glue.draw, glue.host.lineHeight
  local pad = 16
  local innerW = w - pad * 2
  d.rect(x, y, w, h, T.bg)
  buttons = {}
  diffBoxRect = nil

  local cy = y + pad
  d.text("MONOLITH UPDATER", x + pad, cy, T.accent)
  local repoTxt = Updater.REPO .. "  [" .. Updater.BRANCH .. (earlyAccess and " - EXPERIMENTAL" or "") .. "]"
  d.text(repoTxt, x + w - pad - glue.textWidth(repoTxt), cy, earlyAccess and T.warn or T.dim)
  cy = cy + lh + 8

  local hasNewerRemote = remoteRelease and behindCount > 0
  local shownRel = hasNewerRemote and remoteRelease or localRelease
  local noteCount = shownRel and math.min(2, #(shownRel.notes or {})) or 0
  local cardLines = 2 + (earlyAccess and 1 or 0) + (1 + noteCount)
  local cardH = lh * cardLines + 18 + (cardLines - 1) * 3
  d.rect(x + pad, cy, innerW, cardH, T.panel)
  d.frame(x + pad, cy, innerW, cardH, earlyAccess and T.warn or T.border, 1)

  local ly = cy + 8
  d.text("Status: " .. statusMsg, x + pad + 10, ly, stateColor())
  ly = ly + lh + 3

  if earlyAccess then
    d.text("DEV MODE: " .. EXPERIMENTAL_WARNING:sub(1, 88), x + pad + 10, ly, T.warn)
    ly = ly + lh + 3
  end
  local lVer = (localRelease and localRelease.version) or "unknown"
  local rVer = remoteRelease and remoteRelease.version or nil
  local relLine = (hasNewerRemote and rVer and rVer ~= lVer)
    and ("Release: %s  ->  Latest: %s"):format(lVer, rVer)
    or ("Release: %s"):format(lVer)
  d.text(relLine, x + pad + 10, ly, T.ok)
  ly = ly + lh + 3
  for i = 1, noteCount do
    local note = shownRel.notes[i]
    if #note > 94 then note = note:sub(1, 91) .. "..." end
    d.text("  " .. note, x + pad + 10, ly, T.dim)
    ly = ly + lh + 3
  end

  local verLine = ("Local HEAD: %s    Remote %s: %s"):format(
    localHead or "(unknown)", Updater.BRANCH, remoteHead or "(not checked)")
  d.text(verLine, x + pad + 10, ly, T.text)
  cy = cy + cardH + 8

  local eaH = lh + 10
  local eaRect = { x + pad, cy, innerW, eaH }
  local mx, my = love.mouse.getPosition()
  local eaHot = inRect(eaRect, mx, my)
  d.rect(eaRect[1], eaRect[2], eaRect[3], eaRect[4], eaHot and T.selected or T.bar)
  d.frame(eaRect[1], eaRect[2], eaRect[3], eaRect[4], earlyAccess and T.warn or T.border, 1)
  local eaLabel = (earlyAccess and "[X] " or "[ ] ") .. "EARLY ACCESS UPDATER [DEV MODE - HIGHLY EXPERIMENTAL] (E)"
  d.text(eaLabel, eaRect[1] + 10, eaRect[2] + 5, earlyAccess and T.warn or T.dim)
  buttons[#buttons + 1] = { rect = eaRect, run = function() Updater.setEarlyAccess(not earlyAccess) end }
  cy = cy + eaH + 10

  local bigH = lh + 20
  local bigRect = { x + pad, cy, innerW, bigH }
  local bigHot = inRect(bigRect, mx, my)
  local canInstall = customBuildPrompt ~= "custom"
  local bigBg = not canInstall and T.bar or (bigHot and T.accentHi or T.accent)
  d.rect(bigRect[1], bigRect[2], bigRect[3], bigRect[4], bigBg)
  d.frame(bigRect[1], bigRect[2], bigRect[3], bigRect[4], canInstall and T.text or T.border, 1)
  local bigLabel = "INSTALL & RESTART (U)"
  if #diffFiles > 0 and customBuildPrompt == "select" then
    bigLabel = ("INSTALL %d SELECTED FILE(S) & RESTART (U)"):format(#Updater.getSelectedFiles())
  end
  d.text(bigLabel, bigRect[1] + math.floor((bigRect[3] - glue.textWidth(bigLabel)) / 2), bigRect[2] + 10,
    canInstall and T.text or T.dim)
  buttons[#buttons + 1] = { rect = bigRect, run = Updater.pullAndRestart }
  cy = cy + bigH + 8

  local specs = {
    { label = "Check Updates (C)", run = Updater.check },
    { label = "Restart Only (R)",  run = Updater.restartOnly },
    { label = "Report Issue (G)",  run = function() Updater.reportIssue() end, warn = (state == "error") },
    { label = "Close (Esc)",       run = function() if shell then shell.back() end end },
  }
  local bx, bh = x + pad, lh + 10
  for _, spec in ipairs(specs) do
    local bw = glue.textWidth(spec.label) + 18
    local r = { bx, cy, bw, bh }
    local hot = inRect(r, mx, my)
    d.rect(r[1], r[2], r[3], r[4], hot and T.selected or T.panel)
    d.frame(r[1], r[2], r[3], r[4], spec.warn and T.err or T.border, 1)
    d.text(spec.label, r[1] + 9, r[2] + 5, spec.warn and T.err or T.text)
    buttons[#buttons + 1] = { rect = r, run = spec.run }
    bx = bx + bw + 8
  end
  cy = cy + bh + 10

  if #diffFiles > 0 then
    if customBuildPrompt == "ask" then
      local askH = lh * 2 + 28
      d.rect(x + pad, cy, innerW, askH, T.panel)
      d.frame(x + pad, cy, innerW, askH, T.warn, 1)
      d.text(("Detected %d differing/missing file(s) vs %s. Are you on a custom Monolith build?"):format(#diffFiles, Updater.BRANCH),
        x + pad + 10, cy + 8, T.warn)
      local yBtn = { x + pad + 10, cy + 12 + lh, 230, lh + 8 }
      local nBtn = { x + pad + 250, cy + 12 + lh, 270, lh + 8 }
      d.rect(yBtn[1], yBtn[2], yBtn[3], yBtn[4], inRect(yBtn, mx, my) and T.selected or T.bar)
      d.frame(yBtn[1], yBtn[2], yBtn[3], yBtn[4], T.border, 1)
      d.text("Yes - Leave Versioning Alone (Y)", yBtn[1] + 8, yBtn[2] + 4, T.text)
      d.rect(nBtn[1], nBtn[2], nBtn[3], nBtn[4], inRect(nBtn, mx, my) and T.selected or T.bar)
      d.frame(nBtn[1], nBtn[2], nBtn[3], nBtn[4], T.accent, 1)
      d.text("No - Choose Files to Install (N)", nBtn[1] + 8, nBtn[2] + 4, T.text)
      buttons[#buttons + 1] = { rect = yBtn, run = function() Updater.answerCustomBuild(true) end }
      buttons[#buttons + 1] = { rect = nBtn, run = function() Updater.answerCustomBuild(false) end }
      cy = cy + askH + 8
    elseif customBuildPrompt == "custom" then
      local ch = lh + 14
      d.rect(x + pad, cy, innerW, ch, T.panel)
      d.frame(x + pad, cy, innerW, ch, T.border, 1)
      d.text("Custom Monolith build — versioning left alone.", x + pad + 10, cy + 7, T.dim)
      local swBtn = { x + w - pad - 170, cy + 3, 160, lh + 8 }
      d.rect(swBtn[1], swBtn[2], swBtn[3], swBtn[4], inRect(swBtn, mx, my) and T.selected or T.bar)
      d.frame(swBtn[1], swBtn[2], swBtn[3], swBtn[4], T.border, 1)
      d.text("Choose Files Anyway", swBtn[1] + 10, swBtn[2] + 4, T.text)
      buttons[#buttons + 1] = { rect = swBtn, run = function() Updater.answerCustomBuild(false) end }
      cy = cy + ch + 8
    elseif customBuildPrompt == "select" then
      local availH = math.max(90, y + h - pad - cy - 90)
      local listH = math.min(150, availH)
      diffBoxRect = { x + pad, cy, innerW, listH }
      d.rect(diffBoxRect[1], diffBoxRect[2], diffBoxRect[3], diffBoxRect[4], T.panel)
      d.frame(diffBoxRect[1], diffBoxRect[2], diffBoxRect[3], diffBoxRect[4], T.accent, 1)

      local hdrH = lh + 8
      d.text(("Files vs %s (%d/%d selected):"):format(Updater.BRANCH, #Updater.getSelectedFiles(), #diffFiles),
        x + pad + 10, cy + 4, T.text)
      local allBtn = { x + w - pad - 130, cy + 2, 58, lh + 4 }
      local noneBtn = { x + w - pad - 66, cy + 2, 58, lh + 4 }
      d.rect(allBtn[1], allBtn[2], allBtn[3], allBtn[4], inRect(allBtn, mx, my) and T.selected or T.bar)
      d.text("All", allBtn[1] + 18, allBtn[2] + 2, T.text)
      d.rect(noneBtn[1], noneBtn[2], noneBtn[3], noneBtn[4], inRect(noneBtn, mx, my) and T.selected or T.bar)
      d.text("None", noneBtn[1] + 14, noneBtn[2] + 2, T.text)
      buttons[#buttons + 1] = { rect = allBtn, run = function() Updater.selectAllFiles(true) end }
      buttons[#buttons + 1] = { rect = noneBtn, run = function() Updater.selectAllFiles(false) end }

      local listY = cy + hdrH
      local listInnerH = listH - hdrH - 4
      d.clip(x + pad + 4, listY, innerW - 8, listInnerH)
      local fy = listY - diffScroll
      local rowH = lh + 4
      for idx, item in ipairs(diffFiles) do
        if fy + rowH >= listY and fy <= listY + listInnerH then
          local rowRect = { x + pad + 6, fy, innerW - 12, rowH }
          local box = item.selected and "[x] " or "[ ] "
          local tag = kindTag(item.kind)
          d.text(box, rowRect[1] + 4, fy + 2, item.selected and T.ok or T.dim)
          local xOff = glue.textWidth(box) + 6
          d.text(tag, rowRect[1] + xOff, fy + 2, kindColor(item.kind))
          xOff = xOff + glue.textWidth(tag) + 10
          d.text(item.path, rowRect[1] + xOff, fy + 2, T.text)
          buttons[#buttons + 1] = { rect = rowRect, run = function() Updater.toggleFileSelection(idx) end }
        end
        fy = fy + rowH
      end
      d.unclip()
      cy = cy + listH + 8
    end
  end

  local logH = math.max(60, y + h - pad - cy)
  d.rect(x + pad, cy, innerW, logH, T.bar)
  d.frame(x + pad, cy, innerW, logH, T.border, 1)
  d.clip(x + pad + 8, cy + 6, innerW - 16, logH - 12)
  local logY = cy + 8 - logScroll
  for _, line in ipairs(logLines) do
    if logY + lh >= cy and logY <= cy + logH then
      d.text(line, x + pad + 10, logY, T.dim)
    end
    logY = logY + lh + 2
  end
  if #logLines == 0 then
    d.text("Click 'Check Updates' to compare the running Monolith folder with " .. Updater.REPO .. " (" .. Updater.BRANCH .. ").",
      x + pad + 10, cy + 8, T.dim)
  end
  d.unclip()
end

function Updater.keypressed(key, _, isrepeat, mods)
  if isrepeat then return end
  if mods and (mods.ctrl or mods.alt) then return end
  if customBuildPrompt == "ask" then
    if key == "y" then Updater.answerCustomBuild(true); return
    elseif key == "n" then Updater.answerCustomBuild(false); return end
  end
  if key == "c" then Updater.check()
  elseif key == "u" then Updater.pullAndRestart()
  elseif key == "r" then Updater.restartOnly()
  elseif key == "g" then Updater.reportIssue()
  elseif key == "e" then Updater.setEarlyAccess(not earlyAccess)
  elseif key == "escape" then if shell then shell.back() end end
end

function Updater.mousepressed(x, y, button)
  if button ~= 1 then return end
  for _, b in ipairs(buttons) do
    if inRect(b.rect, x, y) then b.run(); return end
  end
end

function Updater.wheelmoved(_, dy)
  local step = dy * (glue.host.lineHeight + 4) * 3
  local mx, my = love.mouse.getPosition()
  if diffBoxRect and inRect(diffBoxRect, mx, my) then
    diffScroll = math.max(0, diffScroll - step)
  else
    logScroll = math.max(0, logScroll - step)
  end
end

return Updater

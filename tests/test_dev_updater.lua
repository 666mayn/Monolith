package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local ROOT = "/tmp/monolith_dev_updater_test"
os.execute(("rm -rf %s && mkdir -p %s/my_projects/demo %s/tools/custom %s/suite %s/save"):format(ROOT, ROOT, ROOT, ROOT, ROOT, ROOT))
local function put(rel, text) local f = assert(io.open(ROOT .. "/" .. rel, "wb")); f:write(text); f:close() end
put("main.lua", "-- monolith root\n")
put("release.txt", "v0.0.8-alpha-dev\n- Live hot reload\n- Pop-out windows\n")
put("optin-release.txt", "v0.1.0-alpha-dev\n- General stability and bug fixes, optimization\n")
put("suite/shell.lua", "-- shell\n")
put("tools/profile_gc.lua", "-- gc\n")
put("tools/custom/helper.lua", "return 1\n")
put("my_projects/demo/main.lua", "print('demo')\n")

local function isDir(p) local r = os.execute(("[ -d '%s' ]"):format(p)); return r == true or r == 0 end
local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end }
local savedFiles = {}
love = {
  graphics = { newFont = function() return font end, setFont = function() end, setColor = function() end,
    rectangle = function() end, print = function() end, setScissor = function() end,
    getDimensions = function() return 1280, 720 end, clear = function() end, setBackgroundColor = function() end },
  window = { setTitle = function() end, getFullscreen = function() return false end, setFullscreen = function() return true end },
  system = { getOS = function() return "Linux" end },
  keyboard = { isDown = function() return false end },
  mouse = { getPosition = function() return 0, 0 end },
  filesystem = {
    getSource = function() return ROOT end,
    getSaveDirectory = function() return ROOT .. "/save" end,
    isFused = function() return false end,
    getInfo = function(p)
      if p == "" then return { type = "directory" } end
      if savedFiles[p] then return { type = "file", modtime = 1, size = #savedFiles[p] } end
      local full = ROOT .. "/" .. p
      local f = io.open(full, "rb")
      if f then local isd = f:read(0) == nil and isDir(full); f:close(); if isd then return { type = "directory" } end return { type = "file", modtime = 1, size = 10 } end
      if isDir(full) then return { type = "directory" } end
    end,
    getDirectoryItems = function(p)
      local full = p == "" and ROOT or (ROOT .. "/" .. p)
      local out = {}
      local h = io.popen(("ls -A1 '%s' 2>/dev/null"):format(full))
      if h then for line in h:lines() do out[#out + 1] = line end; h:close() end
      return out
    end,
    read = function(p)
      if savedFiles[p] then return savedFiles[p] end
      local f = io.open(ROOT .. "/" .. p, "rb")
      if not f then return nil, "missing" end
      local s = f:read("*a"); f:close(); return s
    end,
    write = function(p, text) savedFiles[p] = text; return true end,
    append = function(p, text) savedFiles[p] = (savedFiles[p] or "") .. text; return true end,
  },
}

local glue = require("suite.glue")
local Explorer = require("suite.explorer")
local Options = require("suite.tools.code.options")
local Restarter = require("suite.restarter")
local Updater = require("suite.tools.updater")
local Shell = require("suite.shell")

eq("devmode: off by default", glue.isDevMode(), false)
local tDirs, tFiles = glue.listTools("")
eq("tools: lists dir", tDirs[1], "custom")
eq("tools: lists file", tFiles[1], "profile_gc.lua")

local tRead, tErr = glue.fs.read("tools:custom/helper.lua")
eq("tools: fs.read works by default", tRead, "return 1\n")
local tWrote, tWErr = glue.fs.write("tools:custom/helper.lua", "return 2\n")
eq("tools: fs.write works by default (" .. tostring(tWErr) .. ")", tWrote, true)
eq("tools: fs.read sees updated file", glue.fs.read("tools:custom/helper.lua"), "return 2\n")

local dDirs, dFiles = glue.listDev("")
eq("devmode off: listDev dirs empty", #dDirs, 0)
eq("devmode off: listDev files empty", #dFiles, 0)
local dReadOff = glue.fs.read("dev:main.lua")
eq("devmode off: fs.read dev: refused", dReadOff, nil)
local dWriteOff = glue.fs.write("dev:main.lua", "-- nope\n")
eq("devmode off: fs.write dev: refused", dWriteOff, nil)

local ex = Explorer.new{ theme = { panel = {}, line = {}, dim = {}, bar = {}, menu = {}, menuSel = {}, text = {}, accent = {} } }
ex:refresh()
local function hasSection(label)
  for _, r in ipairs(ex.rows) do if r.kind == "section" and r.label == label then return true end end
  return false
end
ok("explorer: TOOLS section shown by default", hasSection("TOOLS"))
eq("explorer: MONOLITH (DEV) hidden when off", hasSection("MONOLITH (DEV)"), false)

glue.setDevMode(true)
eq("devmode: setDevMode(true)", glue.isDevMode(), true)
local dReadOn = glue.fs.read("dev:main.lua")
eq("devmode on: fs.read dev:main.lua works", dReadOn, "-- monolith root\n")
local dWriteOn = glue.fs.write("dev:main.lua", "-- updated\n")
eq("devmode on: fs.write dev:main.lua works", dWriteOn, true)
ex:refresh()
ok("explorer: MONOLITH (DEV) shown when on", hasSection("MONOLITH (DEV)"))

local refreshed = 0
local opts = Options.new{
  palette = {},
  shell = function() return { toast = function() end, broadcast = function() end } end,
  relayout = function() end,
  refreshExplorer = function() refreshed = refreshed + 1 end,
}
opts.load()
eq("options: devmode defaults off after load", glue.isDevMode(), false)
local dmItems = opts.devModeItems()
eq("options: devModeItems has On and Off", #dmItems, 2)
dmItems[1].run() -- On
eq("options: toggled Dev Mode On", glue.isDevMode(), true)
ok("options: refreshExplorer called", refreshed >= 1)
ok("options: devmode=on saved", (savedFiles["monolith_code_options.txt"] or ""):find("devmode=on", 1, true) ~= nil)
opts.load(true)
eq("options: reload keeps devmode=on", glue.isDevMode(), true)
opts.devModeItems()[2].run() -- Off
eq("options: toggled Dev Mode Off", glue.isDevMode(), false)

local filtered = Restarter.filterArgs({ "--windowed", "--md-child=updater", "--md-session=abc", "--md-nonce=1", "--md-geom=1,2,3,4,5", "--project=demo" })
eq("restarter: filterArgs count", #filtered, 2)
eq("restarter: keeps --windowed", filtered[1], "--windowed")
eq("restarter: keeps --project=demo", filtered[2], "--project=demo")

local cmdLua = Restarter.buildCommand("Linux", "/usr/bin/love", { ROOT, "--windowed" }, {
  delay = 1, luaBin = "/usr/bin/luajit", scriptPath = ROOT .. "/suite/restarter.lua",
})
ok("restarter: buildCommand with luajit includes --run-restart", cmdLua and cmdLua:find("--run-restart", 1, true) ~= nil)

local cmdFallback = Restarter.buildCommand("Windows", "C:\\Program Files\\LOVE\\love.exe", { "--windowed" }, { delay = 2 })
ok("restarter: Windows fallback uses ping", cmdFallback and cmdFallback:find("ping -n 3 127.0.0.1", 1, true) ~= nil)

local executed = {}
local okMain = Restarter.main({ "--run-restart", "--delay=0", "--os=Linux", "--", "/usr/bin/love", ROOT }, function(c) executed[#executed + 1] = c end)
eq("restarter: main succeeds", okMain, true)
ok("restarter: main executes relaunch", executed[1] and executed[1]:find("/usr/bin/love", 1, true) ~= nil)

eq("updater: id", Updater.id, "updater")
eq("updater: popoutOnly", Updater.popoutOnly, true)
eq("updater: repo", Updater.REPO, "666mayn/Monolith")
eq("updater: branch", Updater.BRANCH, "main")

Shell.register({ id = "code", title = "Code" })
Shell.register(Updater)
Shell.load({})
eq("updater: Shell.switch('updater') refused in main window", Shell.switch("updater"), false)

local parsedRel = Updater.parseRelease("v0.0.8-alpha-dev\n- Live hot reload\n- Pop-out windows\n")
eq("updater: parseRelease version", parsedRel and parsedRel.version, "v0.0.8-alpha-dev")
eq("updater: parseRelease notes count", parsedRel and #parsedRel.notes, 2)
local parsedPrefixed = Updater.parseRelease("Monolith-v0.0.8-alpha-dev\n- Feature\n")
eq("updater: parseRelease strips Monolith- prefix", parsedPrefixed and parsedPrefixed.version, "v0.0.8-alpha-dev")

local toasts = {}
local mockShell = {
  toast = function(msg, secs, kind) toasts[#toasts + 1] = { msg = msg, secs = secs, kind = kind } end,
  back = function() end,
}
Updater.load(mockShell)
Updater.enter(mockShell)
ok("updater: enter toasts current release version", toasts[#toasts] and toasts[#toasts].msg:find("v0.0.8-alpha-dev", 1, true) ~= nil)

local diffs, dirty = Updater.classifyDiffs(
  "A\tsuite/tools/ai.lua\nM\tsuite/shell.lua\nD\told_file.lua\n",
  "D\tsuite/tools/ai.lua\nM\tsuite/shell.lua\nM\tmain.lua\nA\told_file.lua\n",
  " M main.lua\n"
)
eq("updater: classifyDiffs detects dirty", dirty, true)
eq("updater: classifyDiffs count", #diffs, 4)
local byPath = {}
for _, d in ipairs(diffs) do byPath[d.path] = d end
eq("updater: missing file detected", byPath["suite/tools/ai.lua"] and byPath["suite/tools/ai.lua"].kind, "missing")
eq("updater: outdated file detected", byPath["suite/shell.lua"] and byPath["suite/shell.lua"].kind, "outdated")
eq("updater: modified file detected", byPath["main.lua"] and byPath["main.lua"].kind, "modified")
eq("updater: deleted_remote file detected", byPath["old_file.lua"] and byPath["old_file.lua"].kind, "deleted_remote")

local alreadyMatched, dirtyUntracked = Updater.classifyDiffs(
  "A\tsuite/tools/ai.lua\nM\tsuite/shell.lua\nD\told_file.lua\n",
  "",
  "?? my_projects/notes.txt\n"
)
eq("updater: classifyDiffs empty when working tree matches FETCH_HEAD", #alreadyMatched, 0)
eq("updater: classifyDiffs ignores untracked files for dirty", dirtyUntracked, false)

local ignoredShots, ignoredDirty = Updater.classifyDiffs(
  "A\treference_screenshots/new.png\nM\treference_screenshots/old.png\n",
  "D\treference_screenshots/new.png\nM\treference_screenshots/old.png\n",
  " M reference_screenshots/old.png\n"
)
eq("updater: reference_screenshots excluded from diffs", #ignoredShots, 0)
eq("updater: reference_screenshots excluded from dirty", ignoredDirty, false)

Updater.setEarlyAccess(true)
eq("updater: early access sets branch to shell", Updater.BRANCH, "shell")
eq("updater: isEarlyAccess true", Updater.isEarlyAccess(), true)
eq("updater: early access loads optin-release.txt", Updater.getState().localRelease and Updater.getState().localRelease.version, "v0.1.0-alpha-dev")
eq("updater: early access loads optin-release.txt notes", Updater.getState().localRelease and Updater.getState().localRelease.notes[1], "- General stability and bug fixes, optimization")
eq("updater: early access toasts experimental warning",
  toasts[#toasts] and toasts[#toasts].msg,
  "You are on an experimental version of Monolith installed from the development branch of the repo, use with caution. Check README for more information...")
ok("updater: early access persisted", (savedFiles["monolith_updater_options.txt"] or ""):find("early_access=on", 1, true) ~= nil)

Updater.setEarlyAccess(false)
eq("updater: disabling early access restores main branch", Updater.BRANCH, "main")
eq("updater: isEarlyAccess false", Updater.isEarlyAccess(), false)
ok("updater: disabling early access toasts release version", toasts[#toasts] and toasts[#toasts].msg:find("v0.0.8-alpha-dev", 1, true) ~= nil)

Updater.answerCustomBuild(true)
eq("updater: custom build leaves versioning alone", Updater.getState().customBuildPrompt, "custom")
eq("updater: pullAndRestart refused when custom build", Updater.pullAndRestart(), false)
Updater.answerCustomBuild(false)
eq("updater: non-custom build enters select mode", Updater.getState().customBuildPrompt, "select")
Updater.draw(0, 0, 780, 560)
Updater.setEarlyAccess(true, true)
Updater.draw(0, 0, 780, 560)
Updater.setEarlyAccess(false, true)

do
  local remoteRepo = "/tmp/monolith_dev_updater_remote"
  os.execute(("rm -rf %s && mkdir -p %s/suite"):format(remoteRepo, remoteRepo))
  local function rput(rel, text) local f = assert(io.open(remoteRepo .. "/" .. rel, "wb")); f:write(text); f:close() end
  rput("main.lua", "-- updated from main\n")
  rput("release.txt", "v0.0.9-main\n- Main release\n")
  rput("suite/shell.lua", "-- shell\n")
  os.execute(("cd %s && git init -q -b main && git config user.email t@t && git config user.name t && git add . && git commit -q -m main"):format(remoteRepo))
  os.execute(("cd %s && git checkout -q -b shell"):format(remoteRepo))
  rput("release.txt", "v0.0.10-shell\n- Shell experimental\n")
  rput("optin-release.txt", "v0.1.0-alpha-dev\n- General stability and bug fixes, optimization\n")
  rput("suite/shell.lua", "-- experimental shell\n")
  os.execute(("cd %s && git add . && git commit -q -m shell"):format(remoteRepo))

  local origUrl = Updater.REPO_URL
  Updater.REPO_URL = remoteRepo

  local function makeChan()
    local q = {}
    return {
      push = function(_, v) q[#q + 1] = v end,
      pop = function() return table.remove(q, 1) end,
      demand = function() return table.remove(q, 1) end,
    }
  end
  love.thread = {
    newChannel = makeChan,
    newThread = function(code)
      local fn = assert(load(code))
      return {
        start = function(_, reqCh, resCh)
          local origDemand = reqCh.demand
          reqCh._fn = fn
          reqCh._res = resCh
          reqCh.demand = function(self)
            local v = origDemand(self)
            if v == nil then return { stop = true } end
            return v
          end
        end,
      }
    end,
  }
  local lastReq, lastRes
  love.thread.newThread = function(code)
    local fn = assert(load(code))
    return {
      start = function(_, reqCh, resCh)
        lastReq, lastRes = reqCh, resCh
        local origPush = reqCh.push
        reqCh.push = function(self, v)
          origPush(self, v)
          if not v.stop then
            origPush(self, { stop = true })
            fn(reqCh, resCh)
          end
        end
      end,
    }
  end

  Updater.setEarlyAccess(false, true)
  eq("nogit: check main starts without error", Updater.check(), true)
  Updater.update(0.016)
  local stMain = Updater.getState()
  eq("nogit: main state is available", stMain.state, "available")
  eq("nogit: main remoteRelease parsed", stMain.remoteRelease and stMain.remoteRelease.version, "v0.0.9-main")

  Updater.setEarlyAccess(true, true)
  eq("nogit: check shell starts without error", Updater.check(), true)
  Updater.update(0.016)
  local stShell = Updater.getState()
  eq("nogit: shell branch used", stShell.branch, "shell")
  eq("nogit: shell state is available", stShell.state, "available")
  eq("nogit: shell remoteRelease parsed from optin-release.txt", stShell.remoteRelease and stShell.remoteRelease.version, "v0.1.0-alpha-dev")

  Updater.answerCustomBuild(false)
  Updater.pullAndRestart()
  Updater.update(0.016)
  local fShell = assert(io.open(ROOT .. "/suite/shell.lua", "rb"))
  local gotShell = fShell:read("*a"); fShell:close()
  eq("nogit: installed suite/shell.lua from shell branch", gotShell, "-- experimental shell\n")
  ok("nogit: optin-release.txt exists on shell", io.open(ROOT .. "/optin-release.txt", "rb") ~= nil)

  Updater.setEarlyAccess(false, true)
  eq("nogit: check main after shell starts", Updater.check(), true)
  Updater.update(0.016)
  eq("nogit: rollback from ask without selecting custom", Updater.pullAndRestart(), true)
  Updater.update(0.016)
  local fMain = assert(io.open(ROOT .. "/suite/shell.lua", "rb"))
  local gotMain = fMain:read("*a"); fMain:close()
  eq("nogit: reverted suite/shell.lua back to main", gotMain, "-- shell\n")
  eq("nogit: deleted shell-only optin-release.txt on rollback", io.open(ROOT .. "/optin-release.txt", "rb"), nil)
  local stAfter = Updater.getState()
  eq("nogit: HEAD moved back to main", stAfter.localHead, stMain.remoteHead)

  love.thread = nil
  Updater.REPO_URL = origUrl
  Updater.setEarlyAccess(false, true)
  os.execute(("rm -rf %s"):format(remoteRepo))
end

do
  ok("updater: persistent log written", type(savedFiles["monolith_updater.log"]) == "string" and #savedFiles["monolith_updater.log"] > 0)
  local openedUrl
  love.system.openURL = function(u) openedUrl = u; return true end
  local okOpen, url = Updater.reportIssue("pull failed")
  ok("updater: reportIssue opens URL", okOpen == true and type(openedUrl) == "string")
  ok("updater: issue URL targets GitHub repo", url:find("https://github.com/666mayn/Monolith/issues/new?", 1, true) == 1)
  ok("updater: issue URL includes version", url:find(Updater.getState().localRelease.version, 1, true) ~= nil)
  ok("updater: issue URL does not leak ROOT path", url:find("monolith_dev_updater_test", 1, true) == nil)
end

os.execute(("rm -rf %s"):format(ROOT))
print(("test_dev_updater: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end

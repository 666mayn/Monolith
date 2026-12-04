-- suite/tools/tool_installer.lua
-- Curated & Community Tool Installer for Monolith (MONOLITH > Tool Installer).
-- Pulls listings from:
--   1. 666mayn (https://github.com/666mayn) — backported Monolith tools, tagged [tested]
--   2. awesome-love2d (https://github.com/love2d-community/awesome-love2d) — tagged [experimental] until verified
--   3. Local tools/ folder — manual tools auto-wrapped via suite/tool_suite_template.lua
-- Supports toggling [experimental] <-> [tested] tags, [installed] status badges,
-- category/source/tag filtering, live search, background git clone + ToolGrabber wiring,
-- and clean restart via suite/restarter.lua.

local glue = require("suite.glue")
local Template = require("suite.tool_suite_template")
local ToolGrabber = require("suite.tool_grabber")
local restarter = require("suite.restarter")

local ToolInstaller = {
  id = "tool_installer",
  title = "Tool Installer",
  window = { width = 860, height = 620 },
  AWESOME_URL = "https://raw.githubusercontent.com/love2d-community/awesome-love2d/master/README.md",
  MAYN_API_URL = "https://api.github.com/users/666mayn/repos?per_page=100",
  CACHE_REL = "suite/registry_cache.lua",
}

local T = {
  bg      = { 0.08, 0.09, 0.115, 1 },
  panel   = { 0.12, 0.135, 0.175, 1 },
  bar     = { 0.10, 0.11, 0.145, 1 },
  border  = { 0.24, 0.28, 0.38, 1 },
  accent  = { 0.35, 0.55, 0.95, 1 },
  selected= { 0.22, 0.34, 0.60, 1 },
  text    = { 0.90, 0.92, 0.96, 1 },
  dim     = { 0.54, 0.58, 0.67, 1 },
  ok      = { 0.45, 0.85, 0.55, 1 },
  warn    = { 0.95, 0.78, 0.35, 1 },
  err     = { 0.95, 0.40, 0.40, 1 },
}

local loadCode = loadstring or load
local shell
local statusMsg = "Click 'Refresh Catalog (R)' to fetch 666mayn & awesome-love2d tools."
local catalog = {}
local manualList = {}
local installedMap = {}
local tagOverrides = {}
local filterTab = "all"   -- all | 666mayn | awesome-love2d | tested | experimental | installed | manual
local searchQuery = ""
local buttons = {}
local scrollY = 0
local pendingRestart = false
local activeJob = nil
local nextReqId = 0
local pickerState = nil   -- { item, stagingDir, candidates } when repo has multiple top-level entries

local BUILTIN_IDS = {
  monolith = true,
  monolith_ai_assistant = true,
  g3d_map_editor = true,
  multi_display = true,
  ultimate_ui_template = true,
}
local MONOLITH_IDS = {
  monolith = true,
  monolith_ai_assistant = true,
}

local THREAD_CODE = [[
local reqCh, resCh = ...
local function quoteArg(s, isWin)
  if isWin then return '"' .. s:gsub('"', '\\"') .. '"' end
  return "'" .. s:gsub("'", "'\\''") .. "'"
end
local function fetchUrl(url, isWin)
  local cmd
  if isWin then
    cmd = 'curl.exe -sSL -A "Monolith-ToolInstaller" ' .. quoteArg(url, true) .. ' 2>&1'
  else
    cmd = 'curl -sSL -A "Monolith-ToolInstaller" ' .. quoteArg(url, false) .. ' 2>&1'
  end
  local f = io.popen(cmd)
  if not f then return false, "failed to launch curl" end
  local out = f:read("*a") or ""
  local ok = f:close()
  return (ok == true or ok == 0), out
end
while true do
  local req = reqCh:demand()
  if not req or req.stop then break end
  if req.kind == "refresh" then
    local ok1, awesomeMd = fetchUrl(req.awesomeUrl, req.isWin)
    local ok2, maynJson = fetchUrl(req.maynUrl, req.isWin)
    resCh:push({
      id = req.id,
      kind = "refresh",
      ok = ok1 or ok2,
      awesomeMd = ok1 and awesomeMd or "",
      maynJson = ok2 and maynJson or "",
    })
  elseif req.kind == "clone" then
    local qDir = quoteArg(req.repoDir, req.isWin)
    local qUrl = quoteArg(req.cloneUrl, req.isWin)
    if req.isWin then
      local wq = quoteArg(req.repoDir:gsub("/", "\\"), true)
      os.execute('if exist ' .. wq .. ' rmdir /s /q ' .. wq)
    else
      os.execute('rm -rf ' .. qDir)
    end
    local f = io.popen("git clone --depth 1 " .. qUrl .. " " .. qDir .. " 2>&1")
    local out, ok = "", false
    if f then out = f:read("*a") or ""; ok = f:close() end
    resCh:push({
      id = req.id,
      kind = "clone",
      ok = (ok == true or ok == 0),
      out = out,
      item = req.item,
      repoDir = req.repoDir,
    })
  end
end
]]

-- Parse awesome-love2d README.md into catalog entries (all default to [experimental]).
function ToolInstaller.parseAwesomeReadme(md)
  if type(md) ~= "string" or md == "" then return {} end
  local out, seen = {}, {}
  local category = "General"
  for line in md:gmatch("[^\r\n]+") do
    local h2 = line:match("^##%s+(.+)$") or line:match("^###%s+(.+)$")
    if h2 then
      category = h2:gsub("%b[]", ""):match("^%s*(.-)%s*$")
    else
      local name, url, rest = line:match("^%s*[%*%-]%s*%[([^%]]+)%]%((https?://github%.com/[^%s%)]+)%)%s*(.*)$")
      if name and url and not seen[url] and category ~= "Contents" and category ~= "Table of Contents" then
        seen[url] = true
        local desc = (rest or ""):gsub("^[%s%-%–%—:]+", ""):match("^%s*(.-)%s*$")
        local owner = url:match("github%.com/([^/]+)/") or "community"
        local id = Template.sanitizeId(name)
        if not Template.RESERVED_IDS[id] then
          out[#out + 1] = {
            id = id,
            title = name,
            url = url,
            cloneUrl = url:gsub("/+$", "") .. ".git",
            author = owner,
            category = category ~= "" and category or "General",
            description = desc ~= "" and desc or ("LÖVE tool/library by " .. owner),
            source = "awesome-love2d",
            defaultTag = "experimental",
          }
        end
      end
    end
  end
  return out
end

local function unescapeJsonStr(s)
  return (s or ""):gsub('\\"', '"'):gsub("\\\\", "\\"):gsub("\\/", "/"):gsub("\\n", " ")
end

-- Lightweight pure-Lua parser for GitHub /users/666mayn/repos JSON array.
function ToolInstaller.parseGitHubReposJson(jsonStr)
  if type(jsonStr) ~= "string" or jsonStr == "" then return {} end
  local out = {}
  -- Split top-level repo objects cleanly by matching `"html_url":"https://github.com/..."` blocks
  for obj in jsonStr:gmatch("%b{}") do
    local name = obj:match('"name"%s*:%s*"([^"]+)"')
    local htmlUrl = obj:match('"html_url"%s*:%s*"(https://github%.com/[^"]+)"')
    local cloneUrl = obj:match('"clone_url"%s*:%s*"([^"]+)"')
    local desc = obj:match('"description"%s*:%s*"((?:[^"\\]|\\.)*)"')
      or obj:match('"description"%s*:%s*"([^"]*)"')
    if name and htmlUrl and cloneUrl then
      local id = Template.sanitizeId(name)
      if not Template.RESERVED_IDS[id] then
        out[#out + 1] = {
          id = id,
          title = name,
          url = htmlUrl,
          cloneUrl = cloneUrl,
          author = "666mayn",
          category = "666mayn",
          description = (desc and desc ~= "") and unescapeJsonStr(desc) or "Backported Monolith tool by 666mayn",
          source = "666mayn",
          defaultTag = "tested",
          isBuiltin = BUILTIN_IDS[id] == true,
          isMonolith = MONOLITH_IDS[id] == true,
        }
      end
    end
  end
  return out
end

local function saveCache(items)
  local root = glue.editorRoot()
  if not root then return end
  local lines = { "-- Cached tool catalog (666mayn + awesome-love2d)", "return {" }
  for _, e in ipairs(items or {}) do
    lines[#lines + 1] = ("  { id = %q, title = %q, url = %q, cloneUrl = %q, author = %q, category = %q, description = %q, source = %q, defaultTag = %q },"):format(
      e.id or "", e.title or "", e.url or "", e.cloneUrl or "", e.author or "",
      e.category or "", e.description or "", e.source or "", e.defaultTag or "experimental"
    )
  end
  lines[#lines + 1] = "}"
  local f = io.open(root .. "/" .. ToolInstaller.CACHE_REL, "wb")
  if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end

local function loadCache()
  local root = glue.editorRoot()
  if not root then return end
  local f = io.open(root .. "/" .. ToolInstaller.CACHE_REL, "rb")
  if not f then return end
  local raw = f:read("*a"); f:close()
  local fn = loadCode(raw, "registry_cache")
  if not fn then return end
  local ok, tbl = pcall(fn)
  if ok and type(tbl) == "table" then catalog = tbl end
end

local function refreshState()
  local root = glue.editorRoot()
  installedMap = {}
  for _, e in ipairs(ToolGrabber.loadManifest(root)) do
    installedMap[e.id] = e
  end
  tagOverrides = ToolGrabber.loadTags(root)
  manualList = ToolGrabber.scanManualTools(root)
end

function ToolInstaller.effectiveTag(item)
  if tagOverrides[item.id] then return tagOverrides[item.id] end
  return item.defaultTag or "experimental"
end

function ToolInstaller.toggleTag(item)
  local root = glue.editorRoot()
  local cur = ToolInstaller.effectiveTag(item)
  local nextTag = (cur == "tested") and "experimental" or "tested"
  tagOverrides[item.id] = ToolGrabber.setTag(root, item.id, nextTag)
  statusMsg = ("Marked '%s' as [%s]."):format(item.title or item.id, nextTag)
  if shell then shell.toast(statusMsg, 2.5, nextTag == "tested" and "ok" or "warn") end
  return nextTag
end

function ToolInstaller.isBuiltin(item)
  return item and (item.isBuiltin or BUILTIN_IDS[item.id] == true) or false
end

function ToolInstaller.isMonolith(item)
  return item and (item.isMonolith or MONOLITH_IDS[item.id] == true) or false
end

function ToolInstaller.isInstalled(item)
  if not item then return false end
  return ToolInstaller.isBuiltin(item) or installedMap[item.id] ~= nil
end

function ToolInstaller.openUpdater()
  if not shell then return false end
  local pop = shell.popout and shell.popout()
  if pop and pop.away and pop:away("updater") then
    pop:focus("updater")
    return true
  end
  if shell.popOut then
    return shell.popOut("updater")
  end
  return false
end

function ToolInstaller.filteredItems()
  if filterTab == "manual" then return manualList end
  local q = searchQuery:lower()
  local out = {}
  for _, item in ipairs(catalog) do
    local tag = ToolInstaller.effectiveTag(item)
    local isInst = ToolInstaller.isInstalled(item)
    local tabOk = (filterTab == "all")
      or (filterTab == "666mayn" and item.source == "666mayn")
      or (filterTab == "awesome-love2d" and item.source == "awesome-love2d")
      or (filterTab == "tested" and tag == "tested")
      or (filterTab == "experimental" and tag == "experimental")
      or (filterTab == "installed" and isInst)
    if tabOk then
      if q == ""
        or (item.title or ""):lower():find(q, 1, true)
        or (item.description or ""):lower():find(q, 1, true)
        or (item.category or ""):lower():find(q, 1, true)
      then
        out[#out + 1] = item
      end
    end
  end
  return out
end

local function startWorker(req)
  if activeJob then
    if shell then shell.toast("Tool Installer is busy...", 2) end
    return false
  end
  if not (love and love.thread) then return false end
  local isWin = love.system and love.system.getOS and love.system.getOS() == "Windows"
  nextReqId = nextReqId + 1
  req.id = nextReqId
  req.isWin = isWin
  local reqCh = love.thread.newChannel()
  local resCh = love.thread.newChannel()
  local thread = love.thread.newThread(THREAD_CODE)
  thread:start(reqCh, resCh)
  reqCh:push(req)
  activeJob = { kind = req.kind, thread = thread, reqCh = reqCh, resCh = resCh }
  return true
end

function ToolInstaller.refreshRegistry()
  statusMsg = "Fetching 666mayn & awesome-love2d catalogs..."
  return startWorker({
    kind = "refresh",
    awesomeUrl = ToolInstaller.AWESOME_URL,
    maynUrl = ToolInstaller.MAYN_API_URL,
  })
end

function ToolInstaller.installRepoItem(item)
  local root = glue.editorRoot()
  if not root or type(item) ~= "table" or not item.cloneUrl then return false end
  if ToolInstaller.isInstalled(item) then
    if ToolInstaller.isMonolith(item) then return ToolInstaller.openUpdater() end
    return false
  end
  local repoDir = root .. "/suite/tools/installed/_staging_" .. item.id
  statusMsg = ("Cloning %s (%s)..."):format(item.title, item.url)
  return startWorker({
    kind = "clone",
    cloneUrl = item.cloneUrl,
    repoDir = repoDir,
    item = item,
  })
end

function ToolInstaller.finishPicker(choice)
  if not pickerState then return false end
  local root = glue.editorRoot()
  local ps = pickerState
  pickerState = nil
  if not choice then
    if package.config:sub(1, 1) == "\\" then
      local wdir = ps.stagingDir:gsub("/", "\\")
      os.execute(('if exist "%s" rmdir /s /q "%s"'):format(wdir, wdir))
    else
      os.execute(("rm -rf '%s'"):format(ps.stagingDir:gsub("'", "'\\''")))
    end
    statusMsg = "Cancelled installation of " .. tostring(ps.item.title)
    return false
  end
  local ok, err = ToolGrabber.extractAndInstall(root, ps.item, ps.stagingDir, choice.path, choice.kind)
  if not ok then
    statusMsg = "Extraction failed: " .. tostring(err)
    if shell then shell.toast(statusMsg, 4, "error") end
    return false
  end
  pendingRestart = true
  refreshState()
  statusMsg = ("Extracted '%s' from %s [INSTALLED]. Restart Monolith to load it."):format(choice.name, ps.item.title)
  if shell then shell.toast(statusMsg, 4, "ok") end
  return true
end

function ToolInstaller.integrateManual(item)
  local root = glue.editorRoot()
  if not root or type(item) ~= "table" then return false end
  local ok, res = ToolGrabber.installTool(root, {
    id = item.id, title = item.title, innerModule = item.innerModule, source = "manual",
  })
  if not ok then
    statusMsg = "Integration failed: " .. tostring(res)
    if shell then shell.toast(statusMsg, 4, "error") end
    return false
  end
  pendingRestart = true
  refreshState()
  statusMsg = ("Integrated '%s' [installed]. Restart Monolith to load it."):format(item.id)
  if shell then shell.toast(statusMsg, 4, "ok") end
  return true
end

function ToolInstaller.uninstall(id)
  local root = glue.editorRoot()
  ToolGrabber.uninstallTool(root, id)
  pendingRestart = true
  refreshState()
  statusMsg = ("Uninstalled '%s'. Restart Monolith to apply."):format(id)
  if shell then shell.toast(statusMsg, 3, "info") end
end

function ToolInstaller.restartNow()
  local ok, err = restarter.restart({ delay = 1 })
  if not ok then
    statusMsg = "Restart failed: " .. tostring(err)
    if shell then shell.toast(statusMsg, 4, "error") end
    return false
  end
  local popout = shell and shell.popout and shell.popout()
  if popout and popout.requestHostQuit then popout:requestHostQuit() end
  if shell and shell.closeWindow then shell.closeWindow() end
  return true
end

function ToolInstaller.load(sh)
  shell = sh
  loadCache()
  refreshState()
end

function ToolInstaller.enter(sh)
  shell = sh or shell
  if #catalog == 0 then loadCache() end
  refreshState()
end

function ToolInstaller.leave()
  if activeJob and activeJob.reqCh then activeJob.reqCh:push({ stop = true }) end
  activeJob = nil
end

function ToolInstaller.update()
  if not activeJob then return end
  local res = activeJob.resCh:pop()
  if res then
    if activeJob.reqCh then activeJob.reqCh:push({ stop = true }) end
    activeJob = nil
    if res.kind == "refresh" then
      local maynItems = ToolInstaller.parseGitHubReposJson(res.maynJson)
      local awesomeItems = ToolInstaller.parseAwesomeReadme(res.awesomeMd)
      local combined, seen = {}, {}
      for _, it in ipairs(maynItems) do seen[it.id] = true; combined[#combined + 1] = it end
      for _, it in ipairs(awesomeItems) do if not seen[it.id] then seen[it.id] = true; combined[#combined + 1] = it end end
      if #combined > 0 then
        catalog = combined
        saveCache(catalog)
        scrollY = 0
        statusMsg = ("Loaded %d 666mayn [tested] + %d awesome-love2d [experimental] tools."):format(#maynItems, #awesomeItems)
        if shell then shell.toast(statusMsg, 4, "ok") end
      else
        statusMsg = "Could not fetch catalog (check network/curl)."
        if shell then shell.toast(statusMsg, 4, "error") end
      end
    elseif res.kind == "clone" then
      if not res.ok then
        statusMsg = "Git clone failed: " .. tostring(res.out)
        if shell then shell.toast("Clone failed", 4, "error") end
      else
        local info = ToolGrabber.inspectRepoContents(res.repoDir, res.item.id)
        if info.autoPath then
          local ok, err = ToolGrabber.extractAndInstall(glue.editorRoot(), res.item, res.repoDir, info.autoPath, info.autoKind)
          if not ok then
            statusMsg = "Auto-integration failed: " .. tostring(err)
            if shell then shell.toast(statusMsg, 4, "error") end
          else
            pendingRestart = true
            refreshState()
            statusMsg = ("Extracted '%s' for %s [INSTALLED]. Restart Monolith to load it."):format(info.autoPath, res.item.title)
            if shell then shell.toast(statusMsg, 4, "ok") end
          end
        elseif #info.candidates > 0 then
          pickerState = { item = res.item, stagingDir = res.repoDir, candidates = info.candidates }
          statusMsg = ("Pick the library folder/file to extract from %s (skips tests/demos/assets)."):format(res.item.title)
        else
          local ok, err = ToolGrabber.installFromRepo(glue.editorRoot(), res.item, res.repoDir)
          if not ok then
            statusMsg = "Auto-integration failed: " .. tostring(err)
            if shell then shell.toast(statusMsg, 4, "error") end
          else
            pendingRestart = true
            refreshState()
            statusMsg = ("Installed '%s' [INSTALLED]. Restart Monolith to load it."):format(res.item.title)
            if shell then shell.toast(statusMsg, 4, "ok") end
          end
        end
      end
    end
  end
end

function ToolInstaller.status()
  return ("Tool Installer  |  %d catalog tools  |  %s"):format(#catalog, statusMsg)
end

local function inRect(r, x, y)
  return r ~= nil and x >= r[1] and x < r[1] + r[3] and y >= r[2] and y < r[2] + r[4]
end

function ToolInstaller.draw(x, y, w, h)
  local d, lh = glue.draw, glue.host.lineHeight
  local pad = 14
  local innerW = w - pad * 2
  d.rect(x, y, w, h, T.bg)
  buttons = {}

  local cy = y + pad
  d.text("MONOLITH TOOL INSTALLER", x + pad, cy, T.accent)
  local hint = "666mayn [tested]  |  awesome-love2d [experimental]"
  d.text(hint, x + w - pad - glue.textWidth(hint), cy, T.dim)
  cy = cy + lh + 6

  -- Status bar
  d.rect(x + pad, cy, innerW, lh + 14, T.panel)
  d.frame(x + pad, cy, innerW, lh + 14, T.border, 1)
  d.text(statusMsg, x + pad + 10, cy + 7, pendingRestart and T.warn or T.text)
  cy = cy + lh + 20

  -- Action buttons
  local mx, my = love.mouse.getPosition()
  local actions = {
    { label = "Refresh Catalog (R)", run = ToolInstaller.refreshRegistry },
    { label = pendingRestart and "RESTART MONOLITH NOW" or "Restart Monolith", run = ToolInstaller.restartNow, hi = pendingRestart },
    { label = "Close (Esc)", run = function() if shell then shell.back() end end },
  }
  local bx, bh = x + pad, lh + 10
  for _, spec in ipairs(actions) do
    local bw = glue.textWidth(spec.label) + 18
    local r = { bx, cy, bw, bh }
    d.rect(r[1], r[2], r[3], r[4], spec.hi and T.accent or (inRect(r, mx, my) and T.selected or T.panel))
    d.frame(r[1], r[2], r[3], r[4], spec.hi and T.text or T.border, 1)
    d.text(spec.label, r[1] + 9, r[2] + 5, T.text)
    buttons[#buttons + 1] = { rect = r, run = spec.run }
    bx = bx + bw + 8
  end
  cy = cy + bh + 8

  -- Filter tabs
  local tabs = {
    { id = "all", label = "All" },
    { id = "666mayn", label = "666mayn" },
    { id = "awesome-love2d", label = "awesome-love2d" },
    { id = "tested", label = "Tested" },
    { id = "experimental", label = "Experimental" },
    { id = "installed", label = "Installed" },
    { id = "manual", label = "Manual" },
  }
  bx = x + pad
  for _, tb in ipairs(tabs) do
    local bw = glue.textWidth(tb.label) + 16
    local r = { bx, cy, bw, lh + 8 }
    local active = (filterTab == tb.id)
    d.rect(r[1], r[2], r[3], r[4], active and T.selected or T.bar)
    d.frame(r[1], r[2], r[3], r[4], active and T.accent or T.border, 1)
    d.text(tb.label, r[1] + 8, r[2] + 4, active and T.text or T.dim)
    buttons[#buttons + 1] = { rect = r, run = function() filterTab = tb.id; scrollY = 0 end }
    bx = bx + bw + 6
  end
  cy = cy + lh + 14

  -- Search bar
  d.rect(x + pad, cy, innerW, lh + 10, T.bar)
  d.frame(x + pad, cy, innerW, lh + 10, T.border, 1)
  local sTxt = searchQuery ~= "" and ("Search: " .. searchQuery) or "Type to search tools, categories, or descriptions..."
  d.text(sTxt, x + pad + 10, cy + 5, searchQuery ~= "" and T.text or T.dim)
  cy = cy + lh + 16

  -- Optional library picker when a cloned repo has multiple top-level folders/files
  if pickerState then
    local pH = lh * 2 + 28
    d.rect(x + pad, cy, innerW, pH, T.panel)
    d.frame(x + pad, cy, innerW, pH, T.warn, 1)
    d.text(("Select ONLY the library folder/file to extract from %s (skips tests/demos/assets):"):format(pickerState.item.title),
      x + pad + 10, cy + 6, T.warn)
    local px = x + pad + 10
    for _, cand in ipairs(pickerState.candidates) do
      local cw = glue.textWidth(cand.name) + 16
      if px + cw < x + w - pad - 80 then
        local cr = { px, cy + 10 + lh, cw, lh + 8 }
        d.rect(cr[1], cr[2], cr[3], cr[4], inRect(cr, mx, my) and T.selected or T.bar)
        d.frame(cr[1], cr[2], cr[3], cr[4], T.accent, 1)
        d.text(cand.name, cr[1] + 8, cr[2] + 4, T.text)
        buttons[#buttons + 1] = { rect = cr, run = function() ToolInstaller.finishPicker(cand) end }
        px = px + cw + 6
      end
    end
    local cancelR = { x + w - pad - 76, cy + 10 + lh, 66, lh + 8 }
    d.rect(cancelR[1], cancelR[2], cancelR[3], cancelR[4], inRect(cancelR, mx, my) and T.selected or T.bar)
    d.frame(cancelR[1], cancelR[2], cancelR[3], cancelR[4], T.err, 1)
    d.text("Cancel", cancelR[1] + 10, cancelR[2] + 4, T.text)
    buttons[#buttons + 1] = { rect = cancelR, run = function() ToolInstaller.finishPicker(nil) end }
    cy = cy + pH + 8
  end

  -- Tool list
  local listH = math.max(80, y + h - pad - cy)
  d.rect(x + pad, cy, innerW, listH, T.bar)
  d.frame(x + pad, cy, innerW, listH, T.border, 1)
  d.clip(x + pad + 4, cy + 4, innerW - 8, listH - 8)

  local items = ToolInstaller.filteredItems()
  local iy = cy + 8 - scrollY
  if #items == 0 then
    d.text("No tools match this filter. Click 'Refresh Catalog (R)' to load listings.", x + pad + 12, iy, T.dim)
  elseif filterTab == "manual" then
    for _, item in ipairs(items) do
      local rowH = lh + 14
      if iy + rowH >= cy and iy <= cy + listH then
        d.rect(x + pad + 8, iy, innerW - 16, rowH, T.panel)
        d.frame(x + pad + 8, iy, innerW - 16, rowH, item.integrated and T.ok or T.border, 1)
        d.text(("tools/%s  %s"):format(item.file, item.integrated and "[installed]" or "[manual]"), x + pad + 16, iy + 7, T.text)
        local btnLbl = item.integrated and "Uninstall" or "Auto-Integrate"
        local btnR = { x + w - pad - 134, iy + 3, 118, lh + 8 }
        d.rect(btnR[1], btnR[2], btnR[3], btnR[4], inRect(btnR, mx, my) and T.selected or T.bar)
        d.frame(btnR[1], btnR[2], btnR[3], btnR[4], item.integrated and T.err or T.accent, 1)
        d.text(btnLbl, btnR[1] + 10, btnR[2] + 4, T.text)
        buttons[#buttons + 1] = {
          rect = btnR,
          run = function() if item.integrated then ToolInstaller.uninstall(item.id) else ToolInstaller.integrateManual(item) end end,
        }
      end
      iy = iy + rowH + 6
    end
  else
    for _, item in ipairs(items) do
      local rowH = lh * 2 + 16
      if iy + rowH >= cy and iy <= cy + listH then
        local isInst = ToolInstaller.isInstalled(item)
        local isMono = ToolInstaller.isMonolith(item)
        local isBuiltin = ToolInstaller.isBuiltin(item)
        local tag = ToolInstaller.effectiveTag(item)
        d.rect(x + pad + 8, iy, innerW - 16, rowH, T.panel)
        d.frame(x + pad + 8, iy, innerW - 16, rowH, isInst and T.ok or T.border, 1)

        local tx = x + pad + 16
        d.text(item.title or item.id, tx, iy + 6, T.text)
        tx = tx + glue.textWidth(item.title or item.id) + 10

        local tagStr = "[" .. tag .. "]"
        local tagW = glue.textWidth(tagStr) + 8
        local tagR = { tx - 4, iy + 4, tagW, lh + 4 }
        d.rect(tagR[1], tagR[2], tagR[3], tagR[4], T.bar)
        d.text(tagStr, tx, iy + 6, tag == "tested" and T.ok or T.warn)
        buttons[#buttons + 1] = { rect = tagR, run = function() ToolInstaller.toggleTag(item) end }
        tx = tx + tagW + 6

        if isInst then
          d.text("[INSTALLED]", tx, iy + 6, T.ok)
          tx = tx + glue.textWidth("[INSTALLED]") + 8
        end
        d.text(item.category or item.source, tx, iy + 6, T.dim)

        local desc = item.description or ""
        if #desc > 88 then desc = desc:sub(1, 85) .. "..." end
        d.text(desc, x + pad + 16, iy + 10 + lh, T.dim)

        if isMono then
          local upLbl = "Open Updater"
          local upW = glue.textWidth(upLbl) + 20
          local upR = { x + w - pad - upW - 18, iy + 10, upW, lh + 8 }
          d.rect(upR[1], upR[2], upR[3], upR[4], inRect(upR, mx, my) and T.selected or T.bar)
          d.frame(upR[1], upR[2], upR[3], upR[4], T.accent, 1)
          d.text(upLbl, upR[1] + 10, upR[2] + 4, T.text)
          buttons[#buttons + 1] = { rect = upR, run = ToolInstaller.openUpdater }
        elseif isInst then
          local instLbl = "[INSTALLED]"
          local instW = glue.textWidth(instLbl) + 18
          local instR = { x + w - pad - instW - 18, iy + 10, instW, lh + 8 }
          d.rect(instR[1], instR[2], instR[3], instR[4], T.bar)
          d.frame(instR[1], instR[2], instR[3], instR[4], T.ok, 1)
          d.text(instLbl, instR[1] + 9, instR[2] + 4, T.ok)
          if not isBuiltin then
            local rmLbl = "Remove"
            local rmW = glue.textWidth(rmLbl) + 16
            local rmR = { instR[1] - rmW - 8, iy + 10, rmW, lh + 8 }
            d.rect(rmR[1], rmR[2], rmR[3], rmR[4], inRect(rmR, mx, my) and T.selected or T.bar)
            d.frame(rmR[1], rmR[2], rmR[3], rmR[4], T.err, 1)
            d.text(rmLbl, rmR[1] + 8, rmR[2] + 4, T.err)
            buttons[#buttons + 1] = { rect = rmR, run = function() ToolInstaller.uninstall(item.id) end }
          end
        else
          local btnR = { x + w - pad - 108, iy + 10, 88, lh + 8 }
          d.rect(btnR[1], btnR[2], btnR[3], btnR[4], inRect(btnR, mx, my) and T.selected or T.bar)
          d.frame(btnR[1], btnR[2], btnR[3], btnR[4], T.ok, 1)
          d.text("Install", btnR[1] + 18, btnR[2] + 4, T.text)
          buttons[#buttons + 1] = {
            rect = btnR,
            run = function() ToolInstaller.installRepoItem(item) end,
          }
        end
      end
      iy = iy + rowH + 6
    end
  end
  d.unclip()
end

function ToolInstaller.textinput(t)
  if type(t) == "string" and t ~= "" then
    searchQuery = searchQuery .. t
    scrollY = 0
  end
end

function ToolInstaller.keypressed(key, _, isrepeat, mods)
  if isrepeat then return end
  if key == "backspace" then
    searchQuery = searchQuery:sub(1, math.max(0, #searchQuery - 1))
    scrollY = 0
    return
  end
  if key == "escape" then
    if searchQuery ~= "" then searchQuery = ""; scrollY = 0
    elseif shell then shell.back() end
    return
  end
  if mods and (mods.ctrl or mods.alt) then return end
  if key == "r" and searchQuery == "" then ToolInstaller.refreshRegistry() end
end

function ToolInstaller.mousepressed(x, y, button)
  if button ~= 1 then return end
  for _, b in ipairs(buttons) do
    if inRect(b.rect, x, y) then b.run(); return end
  end
end

function ToolInstaller.wheelmoved(_, dy)
  scrollY = math.max(0, scrollY - dy * (glue.host.lineHeight + 4) * 3)
end

return ToolInstaller

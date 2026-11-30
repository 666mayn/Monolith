-- suite/tools/build.lua
-- The Build tool (Alt+4): packs the open project into a clean `<name>.love` and nothing else.
--
--   B / Enter   build the .love          R   rescan the project          O   choose the output folder
--   C           copy the output path     Mouse wheel scrolls the lists
--
-- The packing rules live in suite/build.lua (an ALLOWLIST: main.lua, conf.lua, code, assets, exported UI / map
-- files, licences; Monolith itself and every editor file stay out). This tool is only the screen: it shows what
-- WILL go in, what stays out and why, runs the build, and reports. A .love is a ZIP with main.lua at its root;
-- run it with `love MyGame.love`, or fuse it with the LÖVE executable for a standalone build.
--
-- The project is read from disk, so unsaved work is refused (save it in Code / Map first). Default output
-- folder: <Monolith folder>/build/<project>/ ; a folder chosen with O is remembered per project
-- (monolith_build.txt in the save folder). UNTESTED inside a real LÖVE window, like the other new tools:
-- the packing core is covered by tests/test_build.lua.

local glue = require("suite.glue")
local Project = require("suite.project")
local Build = require("suite.build")

local B = { id = "build", title = "Build" }

local shell
local scan, last            -- scan = Build.collect() result for the open project; last = { ok, text, warnings } of the latest build
local lines, stale = nil, true   -- cached display lines; stale = rebuild them on the next draw
local scroll = 0
local buttons = {}
local outDirs = {}          -- project name -> chosen output folder
local SETTINGS = "monolith_build.txt"

local fs = {
  list = function(rel) return glue.listFolder(rel) end,
  size = function(rel) return glue.projectFileSize(rel) end,
  read = function(rel) return glue.readProjectBytes(rel) end,
}

------------------------------------------------------------------ settings --

local function loadSettings()
  outDirs = {}
  local ok, text = pcall(function() return love.filesystem.getInfo(SETTINGS) and love.filesystem.read(SETTINGS) end)
  if not ok or type(text) ~= "string" then return end
  for name, path in text:gmatch("([^\t\r\n]+)\t([^\r\n]+)") do outDirs[name] = path end
end

local function saveSettings()
  local out = {}
  for name, path in pairs(outDirs) do out[#out + 1] = name .. "\t" .. path end
  table.sort(out)
  pcall(love.filesystem.write, SETTINGS, table.concat(out, "\n") .. "\n")
end

local function outDir()
  local name = Project.name()
  return outDirs[name] or glue.buildDir(name) or "(no folder)"
end

local function outPath()
  return (outDir():gsub("[/\\]+$", "")) .. "/" .. Build.fileName(Project.name())
end

------------------------------------------------------------------------ scan --

local function rescan()
  scroll = 0
  scan = Project.hasProject() and Build.collect(fs) or nil
  stale = true
end

-- tools with unsaved work that belongs to the project (the build reads the files on disk)
local function unsaved()
  local out = {}
  for _, t in ipairs(shell.tools()) do
    if t ~= B then
      local f = t.blocksSwitch or t.dirty
      if f then
        local ok, d = pcall(f)
        if ok and d then out[#out + 1] = t.title end
      end
    end
  end
  return out
end

local function build()
  if not Project.hasProject() then return shell.toast("Open a project first (Ctrl+Shift+O, or File > New Project in Code)", 4, "error") end
  local u = unsaved()
  if #u > 0 then return shell.toast("Save unsaved work first (" .. table.concat(u, ", ") .. "); the build packs the files on disk", 5, "error") end
  local res, err, sc = Build.run{ fs = fs, outPath = outPath(), write = glue.writeReal }
  if sc then scan = sc end
  if res then
    last = { ok = true, text = ("Built %s  -  %d files, %s"):format(res.path, res.files, Build.sizeText(res.bytes)), warnings = res.warnings }
    shell.toast("Built " .. Build.fileName(Project.name()) .. " (" .. res.files .. " files, " .. Build.sizeText(res.bytes) .. ")", 4, "ok")
  else
    last = { ok = false, text = "Build failed: " .. tostring(err), warnings = {} }
    shell.toast("Build failed: " .. tostring(err), 6, "error")
  end
  stale = true
end

local function chooseOutput()
  if not Project.hasProject() then return shell.toast("Open a project first", 3, "error") end
  shell.prompt{
    label = "Build output folder (absolute path)", text = outDir(), selectAll = true,
    onSubmit = function(text)
      text = (text or ""):match("^%s*(.-)%s*$"):gsub("\\", "/")
      if text == "" then
        outDirs[Project.name()] = nil              -- empty = back to the default folder
      elseif not glue.isAbsolute(text) then
        shell.toast("Type an absolute folder path, like C:/builds or /home/me/builds", 4, "error"); return "keep"
      else
        outDirs[Project.name()] = text
      end
      saveSettings(); stale = true
    end,
  }
end

local function copyPath()
  glue.host.clipboardSet(outPath())
  shell.toast("Copied " .. outPath(), 2.5, "ok")
end

--------------------------------------------------------------------- content --

local function theme()
  local T = shell.theme
  return { text = T.text, dim = T.dim, ok = T.ok, err = T.error, accent = T.accent, bar = T.bar, bg = T.bg,
           warn = { 0.95, 0.75, 0.30, 1 }, panel = T.panel }
end

local function buildLines()
  local C = theme()
  local L = {}
  local function add(text, color, indent) L[#L + 1] = { text = text, color = color or C.text, indent = indent or 0 } end
  if not scan then
    add("No project open.", C.warn)
    add("Open one with Ctrl+Shift+O (or File > New Project in the Code tool), then come back here.", C.dim)
    return L
  end
  if last then
    add(last.text, last.ok and C.ok or C.err)
    for _, w in ipairs(last.warnings or {}) do add("warning: " .. w, C.warn, 1) end
    add("")
  end
  for _, e in ipairs(scan.errors) do add("ERROR: " .. e, C.err) end
  for _, w in ipairs(scan.warnings) do add("warning: " .. w, C.warn) end
  if #scan.errors + #scan.warnings > 0 then add("") end

  add(("PACKED  -  %d files, %s"):format(#scan.files, Build.sizeText(scan.bytes)), C.accent)
  add(("code %d   assets %d   data %d   licences %d"):format(scan.counts.code, scan.counts.asset, scan.counts.data, scan.counts.license), C.dim, 1)
  -- one line per top-level folder (root files together)
  local groups, order = {}, {}
  for _, f in ipairs(scan.files) do
    local top = f.path:match("^([^/]+)/") or "(root)"
    if not groups[top] then groups[top] = { n = 0, bytes = 0 }; order[#order + 1] = top end
    groups[top].n, groups[top].bytes = groups[top].n + 1, groups[top].bytes + (f.size or 0)
  end
  table.sort(order, function(a, b) if a == "(root)" then return true elseif b == "(root)" then return false end return a:lower() < b:lower() end)
  for _, top in ipairs(order) do
    add(("%-22s %5d files   %s"):format(top == "(root)" and "(project root)" or (top .. "/"), groups[top].n, Build.sizeText(groups[top].bytes)), C.text, 1)
  end
  add("")
  add(("LEFT OUT  -  %d"):format(scan.excludedCount), C.accent)
  -- group the reasons
  local byReason, reasons = {}, {}
  for _, e in ipairs(scan.excluded) do
    if not byReason[e.reason] then byReason[e.reason] = {}; reasons[#reasons + 1] = e.reason end
    local t = byReason[e.reason]; t[#t + 1] = e.path
  end
  table.sort(reasons)
  for _, r in ipairs(reasons) do
    local t = byReason[r]
    local sample = {}
    for i = 1, math.min(3, #t) do sample[#sample + 1] = t[i] end
    add(("%s  (%d)"):format(r, #t), C.dim, 1)
    add(table.concat(sample, ", ") .. (#t > 3 and ", ..." or ""), C.dim, 2)
  end
  if scan.excludedCount == 0 then add("nothing: every file in the project is a game file", C.dim, 1) end
  return L
end

------------------------------------------------------------------- contract --

function B.load(sh)
  shell = sh
  loadSettings()
end

function B.enter() rescan() end

function B.projectChanged()
  last = nil
  rescan()
end

function B.status()
  if not Project.hasProject() then return "Build: no project open" end
  return "Build: " .. Project.name() .. "  >  " .. outPath()
end

function B.keypressed(key, _, isrepeat, mods)
  if isrepeat then return end
  mods = mods or {}
  if mods.ctrl or mods.alt then return end
  if key == "b" or key == "return" or key == "kpenter" then build()
  elseif key == "r" or key == "f5" then rescan(); shell.toast("Rescanned", 1.5)
  elseif key == "o" then chooseOutput()
  elseif key == "c" then copyPath() end
end

function B.wheelmoved(_, dy) scroll = scroll - dy * glue.host.lineHeight * 3 end

local ACTIONS = { build = build, rescan = function() rescan(); shell.toast("Rescanned", 1.5) end, output = chooseOutput, copy = copyPath }

function B.mousepressed(x, y, button)
  if button ~= 1 then return end
  for _, b in ipairs(buttons) do
    if x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then ACTIONS[b.id](); return end
  end
end

function B.draw(x, y, w, h)
  local d, host = glue.draw, glue.host
  local C, lh = theme(), host.lineHeight
  d.rect(x, y, w, h, C.bg)
  local pad = 16
  local cx, cy = x + pad, y + pad

  d.text("BUILD  -  pack the open project into a .love", cx, cy, C.accent)
  cy = cy + lh * 1.6
  if Project.hasProject() then
    local P = Project.get()
    local cf = P.config
    d.text(("Project   %s"):format(P.name), cx, cy, C.text); cy = cy + lh * 1.2
    local win = (cf.width and cf.height) and (cf.width .. "x" .. cf.height) or "default window"
    d.text(("Game      %s   |   %s   |   LOVE %s%s"):format(cf.title or "(no title)", win, cf.version or "(not set)",
      cf.missing and "   |   no conf.lua" or (cf.error and ("   |   conf.lua: " .. cf.error:sub(1, 60)) or "")), cx, cy, C.dim); cy = cy + lh * 1.2
  end
  d.text("Output    " .. outPath(), cx, cy, C.text)
  cy = cy + lh * 1.8

  -- buttons
  buttons = {}
  local bx, bh = cx, lh + 10
  for _, spec in ipairs{ { "build", "Build .love  (B)" }, { "rescan", "Rescan  (R)" }, { "output", "Output folder...  (O)" }, { "copy", "Copy path  (C)" } } do
    local bw = glue.textWidth(spec[2]) + 24
    local primary = spec[1] == "build"
    d.rect(bx, cy, bw, bh, primary and { 0.19, 0.30, 0.52, 1 } or C.panel)
    d.frame(bx, cy, bw, bh, primary and C.accent or C.dim, 1)
    d.text(spec[2], bx + 12, cy + 5, C.text)
    buttons[#buttons + 1] = { id = spec[1], x = bx, y = cy, w = bw, h = bh }
    bx = bx + bw + 10
  end
  cy = cy + bh + lh

  -- the scrolling lists
  if stale or not lines then lines = buildLines(); stale = false end
  local viewH = y + h - pad - cy
  if viewH < lh then return end
  local content = #lines * lh
  scroll = math.max(0, math.min(scroll, math.max(0, content - viewH)))
  d.clip(x, cy, w, viewH)
  local ly = cy - scroll
  for _, l in ipairs(lines) do
    if ly + lh >= cy and ly <= cy + viewH and l.text ~= "" then d.text(l.text, cx + l.indent * 20, ly, l.color) end
    ly = ly + lh
  end
  d.unclip()
  if content > viewH then
    local tx, th = x + w - 6, viewH * viewH / content
    d.rect(tx, cy + (viewH - th) * (scroll / (content - viewH)), 4, th, C.dim)
  end
end

return B

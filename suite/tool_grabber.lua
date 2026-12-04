-- suite/tool_grabber.lua
-- Tool call wirer & auto-integrator for Monolith.
-- Validates, wraps (via suite/tool_suite_template.lua), manifests (suite/installed_tools.lua),
-- and wires Shell.register(...) calls for curated and manually added tools.

local Template = require("suite.tool_suite_template")
local glue = require("suite.glue")

local ToolGrabber = {}

local MANIFEST_REL = "suite/installed_tools.lua"
local TAGS_REL = "suite/tool_tags.lua"
local INSTALLED_DIR_REL = "suite/tools/installed"
local loadCode = loadstring or load

local function ensureDir(path)
  local sep = package.config:sub(1, 1)
  if sep == "\\" then
    os.execute(('if not exist "%s" mkdir "%s"'):format(path, path))
  else
    os.execute(("mkdir -p '%s'"):format(path:gsub("'", "'\\''")))
  end
end

local function readFile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function writeFile(path, text)
  local dir = path:match("^(.+)[/\\][^/\\]+$")
  if dir then ensureDir(dir) end
  local f, err = io.open(path, "wb")
  if not f then return false, err end
  f:write(text)
  f:close()
  return true
end

function ToolGrabber.verifySource(code, chunkName)
  if type(code) ~= "string" or code == "" then
    return false, "empty tool source"
  end
  local fn, err = loadCode(code, chunkName or "tool")
  if not fn then
    return false, "syntax error: " .. tostring(err)
  end
  return true
end

function ToolGrabber.prepareModule(mod, spec, existingIds)
  spec = spec or {}
  if type(mod) ~= "table" and type(mod) ~= "function" then
    return nil, "tool module must return a table or function"
  end
  local id = Template.sanitizeId(spec.id or (type(mod) == "table" and mod.id) or spec.title or "custom_tool")
  if Template.RESERVED_IDS[id] then
    return nil, ("tool id '%s' is reserved by a core Monolith tool"):format(id)
  end
  if existingIds and existingIds[id] then
    return nil, ("tool id '%s' is already registered"):format(id)
  end

  local needsWrap = type(mod) ~= "table"
    or type(mod.id) ~= "string"
    or type(mod.title) ~= "string"
    or type(mod.draw) ~= "function"
    or type(mod.status) ~= "function"

  if needsWrap then
    return Template.build(mod, {
      id = id,
      title = spec.title or (type(mod) == "table" and mod.title) or id,
      version = spec.version or (type(mod) == "table" and mod.version) or "0.1.0",
      author = spec.author or (type(mod) == "table" and mod.author) or "Curated",
      popoutOnly = spec.popoutOnly,
      window = spec.window,
    })
  end
  return mod
end

local function serializeValue(s)
  return ("%q"):format(tostring(s or ""))
end

function ToolGrabber.loadManifest(root)
  root = root or glue.editorRoot()
  if not root then return {} end
  local raw = readFile(root .. "/" .. MANIFEST_REL)
  if not raw then return {} end
  local fn = loadCode(raw, MANIFEST_REL)
  if not fn then return {} end
  local ok, tbl = pcall(fn)
  if ok and type(tbl) == "table" then return tbl end
  return {}
end

function ToolGrabber.saveManifest(root, entries)
  root = root or glue.editorRoot()
  if not root then return false, "missing Monolith root" end
  local lines = {
    "-- Auto-managed by suite/tool_grabber.lua (curated & manually integrated tools)",
    "return {",
  }
  for _, e in ipairs(entries or {}) do
    lines[#lines + 1] = ("  { id = %s, title = %s, version = %s, author = %s, module = %s, source = %s, enabled = %s },"):format(
      serializeValue(e.id),
      serializeValue(e.title),
      serializeValue(e.version or "0.1.0"),
      serializeValue(e.author or "Curated"),
      serializeValue(e.module),
      serializeValue(e.source or "curated"),
      (e.enabled ~= false) and "true" or "false"
    )
  end
  lines[#lines + 1] = "}"
  return writeFile(root .. "/" .. MANIFEST_REL, table.concat(lines, "\n") .. "\n")
end

-- Wire a Shell.register(require(...)) call directly into main.lua (idempotent).
function ToolGrabber.wireMain(mainPath, toolId, modPath)
  local id = Template.sanitizeId(toolId)
  if Template.RESERVED_IDS[id] then
    return false, "cannot wire reserved core tool id: " .. id
  end
  local raw = readFile(mainPath)
  if not raw then return false, "could not read " .. tostring(mainPath) end
  local marker = "-- [tool_grabber:" .. id .. "]"
  if raw:find(marker, 1, true) then
    return true, "already wired"
  end
  local callLine = ('Shell.register(require("%s")) %s'):format(modPath, marker)
  local anchor = "function love.load("
  local pos = raw:find(anchor, 1, true)
  local updated
  if pos then
    updated = raw:sub(1, pos - 1) .. callLine .. "\n\n" .. raw:sub(pos)
  else
    updated = raw .. "\n" .. callLine .. "\n"
  end
  return writeFile(mainPath, updated)
end

-- Remove a wired Shell.register(...) call from main.lua.
function ToolGrabber.unwireMain(mainPath, toolId)
  local id = Template.sanitizeId(toolId)
  local raw = readFile(mainPath)
  if not raw then return false, "could not read " .. tostring(mainPath) end
  local marker = "-- [tool_grabber:" .. id .. "]"
  local out = {}
  local changed = false
  for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
    if line:find(marker, 1, true) then
      changed = true
    else
      out[#out + 1] = line
    end
  end
  if not changed then return true, "not present" end
  local joined = table.concat(out, "\n"):gsub("\n\n\n+", "\n\n")
  return writeFile(mainPath, joined)
end

-- Install a curated or manual tool into suite/tools/installed/<id>.lua,
-- verify it compiles & conforms to the Shell contract, and update the manifest.
function ToolGrabber.installTool(root, spec, sourceCode, opts)
  root = root or glue.editorRoot()
  opts = opts or {}
  if not root then return false, "missing Monolith root" end
  if type(spec) ~= "table" then return false, "missing tool spec" end

  local id = Template.sanitizeId(spec.id or spec.title)
  if Template.RESERVED_IDS[id] then
    return false, ("tool id '%s' is reserved"):format(id)
  end

  local rawRel = INSTALLED_DIR_REL .. "/" .. id .. "_raw.lua"
  local suiteRel = INSTALLED_DIR_REL .. "/" .. id .. ".lua"
  local rawModPath = "suite.tools.installed." .. id .. "_raw"
  local suiteModPath = "suite.tools.installed." .. id

  if sourceCode then
    local okSrc, srcErr = ToolGrabber.verifySource(sourceCode, rawRel)
    if not okSrc then return false, srcErr end
    local wOk, wErr = writeFile(root .. "/" .. rawRel, sourceCode)
    if not wOk then return false, wErr end
    local wrapperCode = Template.scaffold(id, spec.title or id, rawModPath, {
      version = spec.version or "0.1.0",
      author = spec.author or "Curated",
      popoutOnly = spec.popoutOnly,
    })
    local wsOk, wsErr = writeFile(root .. "/" .. suiteRel, wrapperCode)
    if not wsOk then
      os.remove(root .. "/" .. rawRel)
      return false, wsErr
    end
  elseif spec.innerModule then
    local wrapperCode = Template.scaffold(id, spec.title or id, spec.innerModule, {
      version = spec.version or "0.1.0",
      author = spec.author or "Manual",
      popoutOnly = spec.popoutOnly,
    })
    local wsOk, wsErr = writeFile(root .. "/" .. suiteRel, wrapperCode)
    if not wsOk then return false, wsErr end
  else
    return false, "no sourceCode or innerModule provided"
  end

  -- Smoke-load the generated suite in a protected call before committing to manifest
  local prevPath = package.path
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. prevPath
  package.loaded[rawModPath] = nil
  package.loaded[suiteModPath] = nil
  local okReq, loaded = pcall(require, suiteModPath)
  package.path = prevPath
  if not okReq or type(loaded) ~= "table" or type(loaded.id) ~= "string" then
    os.remove(root .. "/" .. suiteRel)
    if sourceCode then os.remove(root .. "/" .. rawRel) end
    return false, "tool failed verification: " .. tostring(loaded)
  end

  local entries = ToolGrabber.loadManifest(root)
  local updated = false
  local entry = {
    id = id,
    title = spec.title or loaded.title or id,
    version = spec.version or "0.1.0",
    author = spec.author or "Curated",
    module = suiteModPath,
    source = spec.source or "curated",
    enabled = true,
  }
  for i, e in ipairs(entries) do
    if e.id == id then entries[i] = entry; updated = true; break end
  end
  if not updated then entries[#entries + 1] = entry end
  local mOk, mErr = ToolGrabber.saveManifest(root, entries)
  if not mOk then return false, mErr end

  if opts.wireMain then
    local wOk, wErr = ToolGrabber.wireMain(root .. "/main.lua", id, suiteModPath)
    if not wOk then return false, wErr end
  end

  return true, entry
end

function ToolGrabber.uninstallTool(root, toolId, opts)
  root = root or glue.editorRoot()
  opts = opts or {}
  if not root then return false, "missing Monolith root" end
  local id = Template.sanitizeId(toolId)
  local entries = ToolGrabber.loadManifest(root)
  local kept = {}
  local removed = false
  for _, e in ipairs(entries) do
    if e.id == id then removed = true else kept[#kept + 1] = e end
  end
  ToolGrabber.saveManifest(root, kept)
  os.remove(root .. "/" .. INSTALLED_DIR_REL .. "/" .. id .. ".lua")
  os.remove(root .. "/" .. INSTALLED_DIR_REL .. "/" .. id .. "_raw.lua")
  local repoDir = root .. "/" .. INSTALLED_DIR_REL .. "/" .. id .. "_repo"
  local libDir = root .. "/" .. INSTALLED_DIR_REL .. "/" .. id .. "_lib"
  if package.config:sub(1, 1) == "\\" then
    os.execute(('if exist "%s" rmdir /s /q "%s"'):format(repoDir, repoDir))
    os.execute(('if exist "%s" rmdir /s /q "%s"'):format(libDir, libDir))
  else
    os.execute(("rm -rf '%s' '%s'"):format(repoDir:gsub("'", "'\\''"), libDir:gsub("'", "'\\''")))
  end
  if opts.unwireMain ~= false then
    ToolGrabber.unwireMain(root .. "/main.lua", id)
  end
  return removed
end

function ToolGrabber.loadTags(root)
  root = root or glue.editorRoot()
  if not root then return {} end
  local raw = readFile(root .. "/" .. TAGS_REL)
  if not raw then return {} end
  local fn = loadCode(raw, TAGS_REL)
  if not fn then return {} end
  local ok, tbl = pcall(fn)
  if ok and type(tbl) == "table" then return tbl end
  return {}
end

function ToolGrabber.saveTags(root, tags)
  root = root or glue.editorRoot()
  if not root then return false, "missing Monolith root" end
  local keys = {}
  for k in pairs(tags or {}) do keys[#keys + 1] = k end
  table.sort(keys)
  local lines = { "-- Verification tags managed by suite/tool_grabber.lua", "return {" }
  for _, k in ipairs(keys) do
    lines[#lines + 1] = ("  [%s] = %s,"):format(serializeValue(k), serializeValue(tags[k]))
  end
  lines[#lines + 1] = "}"
  return writeFile(root .. "/" .. TAGS_REL, table.concat(lines, "\n") .. "\n")
end

function ToolGrabber.setTag(root, toolId, tag)
  local id = Template.sanitizeId(toolId)
  local tags = ToolGrabber.loadTags(root)
  tags[id] = (tag == "tested") and "tested" or "experimental"
  ToolGrabber.saveTags(root, tags)
  return tags[id]
end

local function fileExists(p)
  local f = io.open(p, "rb")
  if f then f:close(); return true end
  return false
end

-- Detect the Lua entry module inside a cloned repository folder.
function ToolGrabber.detectRepoEntry(repoDir, id)
  local baseMod = "suite.tools.installed." .. id .. "_repo"
  local candidates = {
    { file = "init.lua", mod = baseMod },
    { file = id .. ".lua", mod = baseMod .. "." .. id },
    { file = id .. "/init.lua", mod = baseMod .. "." .. id },
    { file = "src/init.lua", mod = baseMod .. ".src" },
    { file = "main.lua", mod = baseMod .. ".main" },
  }
  for _, c in ipairs(candidates) do
    if fileExists(repoDir .. "/" .. c.file) then
      return c.mod, c.file
    end
  end
  return nil, "no Lua entry point (init.lua / " .. id .. ".lua / main.lua) found"
end

-- Inspect a staged cloned repo to auto-detect the clean library folder/file
-- (e.g. `g3d/` inside groverburger/g3d) or return top-level candidates for user selection.
function ToolGrabber.inspectRepoContents(repoDir, id)
  id = Template.sanitizeId(id)
  if fileExists(repoDir .. "/" .. id .. "/init.lua") then
    return { autoPath = id, autoKind = "dir", candidates = { { name = id .. "/", path = id, kind = "dir" } } }
  end
  if fileExists(repoDir .. "/" .. id .. ".lua") then
    return { autoPath = id .. ".lua", autoKind = "file", candidates = { { name = id .. ".lua", path = id .. ".lua", kind = "file" } } }
  end
  if fileExists(repoDir .. "/src/init.lua") then
    return { autoPath = "src", autoKind = "dir", candidates = { { name = "src/", path = "src", kind = "dir" } } }
  end
  if fileExists(repoDir .. "/lib/" .. id .. ".lua") then
    return { autoPath = "lib/" .. id .. ".lua", autoKind = "file", candidates = { { name = "lib/" .. id .. ".lua", path = "lib/" .. id .. ".lua", kind = "file" } } }
  end

  local ignore = {
    [".git"] = true, [".github"] = true, ["tests"] = true, ["test"] = true,
    ["assets"] = true, ["examples"] = true, ["example"] = true, ["docs"] = true,
    ["conf.lua"] = true,
  }
  local candidates = {}
  local isWin = package.config:sub(1, 1) == "\\"
  local winRepo = isWin and repoDir:gsub("/", "\\") or repoDir
  local cmd = isWin and ('dir /b "' .. winRepo .. '" 2>nul') or ("ls -A1 '" .. repoDir:gsub("'", "'\\''") .. "' 2>/dev/null")
  local h = io.popen(cmd)
  if h then
    for name in h:lines() do
      if not ignore[name] and not name:match("^%.") then
        local full = repoDir .. "/" .. name
        local isDir = false
        if isWin then
          local wfull = full:gsub("/", "\\")
          local r = os.execute(('if exist "%s\\*" (exit 0) else (exit 1)'):format(wfull))
          isDir = (r == true or r == 0)
        else
          local r = os.execute(("[ -d '%s' ]"):format(full:gsub("'", "'\\''")))
          isDir = (r == true or r == 0)
        end
        if isDir then
          candidates[#candidates + 1] = { name = name .. "/", path = name, kind = "dir" }
        elseif name:match("%.lua$") then
          candidates[#candidates + 1] = { name = name, path = name, kind = "file" }
        end
      end
    end
    h:close()
  end
  table.sort(candidates, function(a, b) return a.name < b.name end)
  local autoPath, autoKind = nil, nil
  if #candidates == 1 then
    autoPath, autoKind = candidates[1].path, candidates[1].kind
  end
  return { autoPath = autoPath, autoKind = autoKind, candidates = candidates }
end

local function copySelectedPath(srcPath, dstPath, kind)
  local isWin = package.config:sub(1, 1) == "\\"
  if kind == "file" then
    local data = readFile(srcPath)
    if not data then return false, "could not read " .. srcPath end
    return writeFile(dstPath, data)
  end
  ensureDir(dstPath)
  if isWin then
    local r = os.execute(('xcopy /E /I /Y "%s" "%s" >nul'):format(srcPath:gsub("/", "\\"), dstPath:gsub("/", "\\")))
    return (r == true or r == 0), "xcopy failed"
  end
  local r = os.execute(("cp -R '%s'/. '%s'/"):format(srcPath:gsub("'", "'\\''"), dstPath:gsub("'", "'\\''")))
  return (r == true or r == 0), "cp failed"
end

local function removeDir(dir)
  if package.config:sub(1, 1) == "\\" then
    local wdir = dir:gsub("/", "\\")
    os.execute(('if exist "%s" rmdir /s /q "%s"'):format(wdir, wdir))
  else
    os.execute(("rm -rf '%s'"):format(dir:gsub("'", "'\\''")))
  end
end

-- Extract ONLY the chosen library folder/file from a staged repo clone, install it,
-- and clean up the staging directory so no demo/test/asset bloat remains.
function ToolGrabber.extractAndInstall(root, spec, stagingDir, chosenRel, chosenKind)
  root = root or glue.editorRoot()
  if not root or type(spec) ~= "table" then return false, "invalid args" end
  local id = Template.sanitizeId(spec.id or spec.title)
  local srcPath = stagingDir .. "/" .. chosenRel
  local ok, err

  if chosenKind == "file" then
    local code = readFile(srcPath)
    removeDir(stagingDir)
    if not code then return false, "missing file: " .. tostring(chosenRel) end
    return ToolGrabber.installTool(root, spec, code)
  end

  local libDir = root .. "/" .. INSTALLED_DIR_REL .. "/" .. id .. "_lib"
  removeDir(libDir)
  ok, err = copySelectedPath(srcPath, libDir, "dir")
  removeDir(stagingDir)
  if not ok then return false, err end

  local innerMod = "suite.tools.installed." .. id .. "_lib"
  if not fileExists(libDir .. "/init.lua") then
    -- Create a thin stub if the folder doesn't have init.lua
    local stubCode = ([[return {
  title = %q,
  version = %q,
  author = %q,
  draw = function(x, y, w, h, _, g)
    g.draw.text(%q .. " library extracted to suite/tools/installed/" .. %q .. "_lib", x + 16, y + 16, { 0.9, 0.92, 0.96, 1 })
    g.draw.text(%q, x + 16, y + 40, { 0.54, 0.58, 0.67, 1 })
  end,
}]]):format(spec.title or id, spec.version or "git", spec.author or "GitHub", spec.title or id, id, spec.description or "")
    return ToolGrabber.installTool(root, spec, stubCode)
  end

  return ToolGrabber.installTool(root, {
    id = id,
    title = spec.title or id,
    version = spec.version or "git",
    author = spec.author or "GitHub",
    source = spec.source or "github",
    innerModule = innerMod,
    popoutOnly = spec.popoutOnly,
  })
end

-- Wrap and register a cloned GitHub repo located at suite/tools/installed/<id>_repo.
function ToolGrabber.installFromRepo(root, spec, repoDir)
  root = root or glue.editorRoot()
  if not root or type(spec) ~= "table" then return false, "invalid args" end
  local id = Template.sanitizeId(spec.id or spec.title)
  repoDir = repoDir or (root .. "/" .. INSTALLED_DIR_REL .. "/" .. id .. "_repo")
  local entryMod, err = ToolGrabber.detectRepoEntry(repoDir, id)
  if not entryMod then
    -- Fallback: create a stub info wrapper so the repo is still accessible & inspectable
    local stubCode = ([[return {
  title = %q,
  version = %q,
  author = %q,
  draw = function(x, y, w, h, _, g)
    g.draw.text(%q .. " (library/repo installed at suite/tools/installed/" .. %q .. "_repo)", x + 16, y + 16, { 0.9, 0.92, 0.96, 1 })
    g.draw.text(%q, x + 16, y + 40, { 0.54, 0.58, 0.67, 1 })
  end,
}]]):format(spec.title or id, spec.version or "git", spec.author or "GitHub", spec.title or id, id, spec.description or "")
    return ToolGrabber.installTool(root, spec, stubCode)
  end
  return ToolGrabber.installTool(root, {
    id = id,
    title = spec.title or id,
    version = spec.version or "git",
    author = spec.author or "GitHub",
    source = spec.source or "github",
    innerModule = entryMod,
    popoutOnly = spec.popoutOnly,
  })
end

-- Discover manually dropped .lua tools in <root>/tools/ (excluding built-in helpers like profile_gc.lua).
function ToolGrabber.scanManualTools(root)
  root = root or glue.editorRoot()
  if not root then return {} end
  local items = {}
  local _, files = glue.listTools("")
  local manifest = ToolGrabber.loadManifest(root)
  local installed = {}
  for _, e in ipairs(manifest) do installed[e.id] = true end
  for _, fname in ipairs(files or {}) do
    if fname:match("%.lua$") and fname ~= "profile_gc.lua" then
      local id = Template.sanitizeId(fname:gsub("%.lua$", ""))
      if not Template.RESERVED_IDS[id] then
        items[#items + 1] = {
          id = id,
          title = id:gsub("_", " "),
          file = fname,
          innerModule = "tools." .. fname:gsub("%.lua$", ""),
          integrated = installed[id] == true,
        }
      end
    end
  end
  return items
end

-- Called by main.lua at startup: safely loads and registers all enabled installed tools.
function ToolGrabber.registerAll(Shell, root)
  if not Shell or type(Shell.register) ~= "function" then return 0 end
  root = root or glue.editorRoot()
  local entries = ToolGrabber.loadManifest(root)
  local existing = {}
  if Shell.tools then
    for _, t in ipairs(Shell.tools()) do existing[t.id] = true end
  end
  local count = 0
  for _, e in ipairs(entries) do
    if e.enabled ~= false and not existing[e.id] and type(e.module) == "string" then
      local ok, mod = xpcall(function() return require(e.module) end, debug.traceback)
      if ok and mod then
        local suite, err = ToolGrabber.prepareModule(mod, e, existing)
        if suite then
          Shell.register(suite)
          existing[suite.id] = true
          count = count + 1
        else
          print(("[tool_grabber] skipped '%s': %s"):format(tostring(e.id), tostring(err)))
        end
      else
        print(("[tool_grabber] failed to load '%s': %s"):format(tostring(e.id), tostring(mod)))
      end
    end
  end
  return count
end

return ToolGrabber

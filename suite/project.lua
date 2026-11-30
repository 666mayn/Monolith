-- suite/project.lua
-- THE active project: one table that the Code, Map, UI and Build tools all read, so they agree on where the
-- project lives and where its maps, levels, UI files and assets are.
--
--   local P = Project.get()
--   P.loaded      true when a project is open; false = the "no project" fallback (see below)
--   P.sandbox     not P.loaded
--   P.name        project name, or Project.NONE ("[no project]")
--   P.root_path   real folder of the project (fallback: Monolith's own folder)
--   P.maps_dir    <root>/maps          P.levels_dir  <root>/levels
--   P.ui_dir      <root>/ultimate_ui/ui     (where UI-editor exports land: the drop-in layout of the template)
--   P.assets_dir  <root>/assets
--   P.backup_dir  <Monolith>/ultimate_ui/exports   (the UI editor's safety copy, always Monolith's own folder)
--   P.config      what conf.lua says: { title, width, height, version, identity, missing, raw }
--   P.rel         the same folders project-relative: { maps, levels, ui, assets, ui_lib }
--
-- NO PROJECT OPEN: nothing breaks. The folders above point into Monolith's own folder, and the Map tool keeps
-- working on Monolith's maps/ and levels/ (and the UI editor keeps its exports/ backup), so every tool can be
-- tried standalone. Only those data folders are writable that way; code is never editable without a project.
--
-- File access (Project.read / write / mtime / list) goes to the open project through suite/glue.lua, or to the
-- fallback folders when none is open. The tools use these instead of picking a root themselves.
--
-- Pure Lua apart from suite/glue (no love.* here); Project.parseConf is pure.

local glue = require("suite.glue")

local Project = {}
Project.NONE = "[no project]"
Project.UI_LIB = "ultimate_ui"            -- where the UI template lives inside a game
Project.REL = { maps = "maps", levels = "levels", ui = Project.UI_LIB .. "/ui", assets = "assets", ui_lib = Project.UI_LIB }

------------------------------------------------------------------------ conf --

local function sandboxEnv()
  return setmetatable({ love = {} }, { __index = {
    math = math, string = string, table = table, tonumber = tonumber, tostring = tostring, type = type,
    pairs = pairs, ipairs = ipairs, select = select, unpack = unpack or table.unpack,
    os = { getenv = function() return nil end, time = os.time, date = os.date },
  } })
end

-- conf.lua text -> { title, width, height, version, identity, missing = false, raw = <the t table> }
-- or nil + reason. conf.lua runs in a bare environment (no io / love.filesystem), exactly like LÖVE runs it.
function Project.parseConf(text)
  if type(text) ~= "string" then return nil, "no conf.lua" end
  local env = sandboxEnv()
  local chunk, err
  if setfenv then
    chunk, err = loadstring(text, "=conf.lua")
    if chunk then setfenv(chunk, env) end
  else
    chunk, err = load(text, "=conf.lua", "t", env)
  end
  if not chunk then return nil, tostring(err) end
  local ok, rerr = pcall(chunk)
  if not ok then return nil, tostring(rerr) end
  if type(env.love.conf) ~= "function" then return nil, "conf.lua defines no love.conf" end
  local t = { window = {}, modules = {}, audio = {}, version = "11.5" }
  ok, rerr = pcall(env.love.conf, t)
  if not ok then return nil, tostring(rerr) end
  local w = type(t.window) == "table" and t.window or {}
  return {
    title = w.title, width = w.width, height = w.height, version = t.version, identity = t.identity,
    missing = false, raw = t,
  }
end

local function defaultConf()
  return { title = nil, width = 800, height = 600, version = nil, identity = nil, missing = true, raw = {} }
end

local function readText(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local t = f:read("*a"); f:close()
  return t
end

----------------------------------------------------------------------- state --

local confCache = {}          -- root -> { text, conf }

local function confFor(root, loaded)
  local text
  if loaded then text = glue.readProjectBytes("conf.lua") else text = root and readText(root .. "/conf.lua") end
  if not text then return defaultConf() end
  local c = confCache[root]
  if c and c.text == text then return c.conf end
  local conf, err = Project.parseConf(text)
  if not conf then conf = defaultConf(); conf.missing = false; conf.error = err end
  confCache[root] = { text = text, conf = conf }
  return conf
end

-- the active project (rebuilt on every call: it is cheap and can never go stale when a project is opened)
function Project.get()
  local loaded = glue.hasProject()
  local root = loaded and glue.projectRoot() or glue.editorRoot()
  local R = Project.REL
  local function under(rel) return root and (root .. "/" .. rel) or nil end
  return {
    loaded = loaded, sandbox = not loaded,
    name = loaded and glue.projectName() or Project.NONE,
    root_path = root,
    maps_dir = under(R.maps), levels_dir = under(R.levels), ui_dir = under(R.ui), assets_dir = under(R.assets),
    backup_dir = glue.exportsDir(),
    config = root and confFor(root, loaded) or defaultConf(),
    rel = R,
  }
end

function Project.hasProject() return glue.hasProject() end
function Project.name() return glue.hasProject() and glue.projectName() or Project.NONE end

------------------------------------------------------------------ file access --

-- project-relative paths ("maps/demo.lua"). With no project open only maps/ and levels/ of Monolith's own folder work.
function Project.read(rel)
  if glue.hasProject() then return glue.fs.read(rel) end
  return glue.sandboxRead(rel)
end

function Project.write(rel, text)
  if glue.hasProject() then return glue.fs.write(rel, text) end
  return glue.sandboxWrite(rel, text)
end

function Project.mtime(rel)
  if glue.hasProject() then return glue.fs.mtime(rel) end
  return glue.sandboxMtime(rel)
end

-- one folder: dirs, files (names only)
function Project.list(rel)
  if glue.hasProject() then return glue.listFolder(rel) end
  return glue.sandboxList(rel)
end

-- Write a UI-editor export straight into the open project: `rel` is the export's path as the editor names it
-- ("ultimate_ui/ui/main_menu.lua"), the file lands at the same place inside the project. No project open: nothing
-- to do (returns nil, "no project"); the editor still writes its backup copy.
-- Returns the project-relative path written, or nil + reason.
function Project.writeUiExport(rel, text)
  if not glue.hasProject() then return nil, "no project" end
  local ok, err = glue.writeFile(glue.projectName(), rel, text)
  if not ok then return nil, err end
  return rel
end

return Project

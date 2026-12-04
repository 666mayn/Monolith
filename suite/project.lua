local glue = require("suite.glue")

local Project = {}
Project.NONE = "[no project]"
Project.UI_LIB = "ultimate_ui"            -- where the UI template lives inside a game
Project.REL = { maps = "maps", levels = "levels", ui = Project.UI_LIB .. "/ui", assets = "assets", ui_lib = Project.UI_LIB }

local function sandboxEnv()
  return setmetatable({ love = {} }, { __index = {
    math = math, string = string, table = table, tonumber = tonumber, tostring = tostring, type = type,
    pairs = pairs, ipairs = ipairs, select = select, unpack = unpack or table.unpack,
    os = { getenv = function() return nil end, time = os.time, date = os.date },
  } })
end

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

function Project.list(rel)
  if glue.hasProject() then return glue.listFolder(rel) end
  return glue.sandboxList(rel)
end

function Project.writeUiExport(rel, text)
  if not glue.hasProject() then return nil, "no project" end
  local ok, err = glue.writeFile(glue.projectName(), rel, text)
  if not ok then return nil, err end
  return rel
end

return Project

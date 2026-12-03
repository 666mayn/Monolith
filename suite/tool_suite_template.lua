-- suite/tool_suite_template.lua
-- Self-building tool suite template for Monolith.
-- Wraps any minimal tool table (or standalone module) into a full Shell-contract-compliant
-- Monolith tool suite, and can also scaffold a standalone Lua suite file on disk when a
-- new tool is downloaded or added manually.

local glue = require("suite.glue")

local Template = {}

local RESERVED_IDS = {
  code = true, map = true, ui = true, build = true,
  ai = true, updater = true, tool_installer = true,
}

local function sanitizeId(raw)
  local s = tostring(raw or ""):lower():gsub("[^a-z0-9_]+", "_"):gsub("^_+", ""):gsub("_+$", "")
  if s == "" then s = "custom_tool" end
  return s
end

local function makeDefaultTheme()
  return {
    bg     = { 0.08, 0.09, 0.115, 1 },
    panel  = { 0.12, 0.135, 0.175, 1 },
    border = { 0.24, 0.28, 0.38, 1 },
    accent = { 0.35, 0.55, 0.95, 1 },
    text   = { 0.90, 0.92, 0.96, 1 },
    dim    = { 0.54, 0.58, 0.67, 1 },
    err    = { 0.95, 0.40, 0.40, 1 },
  }
end

-- Build a complete Monolith tool suite table from a partial tool spec or module.
-- `spec` may be:
--   - a table implementing any subset of the Shell tool contract
--   - a function(shell, glue) returning draw/update behavior
function Template.build(spec, opts)
  opts = opts or {}
  if type(spec) == "function" then
    spec = { draw = spec }
  end
  if type(spec) ~= "table" then
    return nil, "tool spec must be a table or function"
  end

  local rawId = opts.id or spec.id or opts.title or spec.title or "custom_tool"
  local id = sanitizeId(rawId)
  local title = tostring(opts.title or spec.title or id)
  local version = tostring(opts.version or spec.version or "0.1.0")
  local author = tostring(opts.author or spec.author or "Community")

  local theme = makeDefaultTheme()
  local shellRef = nil
  local area = { x = 0, y = 0, w = 800, h = 600 }
  local lastErr = nil

  local suite = {
    id = id,
    title = title,
    version = version,
    author = author,
    popoutOnly = spec.popoutOnly or opts.popoutOnly or false,
    fullscreen = spec.fullscreen or false,
    window = spec.window or opts.window or { width = 960, height = 640 },
    remote = spec.remote,
    _templated = true,
  }

  local function callInner(name, ...)
    local fn = spec[name]
    if type(fn) ~= "function" then return nil end
    local ok, res = pcall(fn, ...)
    if not ok then
      lastErr = tostring(res)
      return nil
    end
    return res
  end

  function suite.load(sh)
    shellRef = sh
    callInner("load", sh)
  end

  function suite.enter(sh)
    shellRef = sh or shellRef
    lastErr = nil
    callInner("enter", shellRef)
  end

  function suite.leave()
    callInner("leave")
  end

  function suite.layout(x, y, w, h)
    area.x, area.y, area.w, area.h = x, y, w, h
    callInner("layout", x, y, w, h)
  end

  function suite.update(dt)
    callInner("update", dt)
  end

  function suite.draw(x, y, w, h)
    local d, lh = glue.draw, glue.host.lineHeight
    d.rect(x, y, w, h, theme.bg)
    d.clip(x, y, w, h)
    if lastErr then
      d.text(title .. " (error)", x + 16, y + 16, theme.err)
      d.text(lastErr, x + 16, y + 22 + lh, theme.dim)
    elseif type(spec.draw) == "function" then
      local ok, err = pcall(spec.draw, x, y, w, h, shellRef, glue)
      if not ok then
        lastErr = tostring(err)
        d.text(title .. " draw error: " .. lastErr, x + 16, y + 16, theme.err)
      end
    else
      d.text(title .. "  v" .. version, x + 16, y + 16, theme.accent)
      d.text("Author: " .. author .. "  |  Ready.", x + 16, y + 22 + lh, theme.dim)
    end
    d.unclip()
  end

  function suite.status()
    local s = callInner("status")
    if type(s) == "string" and s ~= "" then return s end
    return ("%s v%s  |  by %s"):format(title, version, author)
  end

  for _, cb in ipairs({
    "keypressed", "keyreleased", "textinput",
    "mousepressed", "mousereleased", "mousemoved",
    "wheelmoved", "gamepadpressed", "resize",
    "filedropped", "projectChanged", "fullscreenChanged",
    "reloadOptions", "dirty", "blocksSwitch", "snapshot", "restore",
  }) do
    if type(spec[cb]) == "function" then
      suite[cb] = function(...) return callInner(cb, ...) end
    end
  end

  return suite
end

-- Generate a self-contained Lua suite file that wraps a raw tool module using ToolSuiteTemplate.
function Template.scaffold(id, title, innerRequirePath, opts)
  opts = opts or {}
  id = sanitizeId(id)
  title = tostring(title or id):gsub('"', '\\"')
  local reqPath = tostring(innerRequirePath or ("tools." .. id)):gsub('"', '\\"')
  local popoutStr = opts.popoutOnly and "true" or "false"
  return ([[-- Auto-generated Monolith tool suite wrapper (via suite/tool_suite_template.lua)
local Template = require("suite.tool_suite_template")
local inner = require("%s")

return Template.build(inner, {
  id = "%s",
  title = "%s",
  version = "%s",
  author = "%s",
  popoutOnly = %s,
})
]]):format(
    reqPath,
    id,
    title,
    tostring(opts.version or "0.1.0"):gsub('"', '\\"'),
    tostring(opts.author or "Curated"):gsub('"', '\\"'),
    popoutStr
  )
end

Template.RESERVED_IDS = RESERVED_IDS
Template.sanitizeId = sanitizeId

return Template

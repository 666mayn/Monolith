-- suite/paths.lua
-- require() fix-ups for dropped-in libraries.
--
-- ultimate_ui: its init.lua (and sandbox) ask for "ultimate_ui.ui_state", "ultimate_ui.audio", ...
-- but those files now live in ultimate_ui/src/. This adds a fallback searcher: when
-- "<lib>.<name>" is not found as a file but "<lib>/src/<name>.lua" exists, load that instead.
-- Real files always win (the searcher is installed AFTER Lua's own). Harmless if the template
-- is later fixed. (The proper fix is the MODULES table in ultimate_ui/init.lua.)

local M = {}
local installed = false

function M.install()
  if installed then return end
  installed = true
  local loaders = package.loaders or package.searchers
  table.insert(loaders, 3, function(name)
    local lib, sub = name:match("^(.-)%.([%w_]+)$")
    if not lib or lib:find("%.src$") or not love or not love.filesystem then return nil end
    local dir = lib:gsub("%.", "/")
    if love.filesystem.getInfo(dir .. "/src/" .. sub .. ".lua") then
      return function() return require(lib .. ".src." .. sub) end
    end
    return nil
  end)
end

return M

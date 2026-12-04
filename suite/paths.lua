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

local watcher = {}

local snapshot = {}
local ignore = {}
local elapsed = 0
local rootDir = ""          -- folder scanned ("" = the whole project; Monolith's UI tool passes the template's folder)

local function scan(dir, out)
    for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
        local path = (dir == "") and name or (dir .. "/" .. name)
        local info = love.filesystem.getInfo(path)
        if info then
            if info.type == "directory" then
                if not ignore[name] then scan(path, out) end
            elseif info.type == "file" and path:match("%.lua$") then
                out[path] = info.modtime or 0
            end
        end
    end
    return out
end

function watcher.start(ignoreList, root)
    rootDir = root or rootDir
    ignore = {}
    for _, name in ipairs(ignoreList or {}) do ignore[name] = true end
    snapshot = scan(rootDir, {})
    elapsed = 0
    return next(snapshot) ~= nil
end

function watcher.count()
    local n = 0
    for _ in pairs(snapshot) do n = n + 1 end
    return n
end

function watcher.update(dt, interval)
    elapsed = elapsed + dt
    if elapsed < interval then return nil end
    elapsed = 0

    local now = scan(rootDir, {})
    for path, mtime in pairs(now) do
        if snapshot[path] ~= mtime then return path end
    end
    for path in pairs(snapshot) do
        if now[path] == nil then return path end
    end
    return nil
end

return watcher

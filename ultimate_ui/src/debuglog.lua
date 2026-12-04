local debuglog = {}

debuglog.enabled = true
debuglog.warnings = {}

local seen = {}

pcall(function() io.stdout:setvbuf("no") end)

local function format(fmt, ...)
    local ok, msg = pcall(string.format, tostring(fmt), ...)
    return ok and msg or tostring(fmt)
end

function debuglog.log(fmt, ...)
    if not debuglog.enabled then return end
    print("[log] " .. format(fmt, ...))
end

function debuglog.warn(fmt, ...)
    local msg = format(fmt, ...)
    debuglog.warnings[#debuglog.warnings + 1] = msg
    debuglog.log("WARNING: %s", msg)
end

function debuglog.warnOnce(key, fmt, ...)
    if seen[key] then return end
    seen[key] = true
    debuglog.warn(fmt, ...)
end

return debuglog

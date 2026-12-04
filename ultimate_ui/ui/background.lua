local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local debuglog = require(ROOT .. ".src.debuglog")
local background = {}

local MAX_BLUR = 10
background.MAX_BLUR = MAX_BLUR

local images = {}        -- path -> image | false (failed)
local cache = nil        -- { key =, canvas = }
local shader, shaderTried = nil, false
local fileSpec = nil      -- ui/menu_background.lua: table | false (none)

local SHADER = [[
extern vec2 dir;   // one-texel step along the blur axis
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
    vec4 sum = Texel(tex, uv) * 0.2270270270;
    sum += Texel(tex, uv + dir * 1.3846153846) * 0.3162162162;
    sum += Texel(tex, uv - dir * 1.3846153846) * 0.3162162162;
    sum += Texel(tex, uv + dir * 3.2307692308) * 0.0702702703;
    sum += Texel(tex, uv - dir * 3.2307692308) * 0.0702702703;
    return sum * color;
}
]]

local function getShader()
    if not shaderTried then
        shaderTried = true
        local ok, s = pcall(love.graphics.newShader, SHADER)
        shader = ok and s or nil
    end
    return shader
end

local function warn(path, msg)
    debuglog.warnOnce("background:" .. tostring(path), "background \"%s\": %s", tostring(path), tostring(msg))
end

local function getImage(path, sharp)
    local img = images[path]
    if img == nil then
        local ok, result
        local tfm_ok, tfm = pcall(require, ROOT .. ".src.texture_filter_manager")
        if tfm_ok and tfm.newImage then ok, result = pcall(tfm.newImage, path)
        else ok, result = pcall(love.graphics.newImage, path) end
        if ok then img = result else img = false warn(path, result) end
        images[path] = img
    end
    return img or nil
end

local function coverTransform(iw, ih, w, h)
    local s = math.max(w / iw, h / ih)
    return s, (w - iw * s) / 2, (h - ih * s) / 2
end
background._cover = coverTransform

local function buildInner(img, blur, w, h)
    local iw, ih = img:getDimensions()
    local d = 1 + blur * 1.5                          -- shrink factor
    local lw, lh = math.max(2, math.ceil(w / d)), math.max(2, math.ceil(h / d))

    local a = love.graphics.newCanvas(lw, lh)
    local b = love.graphics.newCanvas(lw, lh)
    a:setFilter("linear", "linear")
    b:setFilter("linear", "linear")

    love.graphics.origin()

    local oldMin, oldMag = img:getFilter()
    img:setFilter("linear", "linear")
    love.graphics.setCanvas(a)
    love.graphics.clear(0, 0, 0, 1)
    love.graphics.setColor(1, 1, 1, 1)
    local s, ox, oy = coverTransform(iw, ih, lw, lh)
    love.graphics.draw(img, ox, oy, 0, s, s)
    img:setFilter(oldMin, oldMag)

    local sh = getShader()
    if sh then
        love.graphics.setShader(sh)
        local src, dst = a, b
        for _ = 1, 3 do
            sh:send("dir", { 1 / lw, 0 })
            love.graphics.setCanvas(dst) love.graphics.clear(0, 0, 0, 1)
            love.graphics.draw(src)
            src, dst = dst, src
            sh:send("dir", { 0, 1 / lh })
            love.graphics.setCanvas(dst) love.graphics.clear(0, 0, 0, 1)
            love.graphics.draw(src)
            src, dst = dst, src
        end
        love.graphics.setShader()
        a = src
    end

    return a
end

local function build(img, blur, w, h)
    local prevCanvas = love.graphics.getCanvas()
    local r, g, bl, al = love.graphics.getColor()
    love.graphics.push("all")
    local ok, result = pcall(buildInner, img, blur, w, h)
    love.graphics.pop()
    love.graphics.setShader()
    love.graphics.setCanvas(prevCanvas)
    love.graphics.setColor(r, g, bl, al)
    if not ok then error(result, 0) end
    return result
end

function background.draw(spec, w, h)
    if not spec or not spec.image then return end
    local img = getImage(spec.image)
    if not img then return end
    local blur = math.max(0, math.min(MAX_BLUR, spec.blur or 0))

    love.graphics.push("all")
    love.graphics.setColor(1, 1, 1, 1)
    if blur == 0 then
        local iw, ih = img:getDimensions()
        local s, ox, oy = coverTransform(iw, ih, w, h)
        love.graphics.draw(img, ox, oy, 0, s, s)
    else
        local key = table.concat({ spec.image, blur, w, h }, "|")
        if not cache or cache.key ~= key then
            local ok, canvas = pcall(build, img, blur, w, h)
            if not ok then
                warn(spec.image, canvas)
                cache = { key = key, failed = true }   -- remember the failure: do not rebuild (and fail) every frame
            else
                cache = { key = key, canvas = canvas }
            end
        end
        if cache.failed then love.graphics.pop() return end
        local cw, ch = cache.canvas:getDimensions()
        love.graphics.draw(cache.canvas, 0, 0, 0, w / cw, h / ch)
    end
    love.graphics.pop()
end

function background.shared()
    local ok, config = pcall(require, ROOT .. ".config")
    local spec = ok and config.menuBackground or nil
    if spec and spec.image then return spec end
    if fileSpec == nil then
        fileSpec = false
        local okf, found = pcall(require, ROOT .. ".ui.menu_background")
        if okf and type(found) == "table" and found.image then fileSpec = found end
    end
    return fileSpec or nil
end

function background.setShared(spec)
    local config = require(ROOT .. ".config")
    config.menuBackground = spec and spec.image and
        { image = spec.image, blur = spec.blur, dim = spec.dim } or nil
    if not config.menuBackground then fileSpec = false end   -- "off" in the editor beats the file
end

function background.list(dir)
    dir = dir or ((ROOT:gsub("%.", "/")) .. "/background")
    local out = {}
    if love.filesystem.getInfo(dir) then
        for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
            if name:lower():match("%.png$") or name:lower():match("%.jpe?g$") then
                out[#out + 1] = dir .. "/" .. name
            end
        end
    end
    table.sort(out)
    return out
end

return background

local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local fonts = require(ROOT .. ".src.fonts")
local background = require(ROOT .. ".ui.background")
local config = require(ROOT .. ".config")

local helpers = {}

helpers.getFont = fonts.get
local getFont = helpers.getFont

function helpers.getRainbowColor(time)
    local r = math.abs(math.sin(time * 2)) * 255
    local g = math.abs(math.sin(time * 2 + 2)) * 255
    local b = math.abs(math.sin(time * 2 + 4)) * 255
    return r, g, b
end

function helpers.textColor(time)
    local c = config.textColor
    if type(c) == "table" and #c >= 3 then return c[1] * 255, c[2] * 255, c[3] * 255 end
    if c == "rainbow" then return helpers.getRainbowColor(time or 0) end
    return 245, 237, 209       -- unset / invalid: cream
end

function helpers.popIn(t, delay, duration)
    duration = duration or 0.45
    local elapsed = t - delay
    if elapsed <= 0 then return 0, 0 end
    local p = math.min(elapsed / duration, 1)
    local alpha = math.min(elapsed / (duration * 0.6), 1)
    local c1 = 1.70158
    local c3 = c1 + 1
    local scale = 1 + c3 * (p - 1) ^ 3 + c1 * (p - 1) ^ 2
    return scale, alpha
end

function helpers.withPop(pivotX, pivotY, scale, alpha, drawFn)
    if alpha <= 0.001 then return end
    love.graphics.push()
    love.graphics.translate(pivotX, pivotY)
    love.graphics.scale(scale, scale)
    love.graphics.translate(-pivotX, -pivotY)
    drawFn()
    love.graphics.pop()
end

function helpers.drawMenuBackdrop(screenWidth, screenHeight, fallbackDim)
    local spec = background.shared()
    local dim = fallbackDim
    if spec then
        background.draw(spec, screenWidth, screenHeight)
        dim = spec.dim or fallbackDim
    end
    if dim and dim > 0 then
        love.graphics.setColor(0, 0, 0, dim)
        love.graphics.rectangle("fill", 0, 0, screenWidth, screenHeight)
    end
    love.graphics.setColor(1, 1, 1, 1)
end

helpers.textY = function(boxY, boxH) return fonts.textY(boxY, boxH, love.graphics.getFont()) end

helpers.MAX_RADIUS = 40
function helpers.cornerRadius(radius, uiScale, boxW, boxH)
    radius = radius or config.buttonRadius or 0
    if type(radius) ~= "number" or radius <= 0 then return 0 end
    local r = math.floor(radius * (uiScale or 1) + 0.5)
    return math.max(0, math.min(r, math.floor(math.min(boxW, boxH) / 2)))
end

function helpers.rect(mode, x, y, w, h, radius)
    if radius and radius > 0 then
        love.graphics.rectangle(mode, x, y, w, h, radius, radius, 12)
    else
        love.graphics.rectangle(mode, x, y, w, h)
    end
end

helpers.SHAPES = { "round", "triangle", "none" }

local function lighten(c, k) return c + (255 - c) * k end

function helpers.controllerConnected()
    if not (love.joystick and love.joystick.getJoysticks) then return false end
    for _, joystick in ipairs(love.joystick.getJoysticks()) do
        if joystick.isGamepad == nil or joystick:isGamepad() then return true end
    end
    return false
end

function helpers.selectionVisible()
    return helpers.controllerConnected()
end

function helpers.drawButtonBox(x, y, w, h, highlight, uiScale, alpha, radius, style, capturing)
    style = style or {}
    alpha = alpha or 1
    local shape = style.shape or "round"
    local sa = tonumber(style.shapeAlpha)
    local a = alpha * (sa and math.max(0, math.min(1, sa)) or 1)

    if shape == "none" then
        if highlight then
            local th = math.max(2, math.floor(2 * uiScale + 0.5))
            love.graphics.setColor(1, 1, 1, alpha * 0.8)
            love.graphics.rectangle("fill", x + w * 0.3, y + h - th - math.floor(4 * uiScale), w * 0.4, th)
        end
        return
    end

    local fr, fg, fb, lr, lg, lb
    local fill = style.fill
    if type(fill) == "table" and #fill >= 3 then
        local br, bg, bb = fill[1] * 255, fill[2] * 255, fill[3] * 255
        if highlight then
            fr, fg, fb = lighten(br, 0.2), lighten(bg, 0.2), lighten(bb, 0.2)
            lr, lg, lb = 255, 255, 255
        else
            fr, fg, fb = br, bg, bb
            lr, lg, lb = lighten(br, 0.35), lighten(bg, 0.35), lighten(bb, 0.35)
        end
    elseif highlight then
        fr, fg, fb, lr, lg, lb = 80, 80, 80, 255, 255, 255
    else
        fr, fg, fb, lr, lg, lb = 50, 50, 50, 100, 100, 100
    end

    if capturing then fr, fg, fb = 90, 60, 20 end

    if shape == "triangle" then
        local d = h / 2                                   -- depth of each point
        local pts = { x, y + h / 2,  x + d, y,  x + w - d, y,  x + w, y + h / 2,  x + w - d, y + h,  x + d, y + h }
        love.graphics.setColor(fr / 255, fg / 255, fb / 255, a)
        love.graphics.polygon("fill", pts)
        love.graphics.setColor(lr / 255, lg / 255, lb / 255, a)
        love.graphics.polygon("line", pts)
    else
        local rad = helpers.cornerRadius(radius, uiScale, w, h)
        love.graphics.setColor(fr / 255, fg / 255, fb / 255, a)
        helpers.rect("fill", x, y, w, h, rad)
        love.graphics.setColor(lr / 255, lg / 255, lb / 255, a)
        helpers.rect("line", x, y, w, h, rad)
    end
end

function helpers.drawScaledButton(text, centerX, y, buttonWidth, buttonHeight, isSelected, isHovered, anyHovered, uiScale, r, g, b, alpha, fontName, radius, style)
    alpha = alpha or 1
    local highlight = isHovered or (isSelected and not anyHovered and helpers.selectionVisible())
    helpers.drawButtonBox(centerX - buttonWidth / 2, y, buttonWidth, buttonHeight, highlight, uiScale, alpha, radius, style)
    love.graphics.setColor(r/255, g/255, b/255, alpha)

    love.graphics.setFont(getFont(36 * uiScale, "button", fontName))
    love.graphics.printf(text, centerX - buttonWidth / 2, helpers.textY(y, buttonHeight), buttonWidth, "center")
end

local _popupTimers = {}

function helpers.resetPopupAnimation(name)
    _popupTimers[name] = nil
end

function helpers.getPopupTime(name)
    local now = love.timer.getTime()
    local timer = _popupTimers[name]
    if not timer then
        timer = { lastDraw = now, openedAt = now }
        _popupTimers[name] = timer
    elseif (now - timer.lastDraw) > 0.1 then
        timer.openedAt = now
    end
    timer.lastDraw = now
    return now - timer.openedAt
end

function helpers.drawPoppedButton(text, centerX, y, buttonWidth, buttonHeight, isSelected, isHovered, anyHovered, uiScale, r, g, b, t, delay, fontName, radius, style)
    local scale, alpha = helpers.popIn(t, delay, 0.4)
    helpers.withPop(centerX, y + buttonHeight / 2, scale, alpha, function()
        helpers.drawScaledButton(text, centerX, y, buttonWidth, buttonHeight, isSelected, isHovered, anyHovered, uiScale, r, g, b, alpha, fontName, radius, style)
    end)
end

return helpers

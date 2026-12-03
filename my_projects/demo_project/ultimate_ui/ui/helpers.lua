-- ui/helpers.lua
-- Shared low-level drawing + pop-in animation helpers used across every
-- screen in the ui/ package. Nothing in here knows about game state; it's
-- pure presentation plumbing.
local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local fonts = require(ROOT .. ".src.fonts")
local background = require(ROOT .. ".ui.background")
local config = require(ROOT .. ".config")

local helpers = {}

-- Every ui/ file pulls its font lookup from here (local getFont = helpers.getFont)
-- so the template never relies on a global function. Swap this one line if you
-- want to route text through your own font system.
helpers.getFont = fonts.get
local getFont = helpers.getFont

function helpers.getRainbowColor(time)
    local r = math.abs(math.sin(time * 2)) * 255
    local g = math.abs(math.sin(time * 2 + 2)) * 255
    local b = math.abs(math.sin(time * 2 + 4)) * 255
    return r, g, b
end

-- The DEFAULT text color (config.textColor: a solid { r, g, b } 0..1, or "rainbow"), as 0-255 r, g, b.
-- Every text that has no color of its own uses this, so all pages match; `time` is only read when
-- config.textColor is "rainbow".
function helpers.textColor(time)
    local c = config.textColor
    if type(c) == "table" and #c >= 3 then return c[1] * 255, c[2] * 255, c[3] * 255 end
    if c == "rainbow" then return helpers.getRainbowColor(time or 0) end
    return 245, 237, 209       -- unset / invalid: cream
end

-- Pop-in animation helper: returns (scale, alpha) for an element that should
-- animate in starting at `delay` seconds after the menu opened, over
-- `duration` seconds. Uses an "ease out back" curve so it overshoots
-- slightly past 1.0 before settling -- a little bounce/pop rather than a
-- flat fade. Scale/alpha are both 0 before `delay` has elapsed.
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

-- Wraps a draw callback in a scale+pivot transform driven by popIn()'s
-- scale value, so a title, button, or entire block of content can "pop"
-- in around its own center. Skips the draw entirely once alpha is ~0 so
-- nothing renders before its delay has elapsed.
function helpers.withPop(pivotX, pivotY, scale, alpha, drawFn)
    if alpha <= 0.001 then return end
    love.graphics.push()
    love.graphics.translate(pivotX, pivotY)
    love.graphics.scale(scale, scale)
    love.graphics.translate(-pivotX, -pivotY)
    drawFn()
    love.graphics.pop()
end

-- Backdrop for a full-screen menu page: the shared menu background (see
-- ui/background.lua, config.menuBackground) if there is one, then the black dim.
-- With a shared background the dim is its `dim` (or `fallbackDim`), so every page
-- looks the same; without one it is just the page's own `fallbackDim` overlay.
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

-- y for love.graphics.print / printf that centers CAPITALS (in the current font) in a box.
-- Fonts place their letters differently inside the line box, so this measures instead of guessing.
helpers.textY = function(boxY, boxH) return fonts.textY(boxY, boxH, love.graphics.getFont()) end

-- Corner radius of a button / row box, in screen pixels. `radius` is in 1080p reference pixels (the
-- unit every other size in the template uses) and is scaled by uiScale. nil = the project default,
-- config.buttonRadius, else 0 if that is unset (square corners). Never more than half the shorter side, so a big
-- number simply gives a pill shape instead of breaking the corners.
helpers.MAX_RADIUS = 40
function helpers.cornerRadius(radius, uiScale, boxW, boxH)
    radius = radius or config.buttonRadius or 0
    if type(radius) ~= "number" or radius <= 0 then return 0 end
    local r = math.floor(radius * (uiScale or 1) + 0.5)
    return math.max(0, math.min(r, math.floor(math.min(boxW, boxH) / 2)))
end

-- love.graphics.rectangle with optional rounded corners (radius in screen pixels, 0 = square).
function helpers.rect(mode, x, y, w, h, radius)
    if radius and radius > 0 then
        love.graphics.rectangle(mode, x, y, w, h, radius, radius, 12)
    else
        love.graphics.rectangle(mode, x, y, w, h)
    end
end

-- BUTTON SHAPES. Every button / row box in the menus is drawn by helpers.drawButtonBox, so a per-button
-- style works the same on every page. A style is any table with these optional fields (a stack item, a
-- page row entry ...; the F11 editor's SHAPE / FILL / ALPHA fields write them):
--   shape       "round" (default: a rectangle with rounded corners -- `radius` / the ROUND slider sets the
--               corners, 0 = square) | "triangle" (pointed ends, like an arrow tag) | "none" (no box at all,
--               just the text; a thin underline shows which one is selected / hovered)
--   fill        { r, g, b } 0..1: the box color. nil = the template grey. Hover / outline are derived from it.
--   shapeAlpha  0..1: how see-through the box (fill + outline) is. nil = 1 (solid). The text is not affected.
helpers.SHAPES = { "round", "triangle", "none" }

local function lighten(c, k) return c + (255 - c) * k end

-- ==========================================
-- Is the controller selection highlight visible?
-- The "selected" row (the cursor menu_input.lua moves with the D-pad) must NOT show just because
-- the mouse is sitting between buttons or off to the side. It is shown ONLY while a gamepad is
-- connected. Mouse + keyboard menus are click-only. Every menu's draw code asks this one function.
-- ==========================================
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

-- Draws just the box (no text) at x, y, w, h. `highlight` = hovered / selected. `alpha` is the pop-in alpha.
-- `capturing` (the key / button rebind rows waiting for input) tints the box amber whatever its fill.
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

    -- colors (0-255)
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

-- Helper for drawing scaled buttons
-- `fontName` (optional) picks this one button's font; otherwise the "button" role / project font is used.
-- `radius` (optional, 1080p reference pixels) rounds this one button's corners; otherwise
-- config.buttonRadius (ships at 12; 0 = square).
-- `style` (optional) is the button's shape / fill / shapeAlpha (see helpers.drawButtonBox).
function helpers.drawScaledButton(text, centerX, y, buttonWidth, buttonHeight, isSelected, isHovered, anyHovered, uiScale, r, g, b, alpha, fontName, radius, style)
    alpha = alpha or 1
    local highlight = isHovered or (isSelected and not anyHovered and helpers.selectionVisible())
    helpers.drawButtonBox(centerX - buttonWidth / 2, y, buttonWidth, buttonHeight, highlight, uiScale, alpha, radius, style)
    love.graphics.setColor(r/255, g/255, b/255, alpha)

    love.graphics.setFont(getFont(36 * uiScale, "button", fontName))
    love.graphics.printf(text, centerX - buttonWidth / 2, helpers.textY(y, buttonHeight), buttonWidth, "center")
end

-- Tracks pop-in animation timers for each named popup/menu, keyed by a
-- unique string per screen (e.g. "mainMenu", "settingsMenu", "pauseMenu").
-- We don't get explicit open/close events from main.lua, so we infer them:
-- each draw function is called every frame while its screen is visible
-- (~every 0.016s at 60fps). If there's a bigger gap than that since the
-- last call for that name, the screen must have just (re)opened, so the
-- animation restarts from 0.
local _popupTimers = {}

-- Explicitly restarts a named popup's pop-in animation. Called by main.lua
-- at the exact moment a menu/popup is opened (button click, key press,
-- gamepad press), rather than relying purely on inferring it from draw-call
-- gaps -- this is more robust since it can't be thrown off by frame timing.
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

-- Draws a button scaled+faded in around its own center using popIn(), rather
-- than the whole screen's origin, so it pops in place instead of sliding.
function helpers.drawPoppedButton(text, centerX, y, buttonWidth, buttonHeight, isSelected, isHovered, anyHovered, uiScale, r, g, b, t, delay, fontName, radius, style)
    local scale, alpha = helpers.popIn(t, delay, 0.4)
    helpers.withPop(centerX, y + buttonHeight / 2, scale, alpha, function()
        helpers.drawScaledButton(text, centerX, y, buttonWidth, buttonHeight, isSelected, isHovered, anyHovered, uiScale, r, g, b, alpha, fontName, radius, style)
    end)
end

return helpers

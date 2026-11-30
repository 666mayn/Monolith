-- sandbox/tutorial.lua
-- The 3-page "first steps" pop-up that sits on top of the Ultimate_UI editor (top-left, over every screen).
-- Pure presentation + a tiny state machine; init.lua wires it in with tutorial.configure{...}.
--
--   * It only plays while the defaults are UNEDITED: if the F11 editor already has saved edits when the
--     preview starts, it never shows (decided once per start, so it cannot vanish under your hands).
--   * Page 1/2/3 with BACK / NEXT; GOT IT is on every page and puts the whole tutorial away for the SESSION.
--   * Monolith's Options > Hints (On / Off) is the master switch. Off = never shown.
--   * It only swallows MOUSE clicks that land on the card. Every key still reaches the editor, so you can
--     press F1 / F11 / F5 / Ctrl+E while it is open, which is the whole point of the tutorial.
--
-- Change the wording right here (PAGES). Keep each page to a few short sentences.

local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local theme = require(ROOT .. ".sandbox.theme")
local overlay = require(ROOT .. ".sandbox.overlay")

local tutorial = {}

tutorial.TITLE = "UI EDITOR TIPS"

tutorial.PAGES = {
    "Open the widget menu with F1. Press F11 to edit any text on screen. Press F5 to hot reload!",
    "Once you are done, press CTRL-E to export your current page and its support files separately, "
        .. "or press CTRL-SHIFT-E to export every page in the UI Editor with all of the support files separately.",
    "Support files include a replaceable background, sounds, and more, PRE-WIRED for you to use your own assets! "
        .. "Check README.md for more information, and Happy Editing!",
}

local COLORS = {
    accent = { 1.00, 0.76, 0.12 },
    text   = { 0.92, 0.92, 0.92 },
    muted  = { 0.62, 0.64, 0.70 },
    button = { 0.16, 0.17, 0.21 },
    hover  = { 0.26, 0.28, 0.34 },
    gotit  = { 0.30, 0.90, 0.45 },
}

-- state: { dismissed = bool, page = n }. Standalone (no host) it lives here; Monolith hands in its own
-- (suite/glue.lua hintState("ui")) so GOT IT survives a preview restart and Options > Hints can reset it.
local state = { dismissed = false, page = 1 }
local enabled = function() return true end
local hasEdits = function() return false end
local onDismiss = nil
local editedAtStart = false
local rects = nil            -- { card = {x,y,w,h}, back = {...}|nil, next = {...}|nil, gotit = {...} } from the last draw

function tutorial.configure(opts)
    opts = opts or {}
    state = opts.state or state
    enabled = opts.enabled or function() return true end
    hasEdits = opts.hasEdits or function() return false end
    onDismiss = opts.onDismiss
end

-- once per preview start: were the defaults already edited?
function tutorial.start()
    local ok, edited = pcall(hasEdits)
    editedAtStart = ok and edited and true or false
    rects = nil
end

function tutorial.visible()
    if state.dismissed or editedAtStart then return false end
    local ok, on = pcall(enabled)
    return ok and on and true or false
end

function tutorial.page() return state.page end
function tutorial._rects() return rects end     -- for tests

local function clampPage()
    state.page = math.max(1, math.min(#tutorial.PAGES, state.page or 1))
end

function tutorial.next() state.page = (state.page or 1) + 1; clampPage() end
function tutorial.back() state.page = (state.page or 1) - 1; clampPage() end

function tutorial.dismiss()
    state.dismissed = true
    rects = nil
    if onDismiss then pcall(onDismiss) end
end

local function inRect(x, y, r) return r and x >= r[1] and x < r[1] + r[3] and y >= r[2] and y < r[2] + r[4] end

-- Returns true when the click was on the card (so nothing underneath, including the editor, sees it).
function tutorial.mousepressed(x, y, button)
    if not tutorial.visible() or not rects then return false end
    if not inRect(x, y, rects.card) then return false end
    if button == 1 then
        if inRect(x, y, rects.gotit) then tutorial.dismiss()
        elseif inRect(x, y, rects.back) then tutorial.back()
        elseif inRect(x, y, rects.next) then tutorial.next() end
    end
    return true
end

local function wrapCount(font, str, width)
    if font.getWrap then
        local ok, _, lines = pcall(font.getWrap, font, str, width)
        if ok and type(lines) == "table" then return math.max(1, #lines) end
    end
    return math.max(1, math.ceil(font:getWidth(str) / width))
end

local function button(font, label, x, y, w, h, fill, labelColor)
    local mx, my = love.mouse.getPosition()
    local hot = mx >= x and mx < x + w and my >= y and my < y + h
    local f = hot and COLORS.hover or fill
    love.graphics.setColor(f[1], f[2], f[3], 1)
    love.graphics.rectangle("fill", x, y, w, h)
    love.graphics.setColor(labelColor[1], labelColor[2], labelColor[3], 1)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1)
    love.graphics.print(label, math.floor(x + (w - font:getWidth(label)) / 2), math.floor(y + (h - font:getHeight()) / 2))
    return { x, y, w, h }
end

function tutorial.draw()
    if not tutorial.visible() then rects = nil; return end
    clampPage()
    local pages = #tutorial.PAGES

    love.graphics.push("all")
    overlay.cleanState()
    local font = theme.font()
    love.graphics.setFont(font)

    local sw = love.graphics.getDimensions()
    local pad = math.max(8, math.floor(font:getHeight() / 2))
    local fh = font:getHeight()
    local lh = fh + 4
    local cardW = math.max(280, math.min(560, math.floor(sw * 0.40)))
    cardW = math.min(cardW, sw - pad * 2)
    local textW = cardW - pad * 4
    local body = tutorial.PAGES[state.page]
    local lines = wrapCount(font, body, textW)

    local btnH = lh + pad
    local cardH = pad * 2 + lh + pad + (lines * fh) + pad * 2 + btnH + pad
    local x, y = pad, pad * 3

    love.graphics.setColor(0, 0, 0, 0.90)
    love.graphics.rectangle("fill", x, y, cardW, cardH)
    love.graphics.setColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
    love.graphics.rectangle("fill", x, y, 5, cardH)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", x + 0.5, y + 0.5, cardW - 1, cardH - 1)

    local tx, ty = x + pad * 2, y + pad
    love.graphics.setColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
    love.graphics.print(tutorial.TITLE, tx, ty)
    local count = state.page .. " / " .. pages
    love.graphics.setColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3], 1)
    love.graphics.print(count, x + cardW - pad - font:getWidth(count), ty)

    ty = ty + lh + pad
    love.graphics.setColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], 1)
    love.graphics.printf(body, tx, ty, textW, "left")

    -- buttons, right-aligned: BACK  NEXT  GOT IT
    local by = y + cardH - btnH - pad
    local bx = x + cardW - pad
    local r = { card = { x, y, cardW, cardH } }
    local function place(label, fill, color)
        local w = font:getWidth(label) + pad * 2
        bx = bx - w
        local rect = button(font, label, bx, by, w, btnH, fill, color)
        bx = bx - pad
        return rect
    end
    r.gotit = place("GOT IT", COLORS.button, COLORS.gotit)
    if state.page < pages then r.next = place("NEXT", COLORS.button, COLORS.text) end
    if state.page > 1 then r.back = place("BACK", COLORS.button, COLORS.text) end
    rects = r

    love.graphics.pop()
end

return tutorial

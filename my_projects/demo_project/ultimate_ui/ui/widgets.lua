local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local helpers = require(ROOT .. ".ui.helpers")
local background = require(ROOT .. ".ui.background")
local ui_state = require(ROOT .. ".src.ui_state")
local getFont = helpers.getFont

local widgets = {}

local function floor(n) return math.floor(n) end

local function resolveColor(spec)
    local time = ui_state.getState().pulseTime
    if spec == "rainbow" then return helpers.getRainbowColor(time) end
    if type(spec) ~= "table" then return helpers.textColor(time) end
    return spec[1] * 255, spec[2] * 255, spec[3] * 255
end

local modCache = {}
local function lookup(mod, field)
    local m = modCache[mod]
    if m == nil then
        local ok, found = pcall(require, ROOT .. "." .. mod)
        if not ok then ok, found = pcall(require, mod) end
        m = (ok and type(found) == "table") and found or false
        modCache[mod] = m
    end
    if m then return m[field] end
    return nil
end

local function resolveText(t)
    if type(t) == "function" then return t() end
    if type(t) == "string" and t:find("{", 1, true) then
        return (t:gsub("{([%w_%.]+)%.([%w_]+)}", function(mod, field)
            local v = lookup(mod, field)
            if v ~= nil then return tostring(v) end
        end))
    end
    return t
end

widgets.resolveText = resolveText

local function shown(w)
    if w.visible and not w.visible() then return false end
    if w.showIf then
        local mod, field = w.showIf:match("^([%w_%.]+)%.([%w_]+)$")
        local v = mod and lookup(mod, field)
        if v == nil or v == false or v == "" then return false end
    end
    return true
end

widgets.data = {}
function widgets.setData(screenId, widgetId, list)
    widgets.data[screenId .. "." .. widgetId] = list
end

function widgets.layout(def, screenWidth, screenHeight, uiScale)
    local items, rows, byId = {}, {}, {}
    local centerX = floor(screenWidth / 2)

    for _, w in ipairs(def.widgets) do
        if shown(w) then
            if w.type == "stack" then
                local bw = floor(w.size[1] * uiScale)
                local bh = floor(w.size[2] * uiScale)
                local spacing = floor((w.spacing or 0) * uiScale)
                local pop = w.pop or {}

                local n = #w.items
                local gaps = {}
                local totalGap = 0
                for i, it in ipairs(w.items) do
                    gaps[i] = it.gapBefore and floor(it.gapBefore * uiScale) or 0
                    totalGap = totalGap + gaps[i]
                end
                local totalHeight = n * bh + (n - 1) * spacing + totalGap
                local startY = floor(screenHeight / 2 - totalHeight / 2)

                local y = startY
                for i, it in ipairs(w.items) do
                    y = y + gaps[i]
                    local item = {
                        kind = "button", widget = w, id = w.id,
                        text = resolveText(it.text), action = it.action,
                        x = centerX - bw / 2, y = y + floor((it.dy or 0) * uiScale), w = bw, h = bh, cx = centerX,
                        color = it.color or w.color, index = i,
                        font = it.font or w.font,
                        radius = it.radius or w.radius,
                        shape = it.shape or w.shape, fill = it.fill or w.fill,
                        shapeAlpha = it.shapeAlpha or w.shapeAlpha,
                        popDelay = (pop.delay or 0) + (i - 1) * (pop.stagger or 0),
                        popDuration = pop.duration or 0.4,
                    }
                    items[#items + 1] = item
                    rows[#rows + 1] = item
                    y = y + bh + spacing
                end
                byId[w.id] = { x = centerX - bw / 2, y = startY, w = bw, h = totalHeight }

            elseif w.type == "label" then
                local ref = w.relativeTo and byId[w.relativeTo]
                local off = w.offset or { 0, 0 }
                local baseY = (ref and ref.y or 0) + off[2] * uiScale
                local y = baseY + floor((w.dy or 0) * uiScale)      -- dy: slide this title up (-) / down (+)
                local h = w.fontSize * uiScale
                local pop = w.pop or {}
                local item = {
                    kind = "label", widget = w, id = w.id,
                    text = resolveText(w.text), fontSize = w.fontSize,
                    font = w.font, role = w.role or ((w.id == "subtitle" or w.id == "hint") and w.id or "title"),
                    x = 0, y = y, w = screenWidth, h = h,
                    color = w.color,
                    popDelay = pop.delay or 0, popDuration = pop.duration or 0.5,
                }
                items[#items + 1] = item
                byId[w.id] = { x = item.x, y = baseY, w = item.w, h = item.h }

            elseif w.type == "stats" then
                local list = widgets.data[def.id .. "." .. w.id] or {}
                local fs = w.fontSize or 30
                local lh = (w.lineHeight or 40) * uiScale
                local role = w.role or (def.static and "hud" or "stat")
                for i, stat in ipairs(list) do
                    local ov = w.items and w.items[i] or nil
                    local fontName = (ov and ov.font) or w.font
                    local font = getFont(fs * uiScale, role, fontName)
                    local label = (ov and ov.text ~= nil) and resolveText(ov.text) or tostring(stat[1])
                    local shownText = label .. ":  " .. tostring(stat[2])
                    items[#items + 1] = {
                        kind = "stat", widget = w, id = w.id, index = i,
                        text = label, shownText = shownText, fontSize = fs,
                        font = fontName, role = role,
                        x = (w.x or 0) * uiScale, y = (w.y or 0) * uiScale + (i - 1) * lh,
                        w = font:getWidth(shownText), h = fs * uiScale,
                        color = (ov and ov.color) or w.color,
                    }
                end
            end
        end
    end
    return items, rows
end

local function hit(item, mx, my)
    return mx >= item.x and mx <= item.x + item.w and my >= item.y and my <= item.y + item.h
end

function widgets.draw(def, screenWidth, screenHeight, selection, mouseX, mouseY, uiScale)
    local static = def.static               -- overlay on the game (HUD): no backdrop, no pop-in
    local t = static and 0 or helpers.getPopupTime(def.id)

    if not static then
        local dim = def.dim
        if def.background then
            background.draw(def.background, screenWidth, screenHeight)
        else
            local shared = background.shared()
            if shared then
                background.draw(shared, screenWidth, screenHeight)
                dim = shared.dim or dim
            end
        end

        if dim then
            love.graphics.setColor(0, 0, 0, dim)
            love.graphics.rectangle("fill", 0, 0, screenWidth, screenHeight)
        end
    end

    local items, rows = widgets.layout(def, screenWidth, screenHeight, uiScale)

    local anyHovered = false
    for _, row in ipairs(rows) do
        row.hovered = (mouseX and mouseY and hit(row, mouseX, mouseY)) and true or false
        if row.hovered then anyHovered = true end
    end

    for _, item in ipairs(items) do
        local r, g, b = resolveColor(item.color)
        local scale, alpha = 1, 1
        if not static then scale, alpha = helpers.popIn(t, item.popDelay, item.popDuration) end
        if item.kind == "stat" then
            love.graphics.setColor(r / 255, g / 255, b / 255, alpha)
            love.graphics.setFont(getFont(item.fontSize * uiScale, item.role, item.font))
            love.graphics.print(item.shownText, item.x, item.y)
        elseif item.kind == "label" then
            helpers.withPop(screenWidth / 2, item.y + item.h / 2, scale, alpha, function()
                love.graphics.setColor(r / 255, g / 255, b / 255, alpha)
                love.graphics.setFont(getFont(item.fontSize * uiScale, item.role, item.font))
                love.graphics.printf(item.text, 0, item.y, screenWidth, "center")
            end)
        else
            helpers.withPop(item.cx, item.y + item.h / 2, scale, alpha, function()
                helpers.drawScaledButton(item.text, item.cx, item.y, item.w, item.h,
                    selection == item.index, item.hovered, anyHovered, uiScale, r, g, b, alpha, item.font, item.radius, item)
            end)
        end
    end
    love.graphics.setColor(1, 1, 1, 1)

    widgets.last = { def = def, items = items, uiScale = uiScale,
                     width = screenWidth, height = screenHeight, time = love.timer.getTime() }
end

function widgets.click(def, x, y, screenWidth, screenHeight, uiScale)
    local _, rows = widgets.layout(def, screenWidth, screenHeight, uiScale)
    for _, row in ipairs(rows) do
        if hit(row, x, y) then return row.action end
    end
    return nil
end

function widgets.getRowCount(def)
    local n = 0
    for _, w in ipairs(def.widgets) do
        if w.type == "stack" then n = n + #w.items end
    end
    return n
end

function widgets.getActionAt(def, index)
    if not index or index < 1 then return nil end
    local n = 0
    for _, w in ipairs(def.widgets) do
        if w.type == "stack" then
            if index <= n + #w.items then return w.items[index - n].action end
            n = n + #w.items
        end
    end
    return nil
end

widgets.screens = {}

function widgets.screenModule(screen)
    local api = screen.api or (screen.id:sub(1, 1):upper() .. screen.id:sub(2))
    local replaced = false
    for i, s in ipairs(widgets.screens) do
        if s.id == screen.id then widgets.screens[i] = screen replaced = true end
    end
    if not replaced then widgets.screens[#widgets.screens + 1] = screen end

    local m = { screen = screen }
    m["draw" .. api] = function(w, h, selection, mx, my, uiScale)
        widgets.draw(screen, w, h, selection, mx, my, uiScale)
    end
    m["handle" .. api .. "Click"] = function(x, y, w, h, uiScale)
        return widgets.click(screen, x, y, w, h, uiScale)
    end
    m.getRowCount = function() return widgets.getRowCount(screen) end
    m.getActionAt = function(index) return widgets.getActionAt(screen, index) end
    return m
end

local pageTexts
local function loadPageTexts()
    if pageTexts == nil then
        pageTexts = {}
        local ok, found = pcall(require, ROOT .. ".ui.page_texts")
        if ok and type(found) == "table" then
            pageTexts = found
        elseif not ok and not tostring(found):find("not found", 1, true) then
            print("[ultimate_ui] ui/page_texts.lua could not be loaded: " .. tostring(found))
        end
    end
    return pageTexts
end

function widgets.pageTexts() return loadPageTexts() end

widgets.defaults = setmetatable({}, { __mode = "k" })

local function giveOverrides(def, key, target)
    widgets.defaults[target] = { text = target.text, color = target.color, font = target.font, radius = target.radius, dy = target.dy,
                                 shape = target.shape, fill = target.fill, shapeAlpha = target.shapeAlpha }
    local mine = loadPageTexts()[def.id]
    local o = mine and mine[key]
    if type(o) == "table" then
        if type(o.text) == "string" then target.text = o.text end
        if o.color ~= nil then target.color = o.color end
        if type(o.font) == "string" then target.font = o.font end
        if type(o.radius) == "number" then target.radius = o.radius end
        if type(o.dy) == "number" then target.dy = o.dy end
        if type(o.shape) == "string" then target.shape = o.shape end
        if type(o.fill) == "table" then target.fill = o.fill end
        if type(o.shapeAlpha) == "number" then target.shapeAlpha = o.shapeAlpha end
    end
end

function widgets.textPage(spec)
    local def = { id = spec.id, file = spec.file, api = spec.api, textOnly = true, widgets = {} }
    local page = { def = def }
    local byId = {}

    for _, l in ipairs(spec.labels or {}) do
        local w = { id = l.id, type = "label", text = l.text, fontSize = l.fontSize or 30,
                    color = l.color, font = l.font, role = l.role }
        giveOverrides(def, w.id, w)
        def.widgets[#def.widgets + 1] = w
        byId[w.id] = w
    end

    local stack = { id = "rows", type = "stack", size = { 0, 0 }, items = {} }
    def.widgets[#def.widgets + 1] = stack
    local byKey = {}

    function page.label(id) return byId[id] end

    function page.dy(entry, uiScale)
        return math.floor(((entry and entry.dy) or 0) * (uiScale or 1))
    end
    function page.rowDy(key, uiScale)
        local it = byKey[key]
        local d
        if it then d = it.dy
        else
            local o = (loadPageTexts()[def.id] or {})["rows#" .. tostring(key)]   -- not created yet: what the file says
            d = type(o) == "table" and o.dy or nil
        end
        return math.floor((d or 0) * (uiScale or 1))
    end

    function page.item(key, default)
        local it = byKey[key]
        if not it then
            it = { text = default, key = key }
            giveOverrides(def, "rows#" .. key, it)
            byKey[key] = it
            stack.items[#stack.items + 1] = it
            def.pending = true        -- the editor applies its saved edits to the new item
        end
        return it
    end

    function page.rgb(entry, r, g, b)
        local c = entry and entry.color
        if type(c) == "table" then return c[1] * 255, c[2] * 255, c[3] * 255 end
        if c == "rainbow" then return helpers.getRainbowColor(ui_state.getState().pulseTime) end
        return r, g, b
    end

    function page.report(items, screenWidth, screenHeight, uiScale)
        widgets.last = { def = def, items = items, uiScale = uiScale,
                         width = screenWidth, height = screenHeight, time = love.timer.getTime() }
    end

    local replaced = false
    for i, s in ipairs(widgets.screens) do
        if s.id == def.id then widgets.screens[i] = def replaced = true end
    end
    if not replaced then widgets.screens[#widgets.screens + 1] = def end
    return page
end

return widgets

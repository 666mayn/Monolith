-- sandbox/editor.lua
-- Widget editor: click any title / button / label drawn by ui/widgets.lua,
-- change what it says and what color it is, then export the page as a
-- DROP-IN REPLACEMENT for its template file.
--
--   F11            edit mode on/off
--   click          select a widget            Esc   deselect (nothing selected: Esc/arrows/Enter go to the game)
--   Ctrl+click     press the button (uses the game, no editing)
--   type           change the text            Tab   switch TEXT -> COLOR -> FONT -> ROUND -> MOVE
--   COLOR field    #RRGGBB, or "rainbow"      Del   reset widget to original
--   FONT field     < > (click, or Left/Right when FONT is focused) steps through every font in
--                  fonts/; "default" = the element's role font / the project font
--   MOVE field     (every button, row, title and hint) a slider that slides it up / down along its center axis (its text moves with it)
--   SHAPE field    (buttons only) < > = round / triangle / none (default round); Backspace = default
--   FILL field     (buttons only) #RRGGBB = the button's own color, empty / "default" = the template grey
--   ALPHA field    (buttons only) slider: how see-through the button shape is (text stays solid)
--   ROUND field    (buttons only) a slider for the corner radius, under FONT. Drag it, click the bar, or press
--                  Left/Right (Shift = 5 at a time) while ROUND is focused; Backspace = back to the project default
--   Ctrl+V         paste (text field)
--   Shift+F        (nothing selected) change EVERY font in the project at once: steps through off -> each font
--                  in fonts/ -> off. Ctrl+Shift+F steps back. It overrides per-element and role fonts without
--                  deleting them (off = they all come back) and Ctrl+E exports it as ui/all_fonts.lua
--   Ctrl+E         export this page -> exports/<its file>      (e.g. exports/ui/main_menu.lua)
--   Ctrl+Shift+E   export ALL pages -> exports/ (a complete set, edits included)
--   B (nothing selected)  cycle the test background (images in background/)   [ ]  blur less / more
--   - =  (nothing selected)  less / more dark dim over the background (the menu's own black overlay)
--
-- An export is the whole screen file, not a fragment: copy it over the file it
-- names (ui/main_menu.lua ...) and the template keeps working. It is written to
-- exports/ in the same folder layout as the project, so "drag exports/ui onto
-- the project root" installs every exported page at once.
--
-- EMBEDDED in an editor host (Monolith): editor.setExportTarget{ dir, mirror } makes every export a DUAL WRITE:
-- mirror(relFile, src) puts the file straight into the open project (zero copy, the drop-in is already done), and
-- the copy in `dir` (Monolith: ultimate_ui/exports/) stays as a backup. Standalone, only exports/ is written.
--
-- The sandbox's own test background / dim are NOT written into an export unless you
-- picked them yourself (B, [ ], - =); otherwise the page keeps what its file says.
--
-- Edits are remembered in the save folder (ultimate_ui_sandbox_edits.txt), so they survive
-- the sandbox's auto-reload and restarts. Each saved edit also remembers what the
-- file said when you made it; if the file changes underneath (you dropped an
-- export in, or edited it by hand), that edit is dropped and the file wins.
-- Only screens built from ui/widgets.lua are editable (see widgets.screens): the widget
-- screens (main menu, pause menu, HUD) AND the hand-coded "text pages" (Settings, Keyboard,
-- Controller, Other, Textures, Loading), whose titles / buttons / rows / hints are data via
-- widgets.textPage. A text page cannot be replaced by a generated file (its layout is code),
-- so Ctrl+E on one writes exports/<lib>/ui/page_texts.lua instead: ONE file holding every text
-- page's edited texts and colors, which the pages read at startup.

local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local serialize = require(ROOT .. ".sandbox.serialize")
local widgets = require(ROOT .. ".ui.widgets")
local menu_input = require(ROOT .. ".src.menu_input")
local fonts = require(ROOT .. ".src.fonts")
local helpers = require(ROOT .. ".ui.helpers")
local bgui = require(ROOT .. ".ui.background")
local config = require(ROOT .. ".sandbox.config")
local uiConfig = require(ROOT .. ".config")        -- the project's config.lua (textColor = the default text color)
local theme = require(ROOT .. ".sandbox.theme")

local editor = {}

local EDITS_FILE = "ultimate_ui_sandbox_edits.txt"
local EXPORT_DIR = "exports"      -- the backup / standalone export folder (editor.setExportTarget can move it)
local exportMirror = nil         -- fn(relFile, src) -> project path written | nil, err   (nil = no project mirror)
local mirroredCount = 0          -- files the mirror wrote during the export in progress
local mirroredTo = nil           -- label of where the last mirrored file went (for the save toast)

-- Where this library lives in the project ("ultimate_ui", "libs/ultimate_ui", ...).
-- A screen's `file` is relative to it; exports mirror the PROJECT layout, so the
-- exports/ folder can be dragged straight onto the project root.
local LIB_DIR = (ROOT:gsub("%.", "/"))
local STALE_AFTER = 0.3          -- seconds without a widgets.draw => screen isn't data-driven

local SWATCHES = {
    "rainbow", "#F5EDD1", "#FFFFFF", "#B0B0B0", "#FF4D4D", "#FF9F1C", "#FFC21F",
    "#6BFF7B", "#2EC4FF", "#4D6BFF", "#B04DFF", "#FF5FB4",
}

local active = false
local logger = function() end
local sel = nil                  -- { def, key, target, label, item }
local field = "text"             -- "text" | "color" | "font" | "radius" | "shape" | "fill" | "alpha" | "move"
local dragRadius = false         -- the ROUND slider is being dragged with the mouse
local dragMove = false           -- the MOVE slider is being dragged with the mouse
local dragAlpha = false          -- the ALPHA slider is being dragged with the mouse
local radiusFromMouse, moveFromMouse, alphaFromMouse   -- set below (need the panel geometry)
local buf = { text = "", color = "", fill = "" }   -- (the FONT and ROUND fields have no buffer: they are picked, not typed)
local edits = nil                -- edits[screenId][key] = { text =, color =, from = {...} }
local originals = setmetatable({}, { __mode = "k" })   -- target -> { text =, color =, font =, radius = } as the FILE has them
local pristine = setmetatable({}, { __mode = "k" })    -- def -> { dim =, bg =, bgSpec = } as the FILE has them
local applied = setmetatable({}, { __mode = "k" })     -- defs already given their saved edits
local bgBlur = 8                 -- blur level used when a background is switched on

function editor.setLogger(fn) logger = fn or function() end end
local notifier = function() end
-- fn(text, kind)  kind = "ok" | "warn" | "error": the big save toast (see sandbox/overlay.lua)
function editor.setNotifier(fn) notifier = fn or function() end end
function editor.active() return active end

-- Where exports go. opts.dir = backup / standalone folder (default "exports", relative to the game root);
-- opts.mirror = fn(relFile, src) that also writes the export into the open project (see the header).
function editor.setExportTarget(opts)
    opts = opts or {}
    EXPORT_DIR = (type(opts.dir) == "string" and opts.dir ~= "") and opts.dir:gsub("[/\\]+$", "") or "exports"
    exportMirror = type(opts.mirror) == "function" and opts.mirror or nil
end
function editor.exportDir() return EXPORT_DIR end

-- ---------------------------------------------------------------------------
-- Colors
-- ---------------------------------------------------------------------------
local function toHex(c)
    if c == nil then c = uiConfig.textColor end      -- no color of its own = the project's default text color
    if type(c) ~= "table" then return "rainbow" end
    local function b(v) return math.max(0, math.min(255, math.floor(v * 255 + 0.5))) end
    return string.format("#%02X%02X%02X", b(c[1]), b(c[2]), b(c[3]))
end

-- "rainbow" | "#RRGGBB" | "RRGGBB"  ->  "rainbow" | { r, g, b } (0..1) | nil
local function parseColor(str)
    str = (str or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if str:lower() == "rainbow" then return "rainbow" end
    local hex = str:match("^#?(%x%x%x%x%x%x)$")
    if not hex then return nil end
    return { tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255,
             tonumber(hex:sub(5, 6), 16) / 255 }
end

-- ---------------------------------------------------------------------------
-- Targets: every editable thing on a screen, by a stable key
--   label  -> "<widget id>"        stack item -> "<stack id>#<index>"
-- ---------------------------------------------------------------------------
local function targetsOf(def)
    local map = {}
    for _, w in ipairs(def.widgets) do
        if w.type == "label" then
            map[w.id] = w
        elseif w.type == "stack" or w.type == "stats" then
            -- a text page's row has a stable `key` (an action name); widget stacks use the position
            for i, it in ipairs(w.items) do map[w.id .. "#" .. (it.key or i)] = it end
        end
    end
    return map
end

-- Remember what the FILE says for a target, before any edit touches it.
local function remember(target)
    if not originals[target] then
        originals[target] = { text = target.text, color = target.color, font = target.font, radius = target.radius, dy = target.dy,
                              shape = target.shape, fill = target.fill, shapeAlpha = target.shapeAlpha }
    end
end

local function colorKey(c) return c ~= nil and toHex(c) or "none" end
-- A button's FILL is always a { r, g, b } or nothing (no "rainbow", no default-text-color fallback).
local function fillKey(c) return type(c) == "table" and toHex(c) or "none" end

-- ---------------------------------------------------------------------------
-- Persistence of edits (save folder)
-- ---------------------------------------------------------------------------
local function loadEdits()
    if edits then return end
    edits = {}
    if love.filesystem.getInfo(EDITS_FILE) then
        local chunk = love.filesystem.load(EDITS_FILE)
        if chunk then
            local ok, data = pcall(chunk)
            if ok and type(data) == "table" then edits = data end
        end
    end
    -- The saved "every font" choice (Shift+F). false = explicitly off.
    local f = edits.__fonts
    if type(f) == "table" then
        if type(f.all) == "string" then fonts.setUniform(f.all)
        elseif f.all == false then fonts.setUniform(false) end
    end
end

local function saveEdits()
    local ok, err = pcall(function()
        love.filesystem.write(EDITS_FILE, "return " .. serialize.serialize(edits) .. "\n")
    end)
    if not ok then logger("could not save edits: %s", tostring(err)) end
end

-- Has the user changed anything with the editor? (a saved edit exists). Empty records left behind by merely
-- selecting a widget do not count, and neither does the sandbox's own default test background.
local function anyLeaf(t, depth)
    for _, v in pairs(t) do
        if type(v) == "table" then
            if depth < 6 and anyLeaf(v, depth + 1) then return true end
        elseif v ~= nil then
            return true
        end
    end
    return false
end

function editor.hasEdits()
    loadEdits()
    return anyLeaf(edits, 0)
end

local function bgSig(bg)
    return bg and ((bg.image or "") .. "|" .. tostring(bg.blur)) or "none"
end

-- numbers (or false/nil for "none") that differ by less than float noise are the same
local function sameNum(a, b)
    if not a or not b then return (not a) == (not b) end
    return math.abs(a - b) < 1e-5
end

-- Has the file changed since this edit was recorded? (`from` is what it said then.)
local function sourceChanged(target, from)
    if type(from) ~= "table" then return false end            -- older save: no record, trust it
    if from.text ~= nil and target.text ~= from.text then return true end
    if from.color ~= nil and colorKey(target.color) ~= from.color then return true end
    if from.font ~= nil and (target.font or "") ~= from.font then return true end
    if from.radius ~= nil and (target.radius or -1) ~= from.radius then return true end
    return false
end

-- The background picked for a widget screen (the main menu) is mirrored into the shared
-- menu background (config.menuBackground), so every other page -- pause, settings,
-- keyboard, ... -- shows the same picture, blur and dim. `cleared` = explicitly off.
local function mirrorShared(def, cleared)
    if def.background and def.background.image then
        bgui.setShared({ image = def.background.image, blur = def.background.blur, dim = def.dim })
    elseif cleared then
        bgui.setShared(nil)
    end
end

-- What is ACTUALLY drawn behind this page: its own background, else the shared menu background
-- (config.menuBackground / ui/menu_background.lua). The editor must start from this, not from
-- def.background alone -- otherwise a page showing the shared picture reads "off", the first B
-- press "turns it on" (same picture), and only the second really turns it off.
local function effectiveBg(def)
    return def.background or bgui.shared()
end

-- If the page is showing the shared background (def.background == nil), copy its picture, blur
-- and dim into the page so B / [ ] / - = start from what is on screen. Does nothing otherwise.
local function adoptShared(def)
    if def.background then return end
    local shared = bgui.shared()
    if not (shared and shared.image) then return end
    def.background = { image = shared.image, blur = shared.blur or bgBlur }
    bgBlur = def.background.blur
    if shared.dim then def.dim = shared.dim end
end

-- Does the sandbox's default test background belong on this screen?
local function wantsDefaultBackground(def)
    local only = config.defaultBackgroundScreens
    return only == nil or only[def.id] == true
end

-- Called by the sandbox every time a widget screen is drawn (and by export-all);
-- the first time a screen is seen, its saved edits are applied.
function editor.seen(def)
    -- A text page creates its rows lazily as they are first drawn (def.pending): apply the
    -- saved edits again so the new rows get theirs.
    if applied[def] and not def.pending then return end
    applied[def] = true
    def.pending = nil
    loadEdits()
    local mine = edits[def.id] or {}
    local pr = { dim = def.dim, bg = bgSig(def.background),
                 bgSpec = def.background and { image = def.background.image, blur = def.background.blur } or nil }
    pristine[def] = pr
    local dropped = 0

    -- A static screen (the in-game HUD) draws over the game with no backdrop, so it
    -- has no dim / background to restore or mirror.
    if not def.static and not def.textOnly then
    -- dim (older saves stored a bare number)
    local d = mine.__dim
    if type(d) == "number" then d = { value = d } end
    if type(d) == "table" and d.from ~= nil and not sameNum(pr.dim, d.from) then
        mine.__dim, d, dropped = nil, nil, dropped + 1
    end
    if type(d) == "table" and type(d.value) == "number" then def.dim = d.value end

    -- background
    local bg = mine.__background
    if type(bg) == "table" and bg.from ~= nil and bg.from ~= pr.bg then
        mine.__background, bg, dropped = nil, nil, dropped + 1
    end
    if type(bg) == "table" then
        if bg.off then def.background = nil
        elseif bg.image then def.background = { image = bg.image, blur = bg.blur or bgBlur } end
        if bg.blur then bgBlur = bg.blur end
    elseif def.background == nil and wantsDefaultBackground(def) and not bgui.shared() then
        -- Nothing chosen yet: start with the sandbox's default test background.
        local dflt = config.defaultBackground
        local image = dflt and dflt.image
        if dflt and not (image and love.filesystem.getInfo(image)) then
            image = bgui.list()[1]               -- any image dropped in background/
        end
        if dflt and image then
            bgBlur = dflt.blur or bgBlur
            def.background = { image = image, blur = bgBlur }
            if d == nil and dflt.dim then def.dim = dflt.dim end
        end
    end

    mirrorShared(def, type(bg) == "table" and bg.off)
    end

    -- text / color of widgets
    local targets = targetsOf(def)
    for key, e in pairs(mine) do
        local t = targets[key]
        if t and key:sub(1, 2) ~= "__" then
            remember(t)
            if sourceChanged(t, e.from) then
                mine[key], dropped = nil, dropped + 1
            else
                if type(e.text) == "string" then t.text = e.text end
                if e.color ~= nil then t.color = e.color end
                if e.font == false then t.font = nil                  -- explicitly "default"
                elseif type(e.font) == "string" then t.font = e.font end
                if e.radius == false then t.radius = nil                  -- explicitly "default"
                elseif type(e.radius) == "number" then t.radius = e.radius end
                if type(e.dy) == "number" then t.dy = e.dy elseif e.dy == false then t.dy = nil end
                if e.shape == false then t.shape = nil elseif type(e.shape) == "string" then t.shape = e.shape end
                if e.fill == false then t.fill = nil elseif type(e.fill) == "table" then t.fill = e.fill end
                if e.shapeAlpha == false then t.shapeAlpha = nil elseif type(e.shapeAlpha) == "number" then t.shapeAlpha = e.shapeAlpha end
            end
        end
    end

    if dropped > 0 then
        saveEdits()
        logger("%s: file changed since your editor edits -- %d stale edit(s) dropped, the file wins",
            def.id, dropped)
    end
end

local function record(s)
    loadEdits()
    edits[s.def.id] = edits[s.def.id] or {}
    local o = originals[s.target] or {}
    local e = {}
    if type(s.target.text) == "string" then e.text = s.target.text end
    e.color = s.target.color
    if s.target.font ~= o.font then e.font = s.target.font or false end   -- false = back to "default"
    if s.target.radius ~= o.radius then e.radius = s.target.radius or false end
    if s.target.dy ~= o.dy then e.dy = s.target.dy or false end
    if s.target.shape ~= o.shape then e.shape = s.target.shape or false end
    if fillKey(s.target.fill) ~= fillKey(o.fill) then e.fill = s.target.fill or false end
    if not sameNum(s.target.shapeAlpha, o.shapeAlpha) then e.shapeAlpha = s.target.shapeAlpha or false end

    local unchanged = (e.text == nil or e.text == o.text) and colorKey(e.color) == colorKey(o.color)
        and s.target.font == o.font and s.target.radius == o.radius and s.target.dy == o.dy
        and s.target.shape == o.shape and fillKey(s.target.fill) == fillKey(o.fill) and sameNum(s.target.shapeAlpha, o.shapeAlpha)
    if unchanged then
        edits[s.def.id][s.key] = nil
    else
        e.from = { text = type(o.text) == "string" and o.text or nil, color = colorKey(o.color), font = o.font or "",
                   radius = o.radius or -1, dy = o.dy or 0 }
        edits[s.def.id][s.key] = e
    end
    saveEdits()
end

-- ---------------------------------------------------------------------------
-- Current screen + selection
-- ---------------------------------------------------------------------------
local function current()
    local last = widgets.last
    if last and (love.timer.getTime() - last.time) < STALE_AFTER then
        -- The HUD keeps drawing under a non-widget menu (Settings opened from Pause, ...):
        -- it is not editable while something covers it.
        if last.def.static and menu_input.getCurrentScreenName() then return nil end
        return last
    end
    return nil
end

local function itemKey(item)
    if item.kind == "label" then return item.id end
    return item.id .. "#" .. (item.key or item.index)
end

-- Screen-space box of an item (labels use the real text width, not the full row).
local function itemBox(item, last)
    if item.kind == "label" then
        local t = targetsOf(last.def)[itemKey(item)]            -- carries the file's font / role, if any
        local role = (t and t.role) or item.role or (item.id == "hint" and "hint") or "title"
        local f = fonts.get(item.fontSize * last.uiScale, role, (t and t.font) or item.font)
        local tw = f:getWidth(item.text or "")
        return (last.width - tw) / 2, item.y, tw, item.h
    end
    return item.x, item.y, item.w, item.h
end

local function selectItem(item, last)
    local def = last.def
    local key = itemKey(item)
    local target = targetsOf(def)[key]
    if not target then return end
    remember(target)
    sel = { def = def, key = key, target = target, item = item,
            label = (item.kind == "label" and item.id or (item.text or key)) }
    -- Show the text as written in the file ("{config.title}"), not what it resolves to,
    -- so a binding survives until you deliberately type over it.
    buf.text = type(target.text) == "string" and target.text or (item.text or "")
    buf.color = toHex(item.color)
    buf.fill = type(target.fill) == "table" and toHex(target.fill) or "default"
    field = "text"
end

-- Writes ONE field's buffer to the widget (so touching the text never pins its color).
local function applyBuffer(which)
    if not sel then return end
    if which == "text" then
        sel.target.text = buf.text
    elseif which == "fill" then
        local str = (buf.fill or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if str == "" or str:lower() == "default" then
            sel.target.fill = nil
        else
            local hex = str:match("^#?(%x%x%x%x%x%x)$")
            if hex then
                sel.target.fill = { tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255,
                                    tonumber(hex:sub(5, 6), 16) / 255 }
            else
                return                                           -- half-typed: keep what it was until it is valid
            end
        end
    else
        local c = parseColor(buf.color)
        if c then sel.target.color = c end
    end
    record(sel)
end

-- FONT field: the choices are "default" (nil: the element's role / the project font) followed
-- by every font under fonts/. Stepping wraps around and applies at once.
local function fontChoices()
    local list = { { name = nil } }
    for _, f in ipairs(fonts.list()) do list[#list + 1] = { name = f.name, path = f.path } end
    return list
end

local function fontIndex(list, name)
    if name == nil then return 1 end
    local path = fonts.resolve(name)
    for i = 2, #list do
        if list[i].path == path then return i end
    end
    return 1                                     -- a name that matches nothing counts as default
end

local function stepFont(dir)
    if not sel then return end
    local list = fontChoices()
    if #list == 1 then logger("no fonts found under %s/fonts", LIB_DIR) return end
    local i = fontIndex(list, sel.target.font) + dir
    if i < 1 then i = #list elseif i > #list then i = 1 end
    sel.target.font = list[i].name
    record(sel)
    if fonts.uniform() then
        logger("note: ALL FONTS is on (%s), so this element's own font shows once you turn it off (Shift+F until 'off')",
            tostring(fonts.uniform()))
    end
end

-- ROUND field: corner radius of the selected button, whole numbers 0..helpers.MAX_RADIUS in 1080p
-- reference pixels (nil = the project default, config.buttonRadius). Only buttons have corners.
local function hasRadius() return sel ~= nil and sel.item ~= nil and sel.item.kind == "button" end

local function defaultRadius() return math.max(0, math.min(helpers.MAX_RADIUS, tonumber(require(ROOT .. ".config").buttonRadius) or 0)) end

local function setRadius(v)
    if not hasRadius() then return end
    if v ~= nil then v = math.max(0, math.min(helpers.MAX_RADIUS, math.floor(v + 0.5))) end
    if sel.target.radius == v then return end
    sel.target.radius = v
    record(sel)
end

local function stepRadius(delta)
    if not hasRadius() then return end
    setRadius((sel.target.radius or defaultRadius()) + delta)
end

-- SHAPE field: round (the default, nil) | triangle | none. < > steps through them, wrapping.
local function shapeIndex(v)
    for i, name in ipairs(helpers.SHAPES) do if name == (v or "round") then return i end end
    return 1
end

local function setShape(v)
    if not hasRadius() then return end
    if v == "round" then v = nil end                             -- round IS the default
    if sel.target.shape == v then return end
    sel.target.shape = v
    record(sel)
end

local function stepShape(dir)
    if not hasRadius() then return end
    local i = shapeIndex(sel.target.shape) + dir
    if i < 1 then i = #helpers.SHAPES elseif i > #helpers.SHAPES then i = 1 end
    setShape(helpers.SHAPES[i])
end

-- ALPHA field: how see-through the button's shape is, whole percent 0..100 (nil = 100, solid). The text stays solid.
local function setAlpha(v)
    if not hasRadius() then return end
    if v ~= nil then
        v = math.max(0, math.min(1, math.floor(v * 100 + 0.5) / 100))
        if v >= 1 then v = nil end
    end
    if sameNum(sel.target.shapeAlpha, v) then return end
    sel.target.shapeAlpha = v
    record(sel)
end

local function stepAlpha(delta) if hasRadius() then setAlpha((sel.target.shapeAlpha or 1) + delta / 100) end end

-- MOVE field: slides the selected button / row / title / hint along its vertical axis (X stays centered),
-- in 1080p reference pixels, -MOVE_MAX..MOVE_MAX, 0 = where the layout puts it (stored as nil). Works on
-- every page: the menu pages (data) and the hand-coded ones (their pages add the dy themselves).
local MOVE_MAX = 400
local function hasMove()
    if sel == nil or sel.item == nil then return false end
    local k = sel.item.kind
    if k == "label" then return true end                                  -- every title / hint, on every page
    return k == "button" and ((sel.item.widget ~= nil and sel.item.widget.type == "stack")   -- menu-page stacks
        or sel.item.id == "rows")                                         -- hand-coded pages' rows
end

local function setMove(v)
    if not hasMove() then return end
    v = v and math.max(-MOVE_MAX, math.min(MOVE_MAX, math.floor(v + 0.5))) or 0
    if v == 0 then v = nil end
    if sel.target.dy == v then return end
    sel.target.dy = v
    record(sel)
end

local function stepMove(delta) if hasMove() then setMove((sel.target.dy or 0) + delta) end end

-- SHIFT+F: one font for EVERYTHING. Steps through off -> every font in fonts/ -> off (wraps), applies
-- at once, is remembered in the save folder and written out by Ctrl+E as ui/all_fonts.lua.
local function saveUniform(name)
    loadEdits()
    edits.__fonts = { all = name or false }
    saveEdits()
end

local function stepUniform(dir)
    local list = fontChoices()
    if #list == 1 then return logger("no fonts found under %s/fonts", LIB_DIR) end
    local i = fontIndex(list, fonts.uniform()) + dir
    if i < 1 then i = #list elseif i > #list then i = 1 end
    local name = list[i].name
    fonts.setUniform(name or false)
    saveUniform(name)
    if name then
        logger("ALL FONTS: %s  (%d/%d)  -- Shift+F next, Ctrl+Shift+F previous, off = every element keeps its own font",
            name, i - 1, #list - 1)
    else
        logger("ALL FONTS: off -- every element uses its own font / role / the project font again")
    end
end

local function resetSelected()
    if not sel then return end
    local o = originals[sel.target]
    if o then
        sel.target.text, sel.target.color, sel.target.font = o.text, o.color, o.font
        sel.target.radius = o.radius
        sel.target.dy = o.dy
        sel.target.shape, sel.target.fill, sel.target.shapeAlpha = o.shape, o.fill, o.shapeAlpha
    end
    loadEdits()
    if edits[sel.def.id] then edits[sel.def.id][sel.key] = nil end
    saveEdits()
    -- Refresh buffers from the restored values.
    local t = sel.target
    buf.text = type(t.text) == "function" and t.text() or (t.text or "")
    buf.color = toHex(t.color)
    buf.fill = type(t.fill) == "table" and toHex(t.fill) or "default"
    logger("reset %s", sel.label)
end

-- ---------------------------------------------------------------------------
-- Background (B cycles images from background/, [ ] changes blur)
-- ---------------------------------------------------------------------------
local function recordBackground(def)
    loadEdits()
    edits[def.id] = edits[def.id] or {}
    local bg = def.background
    local from = pristine[def] and pristine[def].bg or nil
    edits[def.id].__background = bg and { image = bg.image, blur = bg.blur, from = from }
                                     or { off = true, blur = bgBlur, from = from }
    saveEdits()
end

local function cycleBackground()
    local last = current()
    if not last then return logger("no widget screen to put a background behind") end
    local def = last.def
    if def.static then return logger("the HUD draws over the game: it has no background") end
    if def.textOnly then return logger("this page shows the shared menu background: change it with B on the main menu") end
    local list = bgui.list()
    if #list == 0 then return logger("no images in %s/background/ (add a png or jpg)", LIB_DIR) end

    adoptShared(def)
    local idx = 0
    if def.background then
        for i, path in ipairs(list) do if path == def.background.image then idx = i end end
    end
    if idx < #list then
        def.background = { image = list[idx + 1], blur = (def.background and def.background.blur) or bgBlur }
        logger("background: %s  (blur %d)", list[idx + 1], def.background.blur)
    else
        def.background = nil
        logger("background off")
    end
    recordBackground(def)
    mirrorShared(def, true)
end

local function changeBlur(delta)
    local last = current()
    if last and not last.def.static and not last.def.textOnly then adoptShared(last.def) end
    bgBlur = math.max(0, math.min(bgui.MAX_BLUR, bgBlur + delta))
    if last and last.def.background then
        last.def.background.blur = bgBlur
        recordBackground(last.def)
        mirrorShared(last.def)
    end
    logger("blur %d / %d", bgBlur, bgui.MAX_BLUR)
end

local function changeDim(delta)
    local last = current()
    if not last then return logger("no widget screen to dim") end
    local def = last.def
    if def.static then return logger("the HUD draws over the game: it has no dim") end
    if def.textOnly then return logger("this page shows the shared menu background: change its dim with - = on the main menu") end
    adoptShared(def)
    def.dim = math.max(0, math.min(1, math.floor(((def.dim or 0) + delta) * 20 + 0.5) / 20))
    loadEdits()
    edits[def.id] = edits[def.id] or {}
    edits[def.id].__dim = { value = def.dim, from = (pristine[def] and pristine[def].dim) or false }
    saveEdits()
    mirrorShared(def)
    logger("dim %d%%", math.floor(def.dim * 100 + 0.5))
end

-- ---------------------------------------------------------------------------
-- Export
-- ---------------------------------------------------------------------------
-- Deep-copies a value as pure data. A function can't be written as data: a `text`
-- function is replaced by the text it shows right now, any other function is left
-- out, and each is reported in `warnings` (if given) so the file says so.
local function bake(v, warnings, where)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do
        if type(val) == "function" then
            if k == "text" then
                out[k] = val()
                if warnings then
                    warnings[#warnings + 1] = string.format(
                        '%s: text was a function, saved as what it shows now ("%s"). Use a {module.field} binding to keep it live.',
                        where, tostring(out[k]))
                end
            elseif warnings then
                warnings[#warnings + 1] = string.format(
                    '%s: %s() is a function and can\'t be exported, so it was left out. Use showIf = "module.field" instead of visible().',
                    where, tostring(k))
            end
        else
            out[k] = bake(val, warnings, where)
        end
    end
    return out
end
editor.bake = bake

local function safeRelPath(p)
    return type(p) == "string" and p:match("^[%w_%-%./]+%.lua$") ~= nil
        and not p:find("..", 1, true) and p:sub(1, 1) ~= "/"
end

local function fileOf(def) return def.file or ("ui/" .. def.id .. ".lua") end

local function projectFile(def) return LIB_DIR .. "/" .. fileOf(def) end

-- The `local ROOT = ...` line an exported screen starts with, so the file works
-- wherever the library folder is. Pattern depends on how deep the file sits.
local function rootLine(file)
    local n = 0
    for _ in file:gmatch("[^/]+") do n = n + 1 end
    if file:match("[^/]+$") == "init.lua" then n = n - 1 end
    return 'local ROOT = (...):match("^(.*)' .. ("%.[^.]+"):rep(n) .. '$")'
end

local function apiOf(def) return def.api or (def.id:sub(1, 1):upper() .. def.id:sub(2)) end

-- The complete replacement file for a screen. Returns source, warnings, file
-- (the project-relative path it replaces, e.g. "ultimate_ui/ui/main_menu.lua").
local function exportSource(def)
    local warnings = {}
    local data = {}
    for k, v in pairs(def) do
        if k == "widgets" then
            data.widgets = {}
            for _, w in ipairs(v) do
                data.widgets[#data.widgets + 1] = bake(w, warnings, 'widget "' .. tostring(w.id) .. '"')
            end
        elseif type(v) ~= "function" then
            data[k] = bake(v, warnings, "screen")
        end
    end
    data.file, data.api = fileOf(def), apiOf(def)
    local where = LIB_DIR .. "/" .. data.file          -- project-relative path of the file

    -- Dim / background: export what the FILE said unless you chose otherwise in the
    -- editor, so the sandbox's default test background never leaks into a drop-in.
    loadEdits()
    local mine, pr = edits[def.id] or {}, pristine[def]
    if pr then
        if not mine.__dim then data.dim = pr.dim end
        if not mine.__background then data.background = pr.bgSpec end
    end

    if not safeRelPath(data.file) then
        error("screen.file must be a plain relative .lua path (got " .. tostring(data.file) .. ")")
    end

    local api = data.api
    local L = {
        "-- " .. where .. "  (screen \"" .. def.id .. "\")",
        "-- Exported from the sandbox editor on " .. os.date("%Y-%m-%d %H:%M") .. ".",
        "--",
        "-- DROP-IN: copy this file over " .. where .. " in your project. Nothing else has to",
        "-- change -- it provides the functions ui/init.lua and menu_input.lua already call",
        "-- (draw" .. api .. ", handle" .. api .. "Click, getRowCount, getActionAt).",
        "--",
        "-- It is plain data: edit it by hand, or tweak it again in the editor (love . --sandbox,",
        "-- F11, Ctrl+E). To add a button, add { text = \"...\", action = \"...\" } to a stack and",
        "-- handle the action in menu_input.lua. In text, {config.title} pulls a live value;",
        "-- showIf = \"config.subtitle\" hides a widget while that value is empty. See ui/widgets.lua.",
    }
    if data.background and data.background.image then
        L[#L + 1] = "--"
        L[#L + 1] = "-- Background: " .. data.background.image .. " -- ship that file with your game."
    end
    for _, w in ipairs(warnings) do L[#L + 1] = "-- NOTE: " .. w end
    L[#L + 1] = ""
    L[#L + 1] = rootLine(data.file)
    L[#L + 1] = "local widgets = require(ROOT .. \".ui.widgets\")"
    L[#L + 1] = ""
    L[#L + 1] = "local screen = " .. serialize.serialize(data)
    L[#L + 1] = ""
    L[#L + 1] = "return widgets.screenModule(screen)"
    L[#L + 1] = ""
    return table.concat(L, "\n"), warnings, where
end
editor.exportSource = exportSource

local function isWindows() return package.config:sub(1, 1) == "\\" end
local function dirOf(p) return p:match("^(.*)/[^/]*$") or "" end

-- Writes outside the save folder when possible (so the file lands in the
-- project's exports/ folder); falls back to the save folder otherwise.
-- Returns the path to show (relative), the full path -- or nil, error.
local exportProblems = {}      -- why writes fell back / failed, shown after the export finishes

local function trace(fmt, ...)
    local ok, msg = pcall(string.format, fmt, ...)
    msg = ok and msg or tostring(fmt)
    print("[sandbox] " .. msg)
    local old = love.filesystem.getInfo("ultimate_ui_export_log.txt") and love.filesystem.read("ultimate_ui_export_log.txt") or ""
    pcall(love.filesystem.write, "ultimate_ui_export_log.txt", old .. os.date("%H:%M:%S ") .. msg .. "\n")
end

local function writeBackup(relFile, src)
    local rel = EXPORT_DIR .. "/" .. relFile
    local base = love.filesystem.getSource and love.filesystem.getSource() or nil
    trace("export %s  (source=%s)", rel, tostring(base))
    if base and base ~= "" then
        local root = base:gsub("[/\\]+$", "")
        local path = root .. "/" .. rel
        local f, ioErr = io.open(path, "wb")
        if not f then
            trace("io.open failed: %s -- trying to create the folder", tostring(ioErr))
            local dir = root .. "/" .. dirOf(rel)
            if dir:find('["`$\n]') then
                trace("folder path has a character the shell step refuses: %s", dir)
            else
                local cmd
                if isWindows() then cmd = 'mkdir "' .. (dir:gsub("/", "\\")) .. '"'
                else cmd = 'mkdir -p "' .. dir .. '"' end
                local okx, how, code = os.execute(cmd)
                trace("os.execute(%s) -> %s %s %s", cmd, tostring(okx), tostring(how), tostring(code))
                f, ioErr = io.open(path, "wb")
                if not f then trace("io.open still failed: %s", tostring(ioErr)) end
            end
        end
        if f then
            local okw, werr = f:write(src)
            f:close()
            if okw then
                trace("wrote %s", path)
                return rel, path
            end
            trace("write failed: %s", tostring(werr))
        end
        exportProblems[#exportProblems + 1] = "could not write into the project folder (" .. tostring(ioErr) .. ")"
    else
        exportProblems[#exportProblems + 1] = "love.filesystem.getSource() gave nothing"
    end
    love.filesystem.createDirectory(dirOf(rel))
    local ok, err = love.filesystem.write(rel, src)
    if ok then
        local full = love.filesystem.getSaveDirectory() .. "/" .. rel
        trace("fell back to the save folder: %s", full)
        return rel .. "  (SAVE FOLDER, F9)", full
    end
    trace("save-folder write failed too: %s", tostring(err))
    return nil, err
end

-- One export file: the project mirror first (when the host gave one and a project is open), then the backup /
-- standalone copy. Returns the path to show + the full path of the backup copy, or nil, error when NOTHING was written.
local function writeExport(relFile, src)
    local mirrored, mirrorErr
    if exportMirror then
        local okm, res, err = pcall(exportMirror, relFile, src)
        if not okm then mirrorErr = tostring(res)
        elseif res then mirrored = res; mirroredCount = mirroredCount + 1
        elseif err and err ~= "no project" then mirrorErr = tostring(err) end
        if mirrored then
            trace("mirrored %s into the project (%s)", relFile, tostring(mirrored))
            mirroredTo = tostring(mirrored)
        elseif mirrorErr then
            trace("project mirror failed for %s: %s", relFile, mirrorErr)
            exportProblems[#exportProblems + 1] = "could not write into the project (" .. mirrorErr .. ")"
        end
    end
    local shown, full = writeBackup(relFile, src)
    if shown then return shown, full end
    if mirrored then return mirrored .. "  (project only, backup failed)", mirrored end
    return nil, full
end

editor.writeExport = writeExport      -- (exposed for tests/test_build.lua: the dual write)

local function editableList()
    local ids = {}
    for _, d in ipairs(widgets.screens) do ids[#ids + 1] = d.id end
    return #ids > 0 and table.concat(ids, ", ") or "none"
end

-- The text pages' export: ONE file, ui/page_texts.lua, holding every text / color that differs
-- from what the page's code says. Pages read it at startup (widgets.textPage), so installing it
-- is the same drag-and-drop as any other export.
local PAGE_TEXTS_FILE = "ui/page_texts.lua"

local function fail(fmt, ...)
    local ok, msg = pcall(string.format, fmt, ...)
    msg = ok and msg or tostring(fmt)
    exportProblems[#exportProblems + 1] = msg
    trace("%s", msg)
    logger("%s", msg)
end

local function pageTextsSource()
    local data, count = {}, 0
    for _, def in ipairs(widgets.screens) do
        if def.textOnly then
            editor.seen(def)                      -- applies saved edits to pages not drawn yet
            for key, t in pairs(targetsOf(def)) do
                local d = widgets.defaults[t]
                if d then
                    local e = {}
                    if type(t.text) == "string" and t.text ~= d.text then e.text = t.text end
                    if toHex(t.color) ~= toHex(d.color) then e.color = t.color end
                    if t.font ~= d.font then e.font = t.font end
                    if t.radius ~= d.radius then e.radius = t.radius end
                    if t.dy ~= d.dy then e.dy = t.dy end
                    if t.shape ~= d.shape then e.shape = t.shape end
                    if fillKey(t.fill) ~= fillKey(d.fill) then e.fill = t.fill end
                    if not sameNum(t.shapeAlpha, d.shapeAlpha) then e.shapeAlpha = t.shapeAlpha end
                    if next(e) then
                        data[def.id] = data[def.id] or {}
                        data[def.id][key] = e
                        count = count + 1
                    end
                end
            end
        end
    end
    -- Rows are created lazily when a page is first DRAWN, so for a page you have not opened
    -- this session they are not targets yet. Keep what we know about them anyway -- the
    -- installed page_texts.lua first, then your saved editor edits on top -- otherwise
    -- exporting would silently drop (and overwrite) those rows.
    loadEdits()
    local installed = widgets.pageTexts()
    for _, def in ipairs(widgets.screens) do
        if def.textOnly then
            local targets = targetsOf(def)
            local function keep(key, e)
                if type(key) == "string" and key:sub(1, 5) == "rows#" and not targets[key] and type(e) == "table" then
                    local o = {}
                    if type(e.text) == "string" then o.text = e.text end
                    if e.color ~= nil then o.color = e.color end
                    if type(e.font) == "string" then o.font = e.font end
                    if type(e.radius) == "number" then o.radius = e.radius end
                    if type(e.dy) == "number" then o.dy = e.dy end
                    if type(e.shape) == "string" then o.shape = e.shape end
                    if type(e.fill) == "table" then o.fill = e.fill end
                    if type(e.shapeAlpha) == "number" then o.shapeAlpha = e.shapeAlpha end
                    if next(o) then
                        data[def.id] = data[def.id] or {}
                        data[def.id][key] = o
                        count = count + 1
                    end
                end
            end
            for key, e in pairs(installed[def.id] or {}) do keep(key, e) end
            for key, e in pairs(edits[def.id] or {}) do keep(key, e) end
        end
    end
    local where = LIB_DIR .. "/" .. PAGE_TEXTS_FILE
    local L = {
        "-- " .. where .. "  (the hand-coded pages' texts)",
        "-- Exported from the sandbox editor on " .. os.date("%Y-%m-%d %H:%M") .. ".",
        "--",
        "-- DROP-IN: copy this file over " .. where .. " in your project and restart. The Settings,",
        "-- Keyboard, Controller, Other, Textures and Loading pages read it at startup and show these",
        "-- texts / colors instead of the ones in their code. Only what you changed is listed.",
        "--",
        "-- Layout: [page id][\"title\" | \"hint\" | \"rows#<row key>\"] = { text = \"...\", color = ..., font = \"...\", radius = 12, shape = \"triangle\", fill = { 0.2, 0.3, 0.8 }, shapeAlpha = 0.6, dy = -20 }",
        "-- Edit it by hand, or tweak it again in the editor (love . --sandbox, F11, Ctrl+E).",
        "",
        "return " .. serialize.serialize(data),
        "",
    }
    return table.concat(L, "\n"), count, where
end

local function exportPageTexts(quiet)
    local ok, src, count, file = pcall(pageTextsSource)
    if not ok then fail("export failed (page texts): %s", tostring(src)) return false end
    local shown, full = writeExport(file, src)
    if not shown then fail("export failed (page texts): %s", tostring(full)) return false end
    print("[sandbox] exported " .. tostring(full))
    if not quiet then
        logger("exported %s (%d edited text(s))  -- drop it over %s", shown, count, file)
    end
    return true, count
end

-- The shared menu background (what every page behind the menus shows) as ONE small file,
-- ui/menu_background.lua, which ui/background.lua reads when config.menuBackground is nil.
-- This is what makes the picture appear in plain `love .` after you install the export.
local MENU_BG_FILE = "ui/menu_background.lua"

local function exportMenuBackground(quiet)
    local spec = bgui.shared()
    local where = LIB_DIR .. "/" .. MENU_BG_FILE
    local body
    if spec and spec.image then
        body = "return " .. serialize.serialize({ image = spec.image, blur = spec.blur or bgBlur, dim = spec.dim or 0.3 })
    else
        body = "return nil"
    end
    local src = table.concat({
        "-- " .. where .. "  (the shared menu background)",
        "-- Exported from the sandbox editor on " .. os.date("%Y-%m-%d %H:%M") .. ".",
        "--",
        "-- DROP-IN: copy this file over " .. where .. ". Every menu page draws this picture, in plain",
        "-- `love .` too. `return nil` = no background. config.menuBackground, if set, wins over this file.",
        "-- Ship the image with your game.",
        "",
        body,
        "",
    }, "\n")
    local shown, full = writeExport(where, src)
    if not shown then fail("export failed (menu background): %s", tostring(full)) return false end
    print("[sandbox] exported " .. tostring(full))
    if not quiet then logger("exported %s  -- drop it over %s", shown, where) end
    return true
end

-- The "every font" override (Shift+F) as ONE small file, ui/all_fonts.lua, which fonts.lua reads at
-- startup. `return nil` = off. This is what makes the font you picked show in plain `love .`.
local ALL_FONTS_FILE = "ui/all_fonts.lua"

local function exportAllFonts(quiet)
    local name = fonts.uniform()
    local where = LIB_DIR .. "/" .. ALL_FONTS_FILE
    local body = name and ("return " .. serialize.serialize({ font = name })) or "return nil"
    local src = table.concat({
        "-- " .. where .. "  (the every-font override)",
        "-- Exported from the sandbox editor on " .. os.date("%Y-%m-%d %H:%M") .. ".",
        "--",
        "-- DROP-IN: copy this file over " .. where .. ". While it names a font, ALL text in the UI is drawn",
        "-- in that font (beating per-element fonts, roles and config.font). `return nil` = no override.",
        "",
        body,
        "",
    }, "\n")
    local shown, full = writeExport(where, src)
    if not shown then fail("export failed (all fonts): %s", tostring(full)) return false end
    print("[sandbox] exported " .. tostring(full))
    if not quiet then logger("exported %s  -- drop it over %s", shown, where) end
    return true
end

local function exportDef(def, quiet)
    if def.textOnly then return exportPageTexts(quiet) end
    local ok, src, warnings, file = pcall(exportSource, def)
    if not ok then fail("export failed (%s): %s", tostring(def.id), tostring(src)) return false end
    local shown, full = writeExport(file, src)
    if not shown then fail("export failed (%s): %s", tostring(def.id), tostring(full)) return false end
    print("[sandbox] exported " .. tostring(full))
    for _, w in ipairs(warnings) do logger("note: %s", w) end
    if not quiet then logger("exported %s  -- drop it over %s", shown, file) end
    return true
end

-- Ctrl+E: the page you're looking at.
local function summarize(what, savedCount)
    local where = EXPORT_DIR .. "/" .. LIB_DIR .. "/"
    if mirroredCount > 0 then where = "project (" .. mirroredCount .. " written)  +  backup " .. EXPORT_DIR .. "/" end
    mirroredCount = 0
    if #exportProblems > 0 then
        local inSave = savedCount and savedCount > 0
        notifier((inSave and "SAVED, BUT NOT TO THE PROJECT FOLDER: " or "SAVE FAILED: ") .. exportProblems[1],
            inSave and "warn" or "error")
    elseif savedCount and savedCount > 0 then
        notifier(string.format("SAVED  %d file%s  >  %s", savedCount, savedCount == 1 and "" or "s", where), "ok")
    else
        notifier("NOTHING SAVED", "error")
    end
    if #exportProblems > 0 then
        logger("%s: PROBLEM: %s  (full log: ultimate_ui_export_log.txt in the save folder, F9)",
            what, exportProblems[1])
    end
    exportProblems = {}
end

function editor.export()
    exportProblems = {}
    local last = current()
    if not last then
        notifier("NOTHING SAVED: no editable page on screen", "error")
        return logger("nothing to export: nothing editable is on screen (editable: %s)", editableList())
    end
    local n = 0
    if exportDef(last.def) then n = n + 1 end
    if exportMenuBackground(true) then n = n + 1 end
    if exportAllFonts(true) then n = n + 1 end
    summarize("export", n)
end

-- Lets every widget page apply its saved edits / the default test background now, even
-- if it has not been drawn yet -- so the shared menu background is already in place
-- when you land straight on Settings, Pause, etc. Harmless to call every frame.
function editor.seenAll()
    for _, def in ipairs(widgets.screens) do editor.seen(def) end
end

-- Ctrl+Shift+E: every editable page, edits applied -- one complete set in exports/.
-- Pages you never touched come out exactly as their files describe them.
function editor.exportAll()
    exportProblems = {}
    loadEdits()
    local done, failed, edited = 0, 0, 0
    local haveTextPages = false
    for _, def in ipairs(widgets.screens) do
        editor.seen(def)                       -- applies saved edits to pages not drawn yet
        local e = edits[def.id]
        if e and next(e) then edited = edited + 1 end
        if def.textOnly then
            haveTextPages = true               -- all text pages go into ONE file, written below
        elseif exportDef(def, true) then done = done + 1 else failed = failed + 1 end
    end
    if haveTextPages then
        if exportPageTexts(true) then done = done + 1 else failed = failed + 1 end
    end
    if exportMenuBackground(true) then done = done + 1 else failed = failed + 1 end
    if exportAllFonts(true) then done = done + 1 else failed = failed + 1 end
    if done == 0 and failed == 0 then return logger("nothing to export: no widget-based pages found") end
    logger("exported %d page(s) (%d edited) to %s/%s", done, edited, EXPORT_DIR,
        failed > 0 and ("  -- " .. failed .. " FAILED, see above") or "")
    if done > 0 and mirroredCount > 0 then
        logger("installed in the open project (%d file(s)); backup copy in %s/", mirroredCount, EXPORT_DIR)
    elseif done > 0 then
        logger("install: drag %s/%s onto the project root, choose Replace, then restart",
            EXPORT_DIR, LIB_DIR:match("^[^/]+"))
    end
    summarize("export all", done)
end

-- ---------------------------------------------------------------------------
-- Export "cut": a black screen with moving dots while the (blocking) export runs
-- ---------------------------------------------------------------------------
-- Exporting writes files and can stall a frame or two, so instead of freezing on the page the
-- sandbox cuts to black with ". / . . / . . ." cycling, runs the export once that frame is
-- really on screen, holds the cut a moment, then cuts back and the save toast shows.
local job = nil                       -- { kind, start, frames, ran, doneAt }
local onExported = function() end
local CUT_MIN_AFTER = 0.45            -- seconds the cut stays up after the export finished

function editor.setOnExported(fn) onExported = fn or function() end end
function editor.exporting() return job ~= nil end

function editor.startExport(kind)
    if job then return end            -- already exporting
    job = { kind = kind, start = love.timer.getTime(), frames = 0, ran = false }
    logger("%s pressed: exporting...", kind == "all" and "Ctrl+Shift+E" or "Ctrl+E")
end

-- Called every frame by the sandbox (love.update).
function editor.update()
    -- ROUND slider: follow the mouse while the button is held (the press started it, see mousepressed)
    if dragRadius then
        if sel and hasRadius() and love.mouse.isDown(1) then radiusFromMouse((love.mouse.getPosition()))
        else dragRadius = false end
    end
    if dragMove then
        if sel and hasMove() and love.mouse.isDown(1) then moveFromMouse((love.mouse.getPosition()))
        else dragMove = false end
    end
    if dragAlpha then
        if sel and hasRadius() and love.mouse.isDown(1) then alphaFromMouse((love.mouse.getPosition()))
        else dragAlpha = false end
    end
    if not job then return end
    if not job.ran and job.frames >= 2 then          -- the black frame has been presented
        job.ran = true
        local ok, err = pcall(function()
            if job.kind == "all" then editor.exportAll() else editor.export() end
        end)
        if not ok then
            logger("EXPORT CRASHED: %s", tostring(err))
            trace("EXPORT CRASHED: %s", tostring(err))
            notifier("EXPORT CRASHED: " .. tostring(err), "error")
        end
        pcall(onExported)
        job.doneAt = love.timer.getTime()
    elseif job.ran and love.timer.getTime() - job.doneAt >= CUT_MIN_AFTER then
        job = nil
    end
end

-- Called last in love.draw, over everything (overlay included).
function editor.drawCut()
    if not job then return end
    job.frames = job.frames + 1
    local font = theme.font()
    local w, h = love.graphics.getDimensions()
    love.graphics.push("all")
    require(ROOT .. ".sandbox.overlay").cleanState()
    love.graphics.setColor(0, 0, 0, 1)
    love.graphics.rectangle("fill", 0, 0, w, h)
    local n = math.floor((love.timer.getTime() - job.start) * 3) % 3 + 1
    local dots = (". "):rep(n):sub(1, -2)
    love.graphics.setFont(font)
    love.graphics.setColor(1, 1, 1, 1)
    -- "exporting" stays put; the dots grow after it (. / . . / . . .) and start over.
    -- Anchored on the widest form so the word doesn't shift as the dots change.
    local label = "exporting "
    local x = math.floor((w - font:getWidth(label .. ". . .")) / 2)
    love.graphics.print(label .. dots, x, math.floor(h / 2 - font:getHeight() / 2))
    love.graphics.pop()
end

-- ---------------------------------------------------------------------------
-- Input
-- ---------------------------------------------------------------------------
function editor.toggle()
    active = not active
    sel = nil
    logger("edit mode %s", active and "ON" or "off")
end

local function ctrl()   -- Cmd counts as Ctrl on macOS only
    return love.keyboard.isDown("lctrl", "rctrl") or (love.system and love.system.getOS and love.system.getOS() == "OS X" and love.keyboard.isDown("lgui", "rgui"))
end
local function shift() return love.keyboard.isDown("lshift", "rshift") end

-- Returns true when the editor consumed the key.
function editor.keypressed(key)
    if key:match("^f%d+$") then return false end      -- sandbox hotkeys keep working

    -- Export works ALWAYS (edit mode or not). Your edits are saved the moment you make them,
    -- so exporting never needs the editor open.
    if key == "e" and ctrl() then
        editor.startExport(shift() and "all" or "one")
        return true
    end
    if not active then return false end
    if key == "escape" then
        if sel then sel = nil return true end
        return false          -- nothing selected: Esc is the game's (pause / back)
    end
    if not sel then
        if key == "b" then cycleBackground() return true end
        if key == "[" then changeBlur(-1) return true end
        if key == "]" then changeBlur(1) return true end
        if key == "-" then changeDim(-0.05) return true end
        if key == "=" then changeDim(0.05) return true end
        if key == "f" and shift() then stepUniform(ctrl() and -1 or 1) return true end   -- Shift+F: every font
        return false
    end

    if key == "tab" then
        -- text -> color -> font -> (buttons: radius -> shape -> fill -> alpha -> move) -> text
        local order = { "text", "color", "font" }
        if hasRadius() then
            for _, f in ipairs({ "radius", "shape", "fill", "alpha" }) do order[#order + 1] = f end
            if hasMove() then order[#order + 1] = "move" end
        end
        local idx = 0
        for i, f in ipairs(order) do if f == field then idx = i end end
        field = order[(idx % #order) + 1]
    elseif field == "move" and (key == "left" or key == "right" or key == "up" or key == "down") then
        -- Up / Down move the button the way they look on screen; Shift = 10 at a time
        local dir = (key == "left" or key == "up") and -1 or 1
        stepMove(dir * (shift() and 10 or 1))
    elseif field == "move" and key == "backspace" then
        setMove(nil)                                             -- back to the layout's position
    elseif field == "radius" and (key == "left" or key == "right" or key == "up" or key == "down") then
        local dir = (key == "left" or key == "down") and -1 or 1
        stepRadius(dir * (shift() and 5 or 1))
    elseif field == "radius" and (key == "backspace" or key == "v") then
        if key == "backspace" then setRadius(nil) end            -- back to the project default
    elseif field == "shape" and (key == "left" or key == "right" or key == "up" or key == "down") then
        stepShape((key == "left" or key == "up") and -1 or 1)
    elseif field == "shape" and key == "backspace" then
        setShape(nil)                                            -- back to round
    elseif field == "alpha" and (key == "left" or key == "right" or key == "up" or key == "down") then
        local dir = (key == "left" or key == "down") and -1 or 1
        stepAlpha(dir * (shift() and 25 or 5))
    elseif field == "alpha" and key == "backspace" then
        setAlpha(nil)                                            -- back to solid
    elseif field == "font" and (key == "left" or key == "right" or key == "up" or key == "down") then
        stepFont((key == "left" or key == "up") and -1 or 1)
    elseif field == "font" and (key == "backspace" or key == "v") then
        -- nothing to type into the FONT field
    elseif key == "backspace" then
        if field == "fill" and buf.fill == "default" then buf.fill = "" applyBuffer("fill") return true end
        local s = buf[field]
        local off = require("utf8").offset(s, -1)
        if off then buf[field] = s:sub(1, off - 1) end
        applyBuffer(field)
    elseif key == "delete" then resetSelected()
    elseif key == "v" and ctrl() and love.system and love.system.getClipboardText then
        local clip = (love.system.getClipboardText() or ""):gsub("[\r\n]+", " ")
        if field == "fill" and buf.fill == "default" then buf.fill = "" end
        buf[field] = buf[field] .. clip
        applyBuffer(field)
    end
    return true                                       -- nothing leaks to the game
end

-- Keys the game still receives in edit mode while nothing is selected: Esc, arrows and
-- Enter. That lets you open the pause menu, walk its rows and go back without leaving
-- edit mode. (While a widget is selected every key belongs to the text field.)
local PASS = { escape = true, up = true, down = true, ["return"] = true, kpenter = true }
function editor.passesKey(key) return active and sel == nil and PASS[key] == true end

function editor.textinput(text)
    if not (active and sel) then return false end
    if field == "font" or field == "radius" or field == "move" or field == "shape" or field == "alpha" then return true end   -- picked, not typed
    if (field == "color" and #buf.color >= 9) or (field == "fill" and #buf.fill >= 9) then return true end
    if field == "fill" and buf.fill == "default" then buf.fill = "" end                     -- typing replaces "default"
    buf[field] = buf[field] .. text
    applyBuffer(field)
    return true
end

-- Panel geometry (top-left, clear of the F1 panel on the right).
local function panel()
    local font = theme.font()
    local lh, pad = font:getHeight(), theme.PAD
    local fh = lh + 10                                   -- field height
    local labelW = math.max(font:getWidth("COLOR"), font:getWidth("ALPHA"), font:getWidth("SHAPE")) + 12
    local x, y, w = 8, 8, 600          -- wide enough for the longest font name next to its counter
    local p = { x = x, y = y, w = w }
    local top = y + pad + lh + 10                        -- below the title row
    p.text  = { x = x + pad + labelW, y = top, w = w - pad * 2 - labelW, h = fh }
    p.color = { x = x + pad + labelW, y = top + fh + 8, w = 112, h = fh }
    p.sw = {}
    local sx = p.color.x + p.color.w + 12
    for i, c in ipairs(SWATCHES) do
        p.sw[i] = { x = sx + ((i - 1) % 6) * 30, y = p.color.y + math.floor((i - 1) / 6) * (fh / 2),
                    w = 26, h = math.floor(fh / 2) - 3, value = c }
    end
    -- FONT row: [<] [ name ] [>]
    local fy = p.color.y + fh + 8
    p.fontPrev = { x = x + pad + labelW, y = fy, w = fh, h = fh }
    p.font     = { x = p.fontPrev.x + fh + 4, y = fy, w = p.text.w - (fh + 4) * 2, h = fh }
    p.fontNext = { x = p.font.x + p.font.w + 4, y = fy, w = fh, h = fh }
    local bottom = fy
    -- ROUND row (buttons only): [ slider ] [ value ]
    if hasRadius() then
        local ry = fy + fh + 8
        local vw = font:getWidth("default") + 16
        p.radius = { x = x + pad + labelW, y = ry, w = p.text.w, h = fh }
        p.radiusTrack = { x = p.radius.x, y = ry, w = p.radius.w - vw - 6, h = fh }
        p.radiusValue = { x = p.radiusTrack.x + p.radiusTrack.w + 6, y = ry, w = vw, h = fh }
        bottom = ry
        -- SHAPE row: [<] [ round / triangle / none ] [>]
        local sy = bottom + fh + 8
        p.shapePrev = { x = x + pad + labelW, y = sy, w = fh, h = fh }
        p.shape     = { x = p.shapePrev.x + fh + 4, y = sy, w = p.text.w - (fh + 4) * 2, h = fh }
        p.shapeNext = { x = p.shape.x + p.shape.w + 4, y = sy, w = fh, h = fh }
        bottom = sy
        -- FILL row: a hex box (#RRGGBB / default) with a live preview chip
        local fy2 = bottom + fh + 8
        p.fill = { x = x + pad + labelW, y = fy2, w = 112, h = fh }
        p.fillChip = { x = p.fill.x + p.fill.w + 12, y = fy2, w = fh * 2, h = fh }
        bottom = fy2
        -- ALPHA row: [ slider ] [ value ]
        local ay = bottom + fh + 8
        p.alpha = { x = x + pad + labelW, y = ay, w = p.text.w, h = fh }
        p.alphaTrack = { x = p.alpha.x, y = ay, w = p.alpha.w - vw - 6, h = fh }
        p.alphaValue = { x = p.alphaTrack.x + p.alphaTrack.w + 6, y = ay, w = vw, h = fh }
        bottom = ay
    end
    -- MOVE row (menu-page buttons): [ slider ] [ value ]
    if hasMove() then
        local my = bottom + fh + 8
        local vw = font:getWidth("default") + 16
        p.move = { x = x + pad + labelW, y = my, w = p.text.w, h = fh }
        p.moveTrack = { x = p.move.x, y = my, w = p.move.w - vw - 6, h = fh }
        p.moveValue = { x = p.moveTrack.x + p.moveTrack.w + 6, y = my, w = vw, h = fh }
        bottom = my
    end
    p.h = (bottom + fh + 6 + lh + pad) - y
    p.errorY = bottom + fh + 6
    return p
end

local function inside(r, x, y) return x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h end

-- Mouse x -> move, along the slider track (left = up, right = down, middle = 0). Snaps to 0 near the middle.
moveFromMouse = function(x)
    local t = panel().moveTrack
    if not t then return end
    local frac = (x - (t.x + 8)) / math.max(1, t.w - 16)
    local v = (math.max(0, math.min(1, frac)) * 2 - 1) * MOVE_MAX
    if math.abs(v) < 4 then v = 0 end
    setMove(v)
end

-- Mouse x -> alpha, along the slider track (left = clear, right = solid).
alphaFromMouse = function(x)
    local t = panel().alphaTrack
    if not t then return end
    local frac = (x - (t.x + 8)) / math.max(1, t.w - 16)
    setAlpha(math.max(0, math.min(1, frac)))
end

-- Mouse x -> radius, along the slider track (8px of margin at each end for the knob).
radiusFromMouse = function(x)
    local t = panel().radiusTrack
    if not t then return end
    local frac = (x - (t.x + 8)) / math.max(1, t.w - 16)
    setRadius(math.max(0, math.min(1, frac)) * helpers.MAX_RADIUS)
end

function editor.mousepressed(x, y, button)
    if not active then return false end
    if button ~= 1 then return true end
    local last = current()
    local p = panel()

    if sel and inside(p, x, y) then
        if inside(p.text, x, y) then field = "text"
        elseif inside(p.color, x, y) then field = "color"
        elseif inside(p.fontPrev, x, y) then field = "font" stepFont(-1)
        elseif inside(p.fontNext, x, y) or inside(p.font, x, y) then field = "font" stepFont(1)
        elseif p.radiusTrack and inside(p.radiusTrack, x, y) then
            field = "radius" dragRadius = true radiusFromMouse(x)
        elseif p.radiusValue and inside(p.radiusValue, x, y) then field = "radius" setRadius(nil)   -- click the number: default
        elseif p.shapePrev and inside(p.shapePrev, x, y) then field = "shape" stepShape(-1)
        elseif p.shapeNext and (inside(p.shapeNext, x, y) or inside(p.shape, x, y)) then field = "shape" stepShape(1)
        elseif p.fill and inside(p.fill, x, y) then field = "fill"
        elseif p.alphaTrack and inside(p.alphaTrack, x, y) then
            field = "alpha" dragAlpha = true alphaFromMouse(x)
        elseif p.alphaValue and inside(p.alphaValue, x, y) then field = "alpha" setAlpha(nil)      -- click the number: solid
        elseif p.moveTrack and inside(p.moveTrack, x, y) then
            field = "move" dragMove = true moveFromMouse(x)
        elseif p.moveValue and inside(p.moveValue, x, y) then field = "move" setMove(nil)          -- click the number: back to 0
        else
            for _, s in ipairs(p.sw) do
                if inside(s, x, y) then buf.color = s.value field = "color" applyBuffer("color") break end
            end
        end
        return true
    end

    -- Ctrl+click uses the game: press RESUME / EXIT TO MENU / PLAY without leaving edit mode.
    if ctrl() then sel = nil return false end

    if last then
        for i = #last.items, 1, -1 do
            local item = last.items[i]
            local bx, by, bw, bh = itemBox(item, last)
            if x >= bx - 6 and x <= bx + bw + 6 and y >= by - 4 and y <= by + bh + 4 then
                selectItem(item, last)
                return true
            end
        end
    end
    sel = nil
    return true
end

-- Hint lines for the bottom-left hint area (see overlay.lua), or nil.
function editor.hints()
    if not active then return nil end
    local last = current()
    if not last then
        return { "EDIT MODE: nothing editable is on screen right now. Editable pages: " .. editableList()
                 .. "  |  Shift+F all fonts (" .. (fonts.uniform() or "off") .. ")  |  F11 exit" }
    end
    local def = last.def
    local target = EXPORT_DIR .. "/" .. (def.textOnly and (LIB_DIR .. "/" .. PAGE_TEXTS_FILE) or projectFile(def))
    local allFonts = "Shift+F = ALL fonts (" .. (fonts.uniform() or "off") .. ")  |  Ctrl+Shift+F = previous"
    if not sel and def.textOnly then
        return { "EDIT MODE: click a title, button or hint to select it  |  Ctrl+click = press it  |  Esc = back",
                 allFonts,
                 "Ctrl+E export all page texts > " .. target .. "  |  Ctrl+Shift+E export all pages  |  F11 exit" }
    end
    if not sel and def.static then
        return { "EDIT MODE (HUD): click the title or a stat row to select it  |  Esc = pause",
                 allFonts,
                 "Ctrl+E export this page > " .. target .. "  |  Ctrl+Shift+E export all pages  |  F11 exit" }
    end
    if not sel then
        local bg = effectiveBg(def)
        local shownDim = (not def.background and bg and bg.dim) or def.dim or 0
        return { "EDIT MODE: click a title or button to select it  |  Ctrl+click = press it  |  Esc = back",
                 "B = background (" .. (bg and bg.image:match("[^/]+$") or "off") .. ")  |  [ ] = blur " .. (bg and bg.blur or bgBlur)
                     .. "/" .. bgui.MAX_BLUR
                     .. "  |  - = dim " .. math.floor(shownDim * 100 + 0.5) .. "%",
                 allFonts,
                 "Ctrl+E export this page > " .. target .. "  |  Ctrl+Shift+E export all pages  |  F11 exit" }
    end
    return { "EDITING \"" .. tostring(sel.label) .. "\":  type = change text  |  Tab = text / color / font / round  |  < > = font  |  Del = reset",
             "Ctrl+E export this page > " .. target .. "  |  Esc = deselect  |  F11 = exit edit mode" }
end

-- ---------------------------------------------------------------------------
-- Drawing (selection outlines + the small edit panel)
-- ---------------------------------------------------------------------------
function editor.draw()
    if not active then return end
    local last = current()
    local font = theme.font()
    local C = theme.color

    love.graphics.push("all")
    require(ROOT .. ".sandbox.overlay").cleanState()   -- ignore whatever the game left behind
    love.graphics.setFont(font)
    love.graphics.setLineWidth(2)

    if last then
        local mx, my = love.mouse.getPosition()
        for _, item in ipairs(last.items) do
            local bx, by, bw, bh = itemBox(item, last)
            local isSel = sel and sel.def == last.def and sel.key == itemKey(item)
            local hover = mx >= bx - 6 and mx <= bx + bw + 6 and my >= by - 4 and my <= by + bh + 4
            if isSel then love.graphics.setColor(C.select[1], C.select[2], C.select[3], 1)
            elseif hover then love.graphics.setColor(0.55, 0.9, 1, 0.9)
            else love.graphics.setColor(0.55, 0.9, 1, 0.3) end
            love.graphics.rectangle("line", math.floor(bx - 6), math.floor(by - 4),
                math.floor(bw + 12), math.floor(bh + 8))
        end
    end

    if sel and last then
        local p = panel()
        local lh = font:getHeight()
        theme.panel(p.x, p.y, p.w, p.h, 0.92)
        theme.print("EDITING  " .. tostring(sel.label), p.x + theme.PAD, p.y + theme.PAD, C.heading)

        local function fieldBox(r, label, value, focused)
            theme.print(label, p.x + theme.PAD, r.y + (r.h - lh) / 2, C.muted)
            love.graphics.setColor(focused and 0.16 or 0.09, focused and 0.16 or 0.09, focused and 0.24 or 0.11, 1)
            love.graphics.rectangle("fill", r.x, r.y, r.w, r.h)
            local ec = focused and C.select or { 0.4, 0.4, 0.45, 1 }
            love.graphics.setColor(ec[1], ec[2], ec[3], 1)
            love.graphics.setLineWidth(1)
            love.graphics.setLineStyle("rough")
            love.graphics.rectangle("line", r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1)

            local shown = value .. (focused and (math.floor(love.timer.getTime() * 2) % 2 == 0 and "_" or "") or "")
            local tw = font:getWidth(shown)
            local innerW = r.w - 12
            love.graphics.setScissor(r.x + 1, r.y + 1, r.w - 2, r.h - 2)
            theme.print(shown, r.x + 6 + math.min(0, innerW - tw), r.y + (r.h - lh) / 2, C.value)
            love.graphics.setScissor()
        end
        fieldBox(p.text, "TEXT", buf.text, field == "text")
        fieldBox(p.color, "COLOR", buf.color, field == "color")

        -- FONT: [<] name [>]; the name is drawn in the font it picks, so you see it as you step.
        do
            local list = fontChoices()
            local idx = fontIndex(list, sel.target.font)
            local name = list[idx].name
            local focused = field == "font"
            theme.print("FONT", p.x + theme.PAD, p.font.y + (p.font.h - lh) / 2, C.muted)
            love.graphics.setLineWidth(1)
            love.graphics.setLineStyle("rough")
            local function box(r, filled)
                love.graphics.setColor(focused and 0.16 or 0.09, focused and 0.16 or 0.09, focused and 0.24 or 0.11, 1)
                love.graphics.rectangle("fill", r.x, r.y, r.w, r.h)
                local ec = focused and C.select or { 0.4, 0.4, 0.45, 1 }
                love.graphics.setColor(ec[1], ec[2], ec[3], 1)
                love.graphics.rectangle("line", r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1)
            end
            box(p.fontPrev) box(p.font) box(p.fontNext)
            theme.print("<", p.fontPrev.x + (p.fontPrev.w - font:getWidth("<")) / 2, p.fontPrev.y + (p.fontPrev.h - lh) / 2, C.value)
            theme.print(">", p.fontNext.x + (p.fontNext.w - font:getWidth(">")) / 2, p.fontNext.y + (p.fontNext.h - lh) / 2, C.value)

            local count = string.format("%d/%d", idx, #list)
            local countW = font:getWidth(count)
            -- the name is clipped before the counter, so the two can never overlap
            love.graphics.setScissor(p.font.x + 1, p.font.y + 1, math.max(1, p.font.w - countW - 14), p.font.h - 2)
            if name then
                -- biggest preview size that fits the box next to the counter (bitmap-style fonts
                -- come out much wider / taller than their size suggests)
                local pf
                for _, sz in ipairs({ 18, 16, 14, 12 }) do
                    pf = fonts.get(sz, nil, name, true)      -- true: show the font being picked even while ALL FONTS is on
                    if pf:getWidth(name) <= p.font.w - countW - 20 and pf:getHeight() <= p.font.h - 2 then break end
                end
                love.graphics.setFont(pf)
                theme.print(name, p.font.x + 6, fonts.textY(p.font.y, p.font.h, pf), C.value)
                love.graphics.setFont(font)
            else
                theme.print("default", p.font.x + 6, p.font.y + (p.font.h - lh) / 2, C.muted)
            end
            love.graphics.setScissor(p.font.x + 1, p.font.y + 1, p.font.w - 2, p.font.h - 2)
            theme.print(count, p.font.x + p.font.w - countW - 6, p.font.y + (p.font.h - lh) / 2, C.muted)
            love.graphics.setScissor()
        end

        -- ROUND: [ slider ] [ value ]   (buttons only). The button itself changes live as you drag.
        if p.radiusTrack then
            local focused = field == "radius"
            local r = sel.target.radius
            local eff = r or defaultRadius()
            local t, v = p.radiusTrack, p.radiusValue
            theme.print("ROUND", p.x + theme.PAD, t.y + (t.h - lh) / 2, C.muted)
            love.graphics.setLineWidth(1)
            love.graphics.setLineStyle("rough")
            local function box(b)
                love.graphics.setColor(focused and 0.16 or 0.09, focused and 0.16 or 0.09, focused and 0.24 or 0.11, 1)
                love.graphics.rectangle("fill", b.x, b.y, b.w, b.h)
                local ec = focused and C.select or { 0.4, 0.4, 0.45, 1 }
                love.graphics.setColor(ec[1], ec[2], ec[3], 1)
                love.graphics.rectangle("line", b.x + 0.5, b.y + 0.5, b.w - 1, b.h - 1)
            end
            box(t) box(v)
            local gx0, gx1 = t.x + 8, t.x + t.w - 8
            local gy = math.floor(t.y + t.h / 2) - 1
            local kx = math.floor(gx0 + (eff / helpers.MAX_RADIUS) * (gx1 - gx0) + 0.5)
            local accent = r and C.select or C.muted             -- amber = you set it, grey = project default
            love.graphics.setColor(0.28, 0.28, 0.34, 1)
            love.graphics.rectangle("fill", gx0, gy, gx1 - gx0, 3)
            love.graphics.setColor(accent[1], accent[2], accent[3], 1)
            love.graphics.rectangle("fill", gx0, gy, kx - gx0, 3)
            love.graphics.rectangle("fill", kx - 4, t.y + 4, 8, t.h - 8)
            local label = r and tostring(r) or "default"
            theme.print(label, v.x + (v.w - font:getWidth(label)) / 2, v.y + (v.h - lh) / 2, r and C.value or C.muted)
        end

        -- SHAPE / FILL / ALPHA (buttons only). The button itself changes live as you edit.
        if p.shape then
            love.graphics.setLineWidth(1)
            love.graphics.setLineStyle("rough")
            local function box(r, focused)
                love.graphics.setColor(focused and 0.16 or 0.09, focused and 0.16 or 0.09, focused and 0.24 or 0.11, 1)
                love.graphics.rectangle("fill", r.x, r.y, r.w, r.h)
                local ec = focused and C.select or { 0.4, 0.4, 0.45, 1 }
                love.graphics.setColor(ec[1], ec[2], ec[3], 1)
                love.graphics.rectangle("line", r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1)
            end

            -- SHAPE: [<] name [>]
            local focused = field == "shape"
            theme.print("SHAPE", p.x + theme.PAD, p.shape.y + (p.shape.h - lh) / 2, C.muted)
            box(p.shapePrev, focused) box(p.shape, focused) box(p.shapeNext, focused)
            theme.print("<", p.shapePrev.x + (p.shapePrev.w - font:getWidth("<")) / 2, p.shapePrev.y + (p.shapePrev.h - lh) / 2, C.value)
            theme.print(">", p.shapeNext.x + (p.shapeNext.w - font:getWidth(">")) / 2, p.shapeNext.y + (p.shapeNext.h - lh) / 2, C.value)
            local sname = helpers.SHAPES[shapeIndex(sel.target.shape)]
            local slabel = sname .. (sel.target.shape and "" or "  (default)")
            theme.print(slabel, p.shape.x + 6, p.shape.y + (p.shape.h - lh) / 2, sel.target.shape and C.value or C.muted)

            -- FILL: hex box + chip showing the color (the template grey when it is "default")
            theme.print("FILL", p.x + theme.PAD, p.fill.y + (p.fill.h - lh) / 2, C.muted)
            do
                local ffocused = field == "fill"
                box(p.fill, ffocused)
                local shown = buf.fill .. (ffocused and (math.floor(love.timer.getTime() * 2) % 2 == 0 and "_" or "") or "")
                love.graphics.setScissor(p.fill.x + 1, p.fill.y + 1, p.fill.w - 2, p.fill.h - 2)
                theme.print(shown, p.fill.x + 6, p.fill.y + (p.fill.h - lh) / 2, buf.fill == "default" and C.muted or C.value)
                love.graphics.setScissor()
                local fc = sel.target.fill
                if type(fc) == "table" then love.graphics.setColor(fc[1], fc[2], fc[3], 1)
                else love.graphics.setColor(50 / 255, 50 / 255, 50 / 255, 1) end
                love.graphics.rectangle("fill", p.fillChip.x, p.fillChip.y, p.fillChip.w, p.fillChip.h)
                love.graphics.setColor(1, 1, 1, 0.5)
                love.graphics.rectangle("line", p.fillChip.x + 0.5, p.fillChip.y + 0.5, p.fillChip.w - 1, p.fillChip.h - 1)
            end

            -- ALPHA: [ slider ] [ value ]
            do
                local afocused = field == "alpha"
                local a = sel.target.shapeAlpha
                local eff = a or 1
                local t, v = p.alphaTrack, p.alphaValue
                theme.print("ALPHA", p.x + theme.PAD, t.y + (t.h - lh) / 2, C.muted)
                box(t, afocused) box(v, afocused)
                local gx0, gx1 = t.x + 8, t.x + t.w - 8
                local gy = math.floor(t.y + t.h / 2) - 1
                local kx = math.floor(gx0 + eff * (gx1 - gx0) + 0.5)
                local accent = a and C.select or C.muted
                love.graphics.setColor(0.28, 0.28, 0.34, 1)
                love.graphics.rectangle("fill", gx0, gy, gx1 - gx0, 3)
                love.graphics.setColor(accent[1], accent[2], accent[3], 1)
                love.graphics.rectangle("fill", gx0, gy, kx - gx0, 3)
                love.graphics.rectangle("fill", kx - 4, t.y + 4, 8, t.h - 8)
                local label = a and (math.floor(a * 100 + 0.5) .. "%") or "default"
                theme.print(label, v.x + (v.w - font:getWidth(label)) / 2, v.y + (v.h - lh) / 2, a and C.value or C.muted)
            end
        end

        -- MOVE: [ slider, 0 in the middle ] [ value ]   (menu-page buttons). The button + its text slide live.
        if p.moveTrack then
            local focused = field == "move"
            local d = sel.target.dy
            local t, v = p.moveTrack, p.moveValue
            theme.print("MOVE", p.x + theme.PAD, t.y + (t.h - lh) / 2, C.muted)
            love.graphics.setLineWidth(1)
            love.graphics.setLineStyle("rough")
            local function box(b)
                love.graphics.setColor(focused and 0.16 or 0.09, focused and 0.16 or 0.09, focused and 0.24 or 0.11, 1)
                love.graphics.rectangle("fill", b.x, b.y, b.w, b.h)
                local ec = focused and C.select or { 0.4, 0.4, 0.45, 1 }
                love.graphics.setColor(ec[1], ec[2], ec[3], 1)
                love.graphics.rectangle("line", b.x + 0.5, b.y + 0.5, b.w - 1, b.h - 1)
            end
            box(t) box(v)
            local gx0, gx1 = t.x + 8, t.x + t.w - 8
            local mid = math.floor((gx0 + gx1) / 2)
            local gy = math.floor(t.y + t.h / 2) - 1
            local kx = math.floor(gx0 + (((d or 0) + MOVE_MAX) / (2 * MOVE_MAX)) * (gx1 - gx0) + 0.5)
            local accent = d and C.select or C.muted
            love.graphics.setColor(0.28, 0.28, 0.34, 1)
            love.graphics.rectangle("fill", gx0, gy, gx1 - gx0, 3)
            love.graphics.rectangle("fill", mid - 1, t.y + 6, 2, t.h - 12)          -- the 0 tick
            love.graphics.setColor(accent[1], accent[2], accent[3], 1)
            love.graphics.rectangle("fill", math.min(mid, kx), gy, math.abs(kx - mid), 3)
            love.graphics.rectangle("fill", kx - 4, t.y + 4, 8, t.h - 8)
            local label = d and ((d > 0 and "+" or "") .. d) or "0"
            theme.print(label, v.x + (v.w - font:getWidth(label)) / 2, v.y + (v.h - lh) / 2, d and C.value or C.muted)
        end

        for _, s in ipairs(p.sw) do
            if s.value == "rainbow" then
                local cols = { { 1, .2, .2 }, { 1, .8, .2 }, { .3, 1, .4 }, { .2, .7, 1 }, { .7, .3, 1 } }
                local sw = s.w / #cols
                for i, c in ipairs(cols) do
                    love.graphics.setColor(c[1], c[2], c[3])
                    love.graphics.rectangle("fill", math.floor(s.x + (i - 1) * sw), s.y, math.ceil(sw), s.h)
                end
            else
                local c = parseColor(s.value)
                love.graphics.setColor(c[1], c[2], c[3])
                love.graphics.rectangle("fill", s.x, s.y, s.w, s.h)
            end
            love.graphics.setColor(1, 1, 1, 0.5)
            love.graphics.setLineWidth(1)
            love.graphics.rectangle("line", s.x + 0.5, s.y + 0.5, s.w - 1, s.h - 1)
        end
        if not parseColor(buf.color) then
            theme.print("use #RRGGBB or rainbow", p.x + theme.PAD, p.errorY, C.error)
        elseif p.fill and field == "fill" and buf.fill ~= "" and buf.fill:lower() ~= "default"
            and not buf.fill:match("^#?%x%x%x%x%x%x$") then
            theme.print("FILL: use #RRGGBB or default", p.x + theme.PAD, p.errorY, C.error)
        elseif buf.text:find("{", 1, true) and buf.text:find("}", 1, true) then
            theme.print("{module.field} stays live in the game", p.x + theme.PAD, p.errorY, C.muted)
        elseif fonts.uniform() then
            theme.print("ALL FONTS is on (" .. fonts.uniform() .. "): Shift+F until off to see per-element fonts",
                p.x + theme.PAD, p.errorY, C.muted)
        end
    end

    love.graphics.pop()
end

-- Exposed for tests.
editor._parseColor, editor._toHex, editor._targetsOf = parseColor, toHex, targetsOf
function editor._selection() return sel, field, buf end
function editor._reset() active, sel, edits = false, nil, nil end

return editor
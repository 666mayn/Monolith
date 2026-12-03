-- Run from the Monolith folder:  texlua tests/test_ui_pages.lua   (or luajit)
local calls = {}
local function rec(n) return function(...) calls[#calls+1] = { n, ... } end end
local font = { getHeight=function() return 16 end, getWidth=function(_, s) return #tostring(s or "")*8 end }
love = { graphics = setmetatable({ setColor=rec("setColor"), rectangle=rec("rectangle"), polygon=rec("polygon"), printf=rec("printf") },
           { __index = function() return function() return 0 end end }),
         timer = { getTime = function() return 1.5 end }, filesystem = setmetatable({}, { __index = function() return function() end end }) }
package.path = "./?.lua;./?/init.lua;" .. package.path
package.preload["ultimate_ui.fonts"]=function() return {get=function() return font end,textY=function() return 0 end} end
package.preload["ultimate_ui.src.fonts"]=package.preload["ultimate_ui.fonts"]
package.preload["ultimate_ui.ui.background"]=function() return {shared=function() end,draw=function() end} end
package.preload["ultimate_ui.ui_state"]=function() return {getState=function() return {pulseTime=0} end} end
package.preload["ultimate_ui.src.ui_state"]=package.preload["ultimate_ui.ui_state"]
package.preload["ultimate_ui.ui.page_texts"]=function() return { overrideMenu = { ["rows#go"] = { shape = "none", fill = { 1, 0, 0 }, shapeAlpha = 0.5 } } } end
local widgets = require("ultimate_ui.ui.widgets")
local fails = 0
local function check(n, c) print(c and "ok  " or "FAIL", n) if not c then fails = fails + 1 end end

-- hand-coded page picks up shape/fill/alpha from page_texts.lua
local page = widgets.textPage{ id = "overrideMenu", labels = { { id = "title", text = "T", fontSize = 30 } } }
local it = page.item("go", "GO")
check("page_texts shape", it.shape == "none")
check("page_texts fill", type(it.fill) == "table" and it.fill[1] == 1)
check("page_texts alpha", it.shapeAlpha == 0.5)
check("defaults remembered for export diff", widgets.defaults[it].shape == nil and widgets.defaults[it].fill == nil)

-- widget stack: item beats stack, stack applies to every item
local def = { id = "stackMenu", static = true, widgets = { { id = "buttons", type = "stack", size = { 400, 60 }, spacing = 20, shape = "triangle", shapeAlpha = 0.7,
    items = { { text = "A", action = "a" }, { text = "B", action = "b", shape = "none", fill = { 0, 1, 0 } } } } } }
local items, rows = widgets.layout(def, 1920, 1080, 1)
check("stack shape inherited", rows[1].shape == "triangle" and rows[1].shapeAlpha == 0.7)
check("item beats stack", rows[2].shape == "none" and rows[2].fill[2] == 1)

-- full draw: triangle for A, nothing idle for B
calls = {}
widgets.draw(def, 1920, 1080, nil, nil, nil, 1)
local poly, rect = 0, 0
for _, c in ipairs(calls) do if c[1] == "polygon" then poly = poly + 1 elseif c[1] == "rectangle" then rect = rect + 1 end end
check("draw: triangle button drew polygons (fill+line)", poly == 2)
check("draw: shape none drew no box", rect == 0)
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))

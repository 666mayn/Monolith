-- Run from the Monolith folder:  texlua tests/test_ui_editor.lua   (or luajit)
local files = {}
local font = { getHeight=function() return 16 end, getWidth=function(_, s) return #tostring(s or "")*8 end, getAscent=function() return 12 end,
               getBaseline=function() return 12 end, getDescent=function() return 4 end }
local gstub = {}
setmetatable(gstub, { __index = function(_, k)
    if k == "newFont" or k == "getFont" then return function() return font end end
    if k == "getWidth" then return function() return 1920 end end
    if k == "getHeight" then return function() return 1080 end end
    return function() end end })
local keys, mouse = {}, { down = false, x = 0, y = 0 }
love = { graphics = gstub,
  timer = { getTime = function() return 100 end },
  keyboard = { isDown = function(...) for _, k in ipairs({...}) do if keys[k] then return true end end return false end },
  mouse = { isDown = function() return mouse.down end, getPosition = function() return mouse.x, mouse.y end },
  system = {},
  filesystem = { getInfo = function(p) return files[p] and {} or nil end,
                 write = function(p, d) files[p] = d return true end,
                 load = function(p) return files[p] and load(files[p]) or nil end,
                 getDirectoryItems = function() return {} end, read = function(p) return files[p] end } }
utf8 = utf8 or require("tests.utf8_shim")   -- stock luajit has no utf8; LOVE (and Lua 5.3+) do
package.loaded.utf8 = package.loaded.utf8 or utf8                      -- so a code-under-test `require("utf8")` finds it too
package.path = "./?.lua;./?/init.lua;" .. package.path
package.preload["ultimate_ui.fonts"]=function() return {new=function() return font end,get=function() return font end,textY=function() return 0 end,uniform=function() return false end,setUniform=function() end,list=function() return {} end,names=function() return {} end} end
package.preload["ultimate_ui.src.fonts"]=package.preload["ultimate_ui.fonts"]
package.preload["ultimate_ui.menu_input"]=function() return {getCurrentScreenName=function() return nil end} end
package.preload["ultimate_ui.src.menu_input"]=package.preload["ultimate_ui.menu_input"]
package.preload["ultimate_ui.ui_state"]=function() return {getState=function() return {pulseTime=0} end} end
package.preload["ultimate_ui.src.ui_state"]=package.preload["ultimate_ui.ui_state"]
package.preload["ultimate_ui.ui.background"]=function() return {shared=function() end,list=function() return {} end,setShared=function() end,draw=function() end} end
local ok, editor = pcall(require, "ultimate_ui.sandbox.editor")
if not ok then print("LOAD FAIL", editor) os.exit(1) end
local widgets = require("ultimate_ui.ui.widgets")
local helpers = require("ultimate_ui.ui.helpers")
local fails = 0
local function check(n, c, extra) print(c and "ok  " or "FAIL", n, c and "" or tostring(extra)) if not c then fails = fails + 1 end end

local page = widgets.textPage{ id = "testMenu", file = "ui/test_menu.lua",
    labels = { { id = "title", text = "T", fontSize = 30 } } }
local row = page.item("play", "PLAY")
local function report()
    page.report({ { kind="label", id="title", text="T", fontSize=30, x=0, y=10, w=1920, h=30 },
                  { kind="button", id="rows", key="play", index=1, text="PLAY", x=700, y=300, w=400, h=60 } }, 1920, 1080, 1)
end
report()
editor.toggle()
-- click on the button to select it
editor.mousepressed(900, 330, 1)
local sel, field, buf = editor._selection()
check("button selected", sel ~= nil and sel.target == row)
check("a fresh editor has no edits (the tutorial may play)", editor.hasEdits() == false)
check("fill buffer starts as default", buf.fill == "default")

-- TAB walks text,color,font,radius,shape,fill,alpha,move,text
local seen = {}
for i = 1, 9 do editor.keypressed("tab") local _, f = editor._selection() seen[#seen+1] = f end
check("tab order", table.concat(seen, ",") == "color,font,radius,shape,fill,alpha,move,text,color", table.concat(seen, ","))

-- SHAPE via keyboard: go to shape field
local function goto_(name) for i = 1, 12 do local _, f = editor._selection() if f == name then return end editor.keypressed("tab") end end
goto_("shape")
editor.keypressed("right"); check("shape -> triangle", row.shape == "triangle", row.shape)
editor.keypressed("right"); check("shape -> none", row.shape == "none", row.shape)
editor.keypressed("right"); check("shape wraps to round = default(nil)", row.shape == nil, row.shape)
editor.keypressed("left");  check("shape left wraps to none", row.shape == "none", row.shape)
editor.keypressed("backspace"); check("backspace resets shape", row.shape == nil)

-- FILL via typing
goto_("fill")
for c in ("#FF0000"):gmatch(".") do editor.textinput(c) end
check("fill typed", row.fill and row.fill[1] == 1 and row.fill[2] == 0, row.fill and row.fill[1])
check("a recorded edit means the defaults are edited", editor.hasEdits() == true)
editor.keypressed("backspace"); check("half-typed fill keeps previous valid", row.fill ~= nil)
editor.textinput("0")
check("fill valid again", row.fill and row.fill[1] == 1)
-- clear fill
for i = 1, 12 do editor.keypressed("backspace") end
check("empty fill -> default", row.fill == nil)

-- ALPHA
goto_("alpha")
editor.keypressed("left"); check("alpha -5%", math.abs((row.shapeAlpha or 1) - 0.95) < 1e-9, row.shapeAlpha)
love.keyboard.isDown = function(k) return k == "lshift" end
editor.keypressed("left"); check("shift-left -25%", math.abs(row.shapeAlpha - 0.70) < 1e-9, row.shapeAlpha)
love.keyboard.isDown = function() return false end
for i = 1, 30 do editor.keypressed("left") end
check("alpha floors at 0", row.shapeAlpha == 0, row.shapeAlpha)
for i = 1, 30 do editor.keypressed("right") end
check("alpha at 100% is stored as default", row.shapeAlpha == nil, row.shapeAlpha)

-- ROUND slider (the edge editor) still works, independent of the new fields
goto_("radius")
editor.keypressed("right"); check("round + 1", row.radius == 13, row.radius)
editor.keypressed("backspace"); check("round back to default", row.radius == nil)

-- everything together persists + survives export data path
row.shape, row.fill, row.shapeAlpha, row.radius = nil, nil, nil, nil
goto_("shape"); editor.keypressed("right")
goto_("fill"); for c in ("2EC4FF"):gmatch(".") do editor.textinput(c) end
goto_("alpha"); for i = 1, 8 do editor.keypressed("left") end
goto_("radius"); for i = 1, 5 do editor.keypressed("right") end
local saved = files["ultimate_ui_sandbox_edits.txt"]
check("edits file written", saved ~= nil)
local e = load(saved)().testMenu["rows#play"]
check("saved shape", e.shape == "triangle", e.shape)
check("saved fill", type(e.fill) == "table" and math.abs(e.fill[3] - 1) < 1e-9)
check("saved alpha", math.abs(e.shapeAlpha - 0.6) < 1e-9, e.shapeAlpha)
check("saved radius", e.radius == 17, e.radius)

-- Delete resets ALL of it
editor.keypressed("delete")
check("reset clears shape/fill/alpha/radius", row.shape == nil and row.fill == nil and row.shapeAlpha == nil and row.radius == nil)
check("reset clears saved edit", (load(files["ultimate_ui_sandbox_edits.txt"])().testMenu or {})["rows#play"] == nil)

-- Reload path: saved edit is re-applied to a fresh page (restart)
goto_("shape"); 
editor._reset()
files["ultimate_ui_sandbox_edits.txt"] = saved
local page2 = widgets.textPage{ id = "testMenu", file = "ui/test_menu.lua", labels = { { id = "title", text = "T", fontSize = 30 } } }
local row2 = page2.item("play", "PLAY")
editor.seen(page2.label and widgets.screens[#widgets.screens] or nil)
check("edits re-applied on restart: shape", row2.shape == "triangle", row2.shape)
check("edits re-applied on restart: fill", type(row2.fill) == "table")
check("edits re-applied on restart: alpha", row2.shapeAlpha and math.abs(row2.shapeAlpha - 0.6) < 1e-9)

-- drawing the editor panel doesn't crash with the new rows
editor.toggle(); report(); editor.mousepressed(900, 330, 1)
local okd, err = pcall(editor.draw)
check("editor panel draws", okd, err)

-- export: widgets screens carry the new item fields through the serializer, in a readable order
local serialize = require("ultimate_ui.sandbox.serialize")
local out = serialize.serialize({ text = "PLAY", action = "play", shape = "triangle", fill = { 0.18, 0.77, 1 }, shapeAlpha = 0.6, radius = 17, color = { 1, 1, 1 } })
print(out)
local back = load("return " .. out)()
check("serialize round-trips shape/fill/alpha", back.shape == "triangle" and back.fill[3] == 1 and back.shapeAlpha == 0.6 and back.radius == 17)
check("shape written before color", out:find("shape") < out:find("color"))

print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))

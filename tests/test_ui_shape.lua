-- Run from the Monolith folder:  texlua tests/test_ui_shape.lua   (or luajit)
local calls = {}
local function rec(name) return function(...) calls[#calls+1] = { name, ... } end end
love = { graphics = setmetatable({ setColor = rec("setColor"), rectangle = rec("rectangle"), polygon = rec("polygon") },
           { __index = function() return function() return 0 end end }),
         timer = { getTime = function() return 1.5 end }, filesystem = setmetatable({}, { __index = function() return function() return nil end end }) }
package.path = "./?.lua;./?/init.lua;" .. package.path
package.preload["ultimate_ui.fonts"]=function() return {get=function() end,textY=function() return 0 end} end
package.preload["ultimate_ui.src.fonts"]=package.preload["ultimate_ui.fonts"]
package.preload["ultimate_ui.ui.background"]=function() return {} end
local helpers = require("ultimate_ui.ui.helpers")
local fails = 0
local function ok(n, c) print(c and "ok  " or "FAIL", n) if not c then fails = fails + 1 end end
local function run(hl, style, cap) calls = {} helpers.drawButtonBox(10, 10, 400, 60, hl, 1, 1, nil, style, cap) return calls end
local function colors() local t = {} for _, c in ipairs(calls) do if c[1]=="setColor" then t[#t+1]=c end end return t end
local function has(n) for _, c in ipairs(calls) do if c[1]==n then return true end end return false end

-- default round: identical colors to the original template (50 grey fill / 100 outline; 80 / white on hover)
run(false, nil); local c = colors()
ok("default fill 50", math.abs(c[1][2]-50/255)<1e-9 and c[1][5]==1)
ok("default outline 100", math.abs(c[2][2]-100/255)<1e-9)
ok("default uses rectangle", has("rectangle") and not has("polygon"))
run(true, nil); c = colors()
ok("hover fill 80", math.abs(c[1][2]-80/255)<1e-9); ok("hover outline white", c[2][2]==1)
-- shapes
run(false, { shape="triangle" }); ok("triangle uses polygon", has("polygon") and not has("rectangle"))
run(false, { shape="none" }); ok("none draws nothing idle", #calls == 0)
run(true,  { shape="none" }); ok("none underlines on hover", has("rectangle") and not has("polygon"))
-- fill
run(false, { fill={1,0,0} }); c = colors()
ok("custom fill used", c[1][2]==1 and c[1][3]==0)
ok("custom outline is lighter than fill", c[2][3] > 0)
-- alpha
run(false, { shapeAlpha=0.4 }); c = colors()
ok("shapeAlpha scales fill+outline", math.abs(c[1][5]-0.4)<1e-9 and math.abs(c[2][5]-0.4)<1e-9)
run(false, { shapeAlpha=0.5 }); calls = {}; helpers.drawButtonBox(0,0,400,60,false,1,0.5,nil,{shapeAlpha=0.5}); c = colors()
ok("alpha multiplies pop-in alpha", math.abs(c[1][5]-0.25)<1e-9)
run(false, { shape="triangle", fill={0,1,0}, shapeAlpha=0.3 }); ok("all three together", has("polygon"))
-- capturing amber
run(false, nil, true); c = colors(); ok("capturing amber", math.abs(c[1][2]-90/255)<1e-9)
-- bad values don't crash
run(false, { shape="bogus", fill="x", shapeAlpha="y" }); ok("bad style falls back to round", has("rectangle"))
print(fails == 0 and "ALL PASS" or (fails .. " FAILED"))

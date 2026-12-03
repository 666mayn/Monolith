-- tests/test_audit_fixes.lua : regression tests for the audit patches (map file guards, launcher, module names).
-- Run from the project root:   texlua tests/test_audit_fixes.lua     (or luajit / lua)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function ok(name, cond)
  if cond then passed = passed + 1 else failed = failed + 1; print("FAIL  " .. name) end
end

local Map = require("map2d.map")
local function mapText(body) return 'return {format="g3d-mapedit", version=1, ' .. body .. '}' end

-- N5: bytecode / size / runaway loop
local f = load and load("return 1")
ok("bytecode refused", select(2, Map.deserialize("\27Lua....")) ~= nil and Map.deserialize("\27Lua....") == nil)
ok("oversize refused", Map.deserialize(string.rep(" ", Map.MAX_FILE_BYTES + 1)) == nil)
local m, err = Map.deserialize("while true do end")
ok("infinite loop stops", m == nil and tostring(err):find("too long", 1, true) ~= nil or (debug == nil))
ok("normal map still loads", Map.deserialize(mapText("chunks={}, entities={}")) ~= nil)

-- N4: non-finite entity numbers
local m2 = Map.deserialize(mapText('entities={{type="a", x=1e999, y=-1e999, z=5, yaw=0/0, props={p=1e999, q=2}}}'))
local e = m2 and m2.entities[1]
ok("inf x -> finite", e and e.x < Map.LIMIT and e.x > -Map.LIMIT)
ok("nan yaw -> 0", e and e.yaw == 0)
ok("inf prop dropped", e and e.props.p == nil and e.props.q == 2)
m2:setEntityField(e, "x", math.huge); ok("setEntityField rejects inf", e.x < Map.LIMIT)
m2:setEntityField(e, "z", 1e9); ok("setEntityField clamps z", e.z < Map.LIMIT)
m2:setEntityProp(e, "q", 0/0); ok("setEntityProp rejects nan", e.props.q == 2)

-- N6: chunk data
ok("chunk cx out of range", Map.deserialize(mapText("chunks={{600,0,0,{1,1}}}")) == nil)
ok("chunk fractional cx", Map.deserialize(mapText("chunks={{0.5,0,0,{1,1}}}")) == nil)
ok("negative run length", Map.deserialize(mapText("chunks={{0,0,0,{-5,1}}}")) == nil)
ok("valid chunk loads", (Map.deserialize(mapText("chunks={{0,0,0,{3,1}}}")) or {count=0}).count == 3)

-- launcher: PowerShell script must forward $hot to the .bat
local src = io.open("suite/runner.lua"):read("*a")
ok("ps1 forwards $hot", src:find('"`"$hot`""', 1, true) ~= nil)

-- N1: no flat ultimate_ui module names left outside src/
local flat = { "ui_state", "texture_filter_manager", "crt_manager", "loading_screen", "intro_sequence", "debuglog",
  "ui_sounds", "other_settings", "keybinds", "controller", "input", "menu_input", "fonts", "audio", "checks" }
local function scan(path)
  local h = io.open(path); if not h then return end
  local text = h:read("*a"); h:close()
  for _, n in ipairs(flat) do
    ok(path .. " uses src." .. n, not text:find('ROOT .. "." .. n .. \'"\'', 1, true) and not text:find('ROOT .. "%.' .. n .. '"'))
  end
end
for _, p in ipairs{ "ultimate_ui/ui/background.lua", "ultimate_ui/ui/controller_menu.lua", "ultimate_ui/ui/helpers.lua",
  "ultimate_ui/ui/hud.lua", "ultimate_ui/ui/keyboard_menu.lua", "ultimate_ui/ui/loading_screen.lua",
  "ultimate_ui/ui/other_settings_menu.lua", "ultimate_ui/ui/settings_menu.lua", "ultimate_ui/ui/widgets.lua" } do scan(p) end
local init = io.open("ultimate_ui/init.lua"):read("*a")
ok("init MODULES points at src", init:find('"src.ui_state"', 1, true) and init:find('MODULES[mod] = "src." .. mod', 1, true))

print(("audit fixes: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

-- tests/test_ui_tutorial.lua : the UI editor's 3-page first-steps tutorial (ultimate_ui/sandbox/tutorial.lua).
-- No LOVE needed.   texlua tests/test_ui_tutorial.lua   (from the Monolith folder)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local drawn = {}
local font = {
  getHeight = function() return 16 end,
  getWidth = function(_, s) return #tostring(s) * 8 end,
  getWrap = function(_, s, w)
    local n, lines = math.max(1, math.ceil(#s * 8 / w)), {}
    for i = 1, n do lines[i] = "x" end
    return w, lines
  end,
}
local g = setmetatable({}, { __index = function(_, k)
  return function(...) if k == "print" or k == "printf" then drawn[#drawn + 1] = (...) end end
end })
g.getDimensions = function() return 1280, 720 end
love = { graphics = g, mouse = { getPosition = function() return 0, 0 end } }
package.preload["ultimate_ui.sandbox.theme"] = function() return { font = function() return font end } end
package.preload["ultimate_ui.sandbox.overlay"] = function() return { cleanState = function() end } end

local tutorial = require("ultimate_ui.sandbox.tutorial")
local function drawText() local t = table.concat(drawn, "\n"); drawn = {}; return t end
local function click(x, y, b) return tutorial.mousepressed(x, y, b or 1) end
local function center(r) return r[1] + r[3] / 2, r[2] + r[4] / 2 end

-- ---- the wording (Fix 7)
eq("three pages", #tutorial.PAGES, 3)
ok("page 1: F1, F11 and F8 hot reload", tutorial.PAGES[1]:find("F1", 1, true) and tutorial.PAGES[1]:find("F11", 1, true) and tutorial.PAGES[1]:find("F8", 1, true) and tutorial.PAGES[1]:find("Hot Reload", 1, true))
ok("page 2: CTRL-E and CTRL-SHIFT-E", tutorial.PAGES[2]:find("CTRL-E", 1, true) and tutorial.PAGES[2]:find("CTRL-SHIFT-E", 1, true))
ok("page 3: support files + README.md", tutorial.PAGES[3]:find("PRE-WIRED", 1, true) and tutorial.PAGES[3]:find("README", 1, true))

-- ---- plays on unedited defaults, BACK / NEXT
local state, on, edited, dismissed = { dismissed = false, page = 1 }, true, false, 0
local function setup()
  tutorial.configure{ state = state, enabled = function() return on end, hasEdits = function() return edited end,
    onDismiss = function() dismissed = dismissed + 1 end }
  tutorial.start()
end
local function show() drawText(); tutorial.draw(); return tutorial._rects() end
setup()
ok("visible on unedited defaults", tutorial.visible())
local r = show()
local t
tutorial.draw(); t = drawText()
ok("page 1 text is drawn", t:find("Open The Widget Menu", 1, true))
ok("... with the title and page count", t:find("UI EDITOR TIPS", 1, true) and t:find("1 / 3", 1, true))
r = tutorial._rects()
ok("page 1: NEXT and GOT IT, no BACK", r.next and r.gotit and not r.back)
eq("a click outside the card is not swallowed", click(r.card[1] + r.card[3] + 40, r.card[2] + r.card[4] + 40), false)
eq("a click on empty card is swallowed", click(r.card[1] + 6, r.card[2] + 6), true)
eq("... and changes nothing", tutorial.page(), 1)
do local x, y = center(r.next); eq("a right click on NEXT is swallowed", click(x, y, 2), true) end
eq("... but does not turn the page", tutorial.page(), 1)
do local x, y = center(r.next); eq("NEXT click is swallowed", click(x, y), true) end
eq("NEXT goes to page 2", tutorial.page(), 2)

r = show()
ok("page 2: BACK, NEXT and GOT IT", r.back and r.next and r.gotit)
tutorial.draw(); t = drawText()
ok("page 2 text is drawn", t:find("CTRL-SHIFT-E", 1, true) and t:find("2 / 3", 1, true))
do local x, y = center(r.next); click(x, y) end
eq("NEXT goes to page 3", tutorial.page(), 3)
r = show()
ok("page 3 (last): BACK and GOT IT, no NEXT", r.back and r.gotit and not r.next)
tutorial.draw(); t = drawText()
ok("page 3 text is drawn", t:find("README", 1, true) and t:find("3 / 3", 1, true))
do local x, y = center(r.back); click(x, y) end
eq("BACK goes to page 2", tutorial.page(), 2)

-- ---- the page survives a preview restart (the state table belongs to the host)
setup()
eq("a restart keeps the page", tutorial.page(), 2)
ok("... and still shows", tutorial.visible())

-- ---- Options > Hints is the master switch, checked live
on = false
eq("Hints Off: not visible", tutorial.visible(), false)
drawText(); tutorial.draw()
eq("Hints Off: nothing drawn", drawText(), "")
eq("Hints Off: clicks go through", click(20, 60), false)
on = true
ok("Hints On again: visible again", tutorial.visible())

-- ---- GOT IT: gone for the session, on any page
r = show()
do local x, y = center(r.gotit); eq("GOT IT click is swallowed", click(x, y), true) end
eq("GOT IT hides the tutorial", tutorial.visible(), false)
eq("... and tells the host once", dismissed, 1)
eq("... and marks the shared state", state.dismissed, true)
drawText(); tutorial.draw()
eq("... nothing is drawn", drawText(), "")
eq("... clicks go through", click(20, 60), false)
setup()
eq("a restart does not bring it back", tutorial.visible(), false)
state.dismissed, state.page = false, 1                  -- what Options > Hints > On does (glue.setHints)
ok("resetting the state shows it again from page 1", tutorial.visible() and tutorial.page() == 1)

-- ---- only plays on UNEDITED defaults (decided when the preview starts)
edited = true; setup()
eq("edited defaults: never plays", tutorial.visible(), false)
drawText(); tutorial.draw()
eq("... nothing drawn", drawText(), "")
edited = false
eq("... still off until the next start", tutorial.visible(), false)
setup()
ok("... unedited at the next start: plays", tutorial.visible())

-- ---- a broken host callback never takes the editor down
tutorial.configure{ state = state, enabled = function() error("boom") end, hasEdits = function() error("boom") end }
tutorial.start()
eq("a failing enabled()/hasEdits() hides it instead of throwing", tutorial.visible(), false)

-- ---- standalone sandbox (no host): on by default
tutorial.configure()
tutorial.start()
ok("standalone: plays by default", tutorial.visible())

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

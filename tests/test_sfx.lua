-- tests/test_sfx.lua : suite/sfx.lua against a mock love.audio.  texlua tests/test_sfx.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(name, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL %s: got %s want %s"):format(name, tostring(got), tostring(want))) end
end

local played, loaded, pitches = {}, {}, {}
local present = {}
for _, f in ipairs{ "typing_clicks", "backspacing_clicks_popout", "filesave", "delete_close_error", "hintdismiss_popoutrehome", "syntax_error_save" } do
  present["assets/" .. f .. ".ogg"] = true
end
local function mkSource(path)
  local s = { path = path }
  function s:clone() return mkSource(path) end
  function s:stop() end
  function s:setVolume() end
  function s:setPitch(p) pitches[path] = p end
  function s:play() played[#played + 1] = path end
  return s
end
love = {
  filesystem = { getInfo = function(p) return present[p] and { type = "file" } or nil end },
  audio = { newSource = function(p) loaded[#loaded + 1] = p; return mkSource(p) end },
}
local sfx = require("suite.sfx")

sfx.play("typing"); sfx.play("backspace"); sfx.play("save"); sfx.play("delete"); sfx.play("hint"); sfx.play("syntax"); sfx.play("popout"); sfx.play("popoutrehome")
eq("eight sounds played", #played, 8)
eq("typing file", played[1], "assets/typing_clicks.ogg")
eq("backspace file", played[2], "assets/backspacing_clicks_popout.ogg")
eq("save file", played[3], "assets/filesave.ogg")
eq("delete file", played[4], "assets/delete_close_error.ogg")
eq("hint file", played[5], "assets/hintdismiss_popoutrehome.ogg")
eq("syntax file", played[6], "assets/syntax_error_save.ogg")
eq("popout file", played[7], "assets/backspacing_clicks_popout.ogg")
eq("popoutrehome file", played[8], "assets/hintdismiss_popoutrehome.ogg")
eq("default typing pitch (mechanical)", pitches["assets/typing_clicks.ogg"], 2.00)
eq("save pitch default", pitches["assets/filesave.ogg"], 1)

sfx.setTypingMode("industrial"); sfx.play("typing")
eq("industrial typing pitch", pitches["assets/typing_clicks.ogg"], 1.00)
sfx.setTypingMode("typewriter"); sfx.play("typing")
eq("typewriter typing pitch", pitches["assets/typing_clicks.ogg"], 0.65)
sfx.setTypingMode("mechanical")
sfx.play("typing")
eq("loaded once, reused", #loaded, 8)

-- unknown name / disabled
played = {}
sfx.play("nope"); eq("unknown name is silent", #played, 0)
sfx.enabled = false; sfx.play("save"); eq("disabled is silent", #played, 0)
sfx.enabled = true

-- toast wrapper: error plays, others do not, quiet suppresses, other fields pass through
local toasts = {}
local shell = { toast = function(t, s, k) toasts[#toasts + 1] = k or "info" end, answer = 42 }
local w = sfx.wrap(shell)
played = {}
w.toast("a", 1, "ok"); eq("ok toast silent", #played, 0)
w.toast("b", 1, "error"); eq("error toast plays", played[1], "assets/delete_close_error.ogg")
w.toast("c", 1, "error", true); eq("quiet error silent", #played, 1)
eq("toast forwarded", #toasts, 3)
eq("fields pass through", w.answer, 42)

-- missing files / no audio: never raises
present = {}
package.loaded["suite.sfx"] = nil
sfx = require("suite.sfx")
local ok = pcall(sfx.play, "typing"); eq("missing file is safe", ok, true)
love = {}
package.loaded["suite.sfx"] = nil
sfx = require("suite.sfx")
ok = pcall(sfx.play, "save"); eq("no audio module is safe", ok, true)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

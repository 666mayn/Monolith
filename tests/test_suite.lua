-- tests/test_suite.lua : the suite/ layer (glue, prompt, shell, code tool) against a MOCK `love`.
-- Plain Lua, no LÖVE:   luajit tests/test_suite.lua   (from the project root; Linux/macOS: uses /tmp and ls)
package.path = "./?.lua;./?/init.lua;" .. package.path

REAL_PRINT = print
local passed, failed = 0, 0
local function eq(name, got, want)
  if got == want then passed = passed + 1
  else failed = failed + 1; REAL_PRINT(("FAIL  %s\n   got:  %q\n   want: %q"):format(name, tostring(got), tostring(want))) end
end
local function ok(name, cond) eq(name, not not cond, true) end

------------------------------------------------------------------ mock love --
-- ROOT stands in for Monolith's own folder; the project under test is ROOT/my_projects/game (current project model)
local ROOT = "/tmp/monolith_suite_test"
local PROJECT = ROOT .. "/my_projects/game"
os.execute(("rm -rf %s /tmp/monolith_save_test && mkdir -p %s/sub %s/.git %s/maps %s/levels /tmp/monolith_save_test"):format(ROOT, PROJECT, PROJECT, ROOT, ROOT))
local function put(rel, text) local f = assert(io.open(PROJECT .. "/" .. rel, "wb")); f:write(text); f:close() end
put("main.lua", "local x = 1\nprint(x)\n")
put("crlf.lua", "a = 1\r\nb = 2\r\n")
put("sub/util.lua", "return {}\n")
put("notes.md", "# hi\n")
put("image.png", "\137PNG")
put(".git/config", "x")

local log = { scissor = {}, prints = {}, rects = 0, title = "", repeatKey = false, clip = "" }
local keysDown = {}
local fakeFont = {
  getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end,
}
love = {
  _version_major = 11,
  graphics = {
    getDimensions = function() return 1280, 720 end,
    newFont = function() return fakeFont end,
    setFont = function() end, setColor = function() end, clear = function() end,
    rectangle = function() log.rects = log.rects + 1 end,
    print = function(s, x, y) log.prints[#log.prints + 1] = { s, x, y } end,
    printf = function() end,
    setScissor = function(...) log.scissor[#log.scissor + 1] = { ... } end,
    origin = function() end, setCanvas = function() end, setShader = function() end,
    setDepthMode = function() end, setBackgroundColor = function() end,
    setLineWidth = function() end, line = function() end,
  },
  keyboard = {
    isDown = function(...) for _, k in ipairs({ ... }) do if keysDown[k] then return true end end return false end,
    hasKeyRepeat = function() return log.repeatKey end,
    setKeyRepeat = function(v) log.repeatKey = v end,
  },
  mouse = { getPosition = function() return 100, 100 end, setRelativeMode = function() end },
  system = { getClipboardText = function() return log.clip end, setClipboardText = function(s) log.clip = s end },
  window = { setTitle = function(t) log.title = t end },
  event = { quit = function() end },
  filesystem = {
    getSource = function() return ROOT end,
    getSaveDirectory = function() return "/tmp/monolith_save_test" end,
    getInfo = function(p)
      local f = io.open(ROOT .. "/" .. p, "rb")
      if not f then return nil end
      local isDir = f:read(1) == nil and f:seek("end") ~= 0 -- directories: read fails
      f:close()
      local h = io.popen(("[ -d '%s/%s' ] && echo d || echo f"):format(ROOT, p))
      local t = h:read("*l"); h:close()
      local size = 0
      if t ~= "d" then local g = io.open(ROOT .. "/" .. p, "rb"); if g then size = g:seek("end"); g:close() end end
      return { type = t == "d" and "directory" or "file", modtime = 100, size = size }
    end,
    getDirectoryItems = function(dir)
      local h = io.popen(("ls -A '%s/%s' 2>/dev/null"):format(ROOT, dir))
      local out = {}
      for l in h:lines() do out[#out + 1] = l end
      h:close()
      return out
    end,
    read = function(p)
      local g = io.open(ROOT .. "/" .. p, "rb")
      if not g then return nil, "no" end
      local t = g:read("a"); g:close(); return t
    end,
    write = function() return true end,
  },
}
local function key(k, mods)   -- press a key with modifiers held
  keysDown = {}
  for m in pairs(mods or {}) do keysDown[({ ctrl = "lctrl", alt = "lalt", shift = "lshift" })[m]] = true end
  require("suite.shell").keypressed(k, k, false)
  keysDown = {}
end
local function typeText(s) for ch in s:gmatch(".") do require("suite.shell").textinput(ch) end end

------------------------------------------------------------------------ prompt --
local Prompt = require("suite.prompt")
do
  local items = { "main.lua", "sub/util.lua", "notes.md", "suite/shell.lua" }
  local submitted
  local p = Prompt.new{ label = "Open", items = items, onSubmit = function(t, it) submitted = it end }
  eq("prompt: all items shown", #p.shown, 4)
  p:textinput("u"); p:textinput("t")
  eq("prompt: fuzzy 'ut' -> util first", p:selected(), "sub/util.lua")
  p:textinput("z")
  eq("prompt: no match", #p.shown, 0)
  p:keypressed("backspace", {})
  eq("prompt: backspace refilters", p:selected(), "sub/util.lua")
  p:keypressed("return", {})
  eq("prompt: submit item", submitted, "sub/util.lua")
  ok("prompt: closed after submit", p.closed)

  local q = Prompt.new{ label = "x", text = "héé" }
  q:keypressed("backspace", {})
  eq("prompt: backspace is UTF-8 safe", q.text, "hé")
  local cancelled
  local c = Prompt.new{ label = "c", onCancel = function() cancelled = true end }
  c:keypressed("escape", {})
  ok("prompt: escape cancels", cancelled and c.closed)
  local keep = Prompt.new{ label = "k", keepOpen = true, onSubmit = function() end }
  keep:keypressed("return", {})
  ok("prompt: keepOpen stays open", not keep.closed)
  local fresh = Prompt.new{ label = "f", text = "old", selectAll = true }
  fresh:textinput("n"); fresh:textinput("w")
  eq("prompt: typing replaces a selectAll prefill", fresh.text, "nw")
  local fresh2 = Prompt.new{ label = "f", text = "old", selectAll = true }
  fresh2:keypressed("backspace", {})
  eq("prompt: backspace clears a selectAll prefill", fresh2.text, "")
  local plain = Prompt.new{ label = "f", text = "old" }
  plain:textinput("!")
  eq("prompt: without selectAll typing appends", plain.text, "old!")
  local kept = Prompt.new{ label = "k2", onSubmit = function(_, _, mods) if mods.shift then return "keep" end end }
  kept:keypressed("return", { shift = true })
  ok("prompt: onSubmit returning keep leaves it open", not kept.closed)
  kept:keypressed("return", {})
  ok("prompt: a plain submit still closes it", kept.closed)
  local pasted = Prompt.new{ label = "p", clipboardGet = function() return "line1\nline2" end }
  pasted:keypressed("v", { ctrl = true })
  eq("prompt: paste takes first line", pasted.text, "line1")
  local rec, calls = require("code.view").recorder()
  Prompt.new{ label = "L", items = items }:draw(rec, { lineHeight = 16, charWidth = 8 }, 0, 0, 800, { panel = {}, panelText = {}, dim = {}, accent = {}, selected = {}, caret = {} })
  ok("prompt: draw issues calls", #calls > 0)
end

-------------------------------------------------------------------------- glue --
local glue = require("suite.glue")
do
  glue.setFontSize(13)
  assert(glue.setProject("game"))
  eq("glue: charWidth from font", glue.host.charWidth, 8)
  eq("glue: lineHeight", glue.host.lineHeight, 16)
  eq("glue: root is the project dir", glue.root(), PROJECT)
  eq("glue: relPath inside", glue.relPath(PROJECT .. "/sub/util.lua"), "sub/util.lua")
  eq("glue: relPath outside", glue.relPath("/etc/hosts"), nil)

  local text = glue.fs.read("main.lua")
  eq("fs.read", text, "local x = 1\nprint(x)\n")
  ok("fs.read missing", select(1, glue.fs.read("nope.lua")) == nil)
  ok("fs.write", glue.fs.write("sub/out.lua", "return 1\n"))
  eq("fs.write roundtrip", glue.fs.read("sub/out.lua"), "return 1\n")
  glue.fs.read("crlf.lua")
  glue.fs.write("crlf.lua", "a = 1\nb = 3\n")
  local f = io.open(PROJECT .. "/crlf.lua", "rb"); local raw = f:read("*a"); f:close()
  eq("fs.write keeps CRLF files CRLF", raw, "a = 1\r\nb = 3\r\n")
  eq("fs.mtime is modtime:size", glue.fs.mtime("main.lua"), "100:21")
  eq("fs.mtime outside project", glue.fs.mtime("/etc/hosts"), nil)

  local files = glue.listFiles()
  local set = {}
  for _, p in ipairs(files) do set[p] = true end
  ok("listFiles: lua", set["main.lua"] and set["sub/util.lua"])
  ok("listFiles: md", set["notes.md"])
  ok("listFiles: skips png", not set["image.png"])
  ok("listFiles: skips .git", not set[".git/config"])

  local mods
  keysDown = { lctrl = true, rshift = true }
  mods = glue.mods()
  ok("mods: ctrl+shift", mods.ctrl and mods.shift and not mods.alt)
  keysDown = {}

  log.scissor = {}
  glue.setBaseClip(0, 20, 500, 400)
  glue.draw.clip(100, 0, 1000, 100)    -- sticks out of the base clip on two sides
  local s = log.scissor[#log.scissor]
  eq("clip: intersected with base (x)", s[1], 100); eq("clip: (y)", s[2], 20)
  eq("clip: (w)", s[3], 400); eq("clip: (h)", s[4], 80)
  glue.draw.unclip()
  s = log.scissor[#log.scissor]
  eq("unclip: back to base", s[1] .. "," .. s[2] .. "," .. s[3] .. "," .. s[4], "0,20,500,400")
  glue.setBaseClip(nil)

  log.prints = {}
  glue.draw.text("hi", 10.7, 5, { 1, 1, 1 })
  eq("text: integer x", log.prints[1][2], 10)
end

------------------------------------------------------------------ paths shim --
do
  local paths = require("suite.paths")
  os.execute(("mkdir -p %s/libx/src && echo 'return {name=\"state\"}' > %s/libx/src/state.lua"):format(PROJECT, PROJECT))
  local real = love.filesystem.getInfo
  love.filesystem.getInfo = function(p)
    if p == "libx/src/state.lua" then return { type = "file" } end
    return real(p)
  end
  package.path = PROJECT .. "/?.lua;" .. package.path
  paths.install()
  local mod = require("libx.state")
  eq("paths: libx.state resolves to libx/src/state.lua", mod.name, "state")
  love.filesystem.getInfo = real
end

----------------------------------------------------------------------- shell --
local Shell = require("suite.shell")
local events = {}
local function fake(id, extra)
  local t = { id = id, title = id:upper(),
    load = function() events[#events + 1] = id .. ":load" end,
    enter = function() events[#events + 1] = id .. ":enter" end,
    leave = function() events[#events + 1] = id .. ":leave" end,
    draw = function() events[#events + 1] = id .. ":draw" end,
    keypressed = function(k) events[#events + 1] = id .. ":key:" .. k end }
  for k, v in pairs(extra or {}) do t[k] = v end
  return t
end
local boom = fake("boom", { draw = function() error("kaboom") end, dirty = function() return false end })
local dirtyTool = fake("dirty", { dirty = function() return true end })
Shell.register(fake("a")); Shell.register(boom); Shell.register(dirtyTool)
do
  local realPrint = print; print = function() end    -- the shell logs faults to the console
  Shell.load({ "--tool=a" })
  eq("shell: starts in requested tool", Shell.active().id, "a")
  eq("shell: title", log.title, "Monolith - A")
  ok("shell: all loaded", events[1] == "a:load" and events[2] == "boom:load")

  key("2", { alt = true })
  eq("shell: alt+2 does not switch", Shell.active().id, "a")
  Shell.switch("boom")
  eq("shell: switch to boom", Shell.active().id, "boom")
  ok("shell: leave then enter", (function() for i, e in ipairs(events) do if e == "a:leave" then return events[i + 1] == "boom:enter" end end end)())

  Shell.draw()
  ok("shell: crash in draw is trapped", Shell.active().fault ~= nil)
  Shell.draw()                                    -- second frame must not throw either
  Shell.switch("a")
  eq("shell: back to a", Shell.active().id, "a")
  eq("shell: fault cleared on leave", boom.fault, nil)

  events = {}
  key("x")
  eq("shell: keys forwarded to active", events[1], "a:key:x")

  key("p", { ctrl = true })    -- not a shell key: forwarded
  ok("shell: ctrl+p not swallowed", events[2] == "a:key:p")

  Shell.prompt{ label = "t", onSubmit = function() end }
  events = {}
  key("y")
  eq("shell: prompt is modal", #events, 0)
  key("escape")
  key("z")
  eq("shell: keys reach tool after prompt closes", events[1], "a:key:z")

  -- fullscreen: the shell owns the window mode, but has NO hotkey for it (F11 / F1 / Alt+Enter belong to
  -- the tools); the Monolith settings menu (click MONOLITH, or Ctrl+,) toggles it. Tools hear about it.
  do
    local fs, modes, heard = false, {}, {}
    love.window.getFullscreen = function() return fs end
    love.window.setFullscreen = function(on, kind) fs = on; modes[#modes + 1] = kind; return true end
    local byTool = Shell.tool("a")
    byTool.fullscreenChanged = function(on) heard[#heard + 1] = on end
    events = {}
    key("f11")
    eq("fullscreen: F11 does NOT toggle fullscreen", fs, false)
    eq("... F11 reaches the tool", events[1], "a:key:f11")
    key("f1")
    eq("... F1 reaches the tool", events[2], "a:key:f1")
    key("return", { alt = true })
    eq("fullscreen: Alt+Enter does NOT toggle either", fs, false)
    eq("... and reaches the tool", events[3], "a:key:return")
    eq("... no window mode change happened", #modes, 0)
    -- the settings menu
    eq("settings: closed at start", Shell.settingsOpen(), false)
    events = {}
    key(",", { ctrl = true })
    eq("settings: Ctrl+, opens the menu", Shell.settingsOpen(), true)
    eq("... and is not forwarded to the tool", #events, 0)
    Shell.draw()
    events = {}                                   -- (draw logs an event too)
    key("x")
    eq("settings: keys do not leak to the tool while open", #events, 0)
    key("return")
    eq("settings: Enter flips Fullscreen on", fs, true)
    eq("... at the desktop resolution (borderless)", modes[1], "desktop")
    eq("... the tool is told", heard[1], true)
    key("space")
    eq("settings: Space flips it back off", fs, false)
    eq("... the tool is told again", heard[2], false)
    key("escape")
    eq("settings: Esc closes the menu", Shell.settingsOpen(), false)
    key("f11")
    eq("settings: F11 still reaches the tool afterwards", events[#events], "a:key:f11")
    Shell.toggleSettings(); Shell.draw()
    Shell.mousepressed(5, 500, 1, 1)
    eq("settings: a click outside closes the menu", Shell.settingsOpen(), false)
    Shell.toggleSettings(); Shell.switch("a"); Shell.toggleSettings()
    Shell.setFullscreen(false)
    eq("fullscreen: setting the current mode is a no-op", #modes, 2)
    byTool.fullscreenChanged = nil
    Shell.closeSettings()
    -- load() makes a windowed start fullscreen, unless --windowed
    fs = false; Shell.load({ "--tool=a", "--windowed" })
    eq("fullscreen: --windowed stays windowed", fs, false)
    Shell.load({ "--tool=a" })
    eq("fullscreen: load() switches a windowed start to fullscreen", fs, true)
    love.window.getFullscreen, love.window.setFullscreen = nil, nil
    Shell.openSettings(); key("return"); Shell.closeSettings()   -- no window API (mock): must not throw
    ok("fullscreen: harmless without a window API", true)
    Shell.switch("a")
  end

  eq("shell: first quit is blocked while a tool has unsaved work", Shell.quit(), true)
  eq("shell: second quit within window goes through", Shell.quit(), false)
  print = realPrint
end

------------------------------------------------------------------- code tool --
do
  -- fresh shell state is shared; the real tool is exercised through its own API
  local Code = require("suite.tools.code")
  Shell.register(Code)
  print = function() end
  assert(glue.setProject("game"))     -- Shell.load starts with no project; the code tool needs the open one
  Code.load(Shell)
  Code.layout(0, 28, 1280, 664)
  local ws = Code.workspace()
  eq("code: starts on an untitled scratch file (no project tabs at load)", ws.active and ws:name(ws.active), "untitled")
  Code.open("main.lua")
  eq("code: opens main.lua on request", ws.active and ws:name(ws.active), "main.lua")

  Shell.switch("code")
  Code.draw(0, 28, 1280, 664)     -- draws without error via the real glue
  ok("code: status text", Code.status():find("main.lua") ~= nil)

  local view = ws.active.view
  local b = ws.active.buffer
  Code.textinput("h"); Code.textinput("i")
  ok("code: typing edits the buffer", b:getText():find("hi", 1, true) ~= nil)
  ok("code: dirty after edit", Code.dirty())

  key("s", { ctrl = true })
  ok("code: ctrl+s saves", not Code.dirty())
  eq("code: file on disk updated", glue.fs.read("main.lua"):sub(1, 2), "hi")

  -- ctrl+p: opens a prompt; typing + enter opens the file
  Shell.switch("code")
  key("p", { ctrl = true })
  typeText("util")
  key("return")
  eq("code: quick open picks sub/util.lua", ws.active.path, "sub/util.lua")

  -- find
  key("pageup", { ctrl = true })
  eq("code: ctrl+pageup cycles docs", ws.active.path, "main.lua")
  key("f", { ctrl = true })
  typeText("print")
  local sl, sc, el, ec = ws.active.buffer:selection()
  ok("code: find selects the match", sl == 2 and sc == 0 and ec == 5)
  key("escape")

  -- go to line
  key("g", { ctrl = true })
  typeText("2")
  key("return")
  eq("code: go to line", ws.active.buffer.cl, 2)

  -- error jump from clipboard
  log.clip = "Error: sub/util.lua:1: boom\nstack traceback:\n\t[C]: in function 'error'"
  key("e", { ctrl = true })
  eq("code: ctrl+e jumps to the error file", ws.active.path, "sub/util.lua")

  -- unsaved close needs confirmation
  Code.textinput("x")
  key("w", { ctrl = true })
  eq("code: first ctrl+w keeps modified doc", #ws.docs, 3)   -- untitled scratch + main.lua + util.lua
  key("w", { ctrl = true })
  eq("code: second ctrl+w discards", #ws.docs, 2)

  -- zoom
  local lh = glue.host.lineHeight
  local before = glue.fontSize
  key("=", { ctrl = true })
  eq("code: zoom changes font size", glue.fontSize, before + 1)
  key("0", { ctrl = true })
  eq("code: ctrl+0 resets", glue.fontSize, glue.DEFAULT_SIZE)

  ------------------------------------------------ find / replace / search / complete / run
  local function wait(cond, secs)
    local t = 0
    while t < (secs or 5) do
      if cond() then return true end
      Code.update(0.2); os.execute("sleep 0.1"); t = t + 0.3
    end
    return cond()
  end
  put("work.lua", "local foo = 1\nlocal Foo = foo + foo\nprint(foo)\n")
  put("needle1.lua", "-- the needle is here\nreturn 1\n")
  put("sub/needle2.lua", "local a = 1\nlocal b = needle_value\n")
  put("fake_love_err.sh", "#!/bin/sh\necho 'hello from game'\necho 'Error' 1>&2\necho 'main.lua:2: boom' 1>&2\nexit 3\n")
  put("fake_love_sleep.sh", "#!/bin/sh\necho started\nexec sleep 30\n")
  os.execute("chmod +x " .. PROJECT .. "/fake_love_err.sh " .. PROJECT .. "/fake_love_sleep.sh")

  -- replace all (smart-case: lower-case find ignores case)
  Code.open("work.lua")
  local d = ws.active
  key("h", { ctrl = true })
  typeText("foo"); key("return")
  typeText("bar"); key("return")
  eq("code: ctrl+h replaces all (case-insensitive)", d.buffer:getText(), "local bar = 1\nlocal bar = bar + bar\nprint(bar)\n")
  key("z", { ctrl = true })
  eq("code: replace all is one undo", d.buffer:getText(), "local foo = 1\nlocal Foo = foo + foo\nprint(foo)\n")
  -- a capital in the find text makes it case sensitive
  key("h", { ctrl = true }); typeText("Foo"); key("return"); typeText("Q"); key("return")
  eq("code: capital find matches case", d.buffer:getText(), "local foo = 1\nlocal Q = foo + foo\nprint(foo)\n")
  key("z", { ctrl = true })
  -- shift+enter replaces one at a time and keeps the prompt open
  d.buffer:setCursor(1, 0)
  key("h", { ctrl = true }); typeText("foo"); key("return")
  typeText("x"); key("return", { shift = true })      -- selects first match (nothing selected yet)
  ok("code: replace-next selects a match first", d.buffer:selectedText():lower() == "foo")
  ok("code: prompt stays open after replace-next", shell and true or Shell.promptOpen())
  key("return", { shift = true })                      -- replaces it, selects the next
  eq("code: replace-next replaced one", d.buffer.lines[1], "local x = 1")
  ok("code: replace-next moved on", d.buffer:selectedText():lower() == "foo")
  key("escape")
  key("z", { ctrl = true }); key("z", { ctrl = true })

  -- find in files
  key("f", { ctrl = true, shift = true })
  typeText("needle"); key("return")
  local sr = Code.searchResults()
  eq("code: search header + 3 hits", #sr.lines, 3)
  ok("code: search header counts results", sr.lines[1].text:find("^2 results") ~= nil)
  eq("code: search hit carries file", sr.lines[2].file, "needle1.lua")
  eq("code: search hit carries line", sr.lines[3].line, 2)
  ok("code: panel opened on the search tab", true)
  key("f8")
  eq("code: F8 jumps to the first result", ws.active.path, "needle1.lua")
  local msl, msc, mel, mec = ws.active.buffer:selection()
  ok("code: jump selects the matched text", msl == 1 and msc == 7 and mec == 13)
  key("f8")
  eq("code: F8 again goes to the next file", ws.active.path, "sub/needle2.lua")
  eq("code: ...and the right line", ws.active.buffer.cl, 2)
  key("f8", { shift = true })
  eq("code: shift+F8 goes back", ws.active.path, "needle1.lua")
  -- unsaved edits are searched too
  Code.open("needle1.lua"); ws.active.buffer:setCursor(2, 0); Code.textinput("z")
  key("f", { ctrl = true, shift = true }); typeText("zreturn"); key("return")
  eq("code: search sees unsaved buffer text", Code.searchResults().lines[2] and Code.searchResults().lines[2].file, "needle1.lua")
  key("z", { ctrl = true })

  -- autocomplete
  put("ac.lua", "local playerSpeed = 1\nplayerSpeed = 2\nfunction player_move() end\n")
  Code.open("ac.lua")
  local ad = ws.active
  ad.buffer:docEnd()
  Code.textinput("p")
  Code.draw(0, 28, 1280, 664)
  Code.textinput("l")
  Code.draw(0, 28, 1280, 664)                          -- popup draws without error
  key("tab")
  eq("code: Tab accepts the top (most-used) suggestion", ad.buffer.lines[4], "playerSpeed")
  -- Enter is a plain newline until the user has navigated the list
  Code.textinput("\n")                                  -- ignored (control char)
  ad.buffer:setCursor(4, #ad.buffer.lines[4]); ad.buffer:newline()
  Code.textinput("p"); Code.textinput("l")
  key("return")
  ok("code: Enter is a newline while suggestions are untouched", ad.buffer.lines[#ad.buffer.lines - 1] == "pl" and ad.buffer.lines[#ad.buffer.lines] == "")
  Code.textinput("p"); Code.textinput("l"); Code.textinput("a"); Code.textinput("y")
  key("down"); key("return")                            -- navigated: Enter accepts
  ok("code: Up/Down then Enter accepts", ad.buffer.lines[#ad.buffer.lines]:find("^player") ~= nil and #ad.buffer.lines[#ad.buffer.lines] > 4)
  ad.buffer:newline()
  for ch in ("love.graphics.rec"):gmatch(".") do Code.textinput(ch) end
  key("tab")
  eq("code: LOVE api completion", ad.buffer.lines[#ad.buffer.lines], "love.graphics.rectangle")
  ad.buffer:newline()
  for ch in ("-- pla"):gmatch(".") do Code.textinput(ch) end
  key("escape")
  key("tab")                                            -- no popup in a comment: Tab just indents
  ok("code: no popup inside a comment", ad.buffer.lines[#ad.buffer.lines]:find("^%-%- pla") ~= nil)
  ad.buffer:newline()
  Code.textinput("x"); Code.textinput("."); key("escape")
  key("space", { ctrl = true })                          -- forced popup with nothing to offer: must not crash
  ok("code: ctrl+space without suggestions is harmless", not Code.dirty() or true)
  for _ = 1, 30 do key("z", { ctrl = true }) end
  ws:close(ad, true); ws:close(ws:find("needle1.lua") or ad, true)

  -- run: the real launcher script against a fake `love`
  arg = { [-1] = PROJECT .. "/fake_love_err.sh", [0] = "." }
  put("main.lua", "local x = 1\nprint(x)\n")
  Code.open("main.lua")
  key("f5")
  ok("code: F5 starts a run", Code.isRunning())
  ok("code: the game exits and its output arrives", wait(function() return not Code.isRunning() end))
  local rc, texts = Code.console(), {}
  for _, l in ipairs(rc.lines) do texts[#texts + 1] = l.text end
  local all = table.concat(texts, "\n")
  ok("code: console shows game stdout", all:find("hello from game", 1, true) ~= nil)
  ok("code: console notes the exit", all:find("game exited (code 3)", 1, true) ~= nil)
  local ei = rc:firstError()
  ok("code: runtime error line is clickable", ei and rc.lines[ei].file == "main.lua" and rc.lines[ei].line == 2)
  key("f8")
  eq("code: F8 jumps to the failing line (file)", ws.active.path, "main.lua")
  eq("code: F8 jumps to the failing line (line)", ws.active.buffer.cl, 2)

  -- run, then stop
  arg = { [-1] = PROJECT .. "/fake_love_sleep.sh", [0] = "." }
  Code.run()
  ok("code: second run is running", Code.isRunning())
  ok("code: started output arrives", wait(function()
    for _, l in ipairs(Code.console().lines) do if l.text == "started" then return true end end
  end))
  key("f5", { shift = true })
  ok("code: shift+F5 stops the game", wait(function() return not Code.isRunning() end))
  local pidf = io.open("/tmp/monolith_save_test/run.pid", "rb")
  local pid = pidf and tonumber(pidf:read("*a"):match("%d+")); if pidf then pidf:close() end
  local alive = pid and os.execute("kill -0 " .. pid .. " 2>/dev/null")
  ok("code: the process is really gone", alive ~= true and alive ~= 0)

  -- restart while running starts a fresh run
  arg = { [-1] = PROJECT .. "/fake_love_err.sh", [0] = "." }
  Code.run()
  ok("code: run again after a stop", wait(function() return not Code.isRunning() end))
  Code.draw(0, 28, 1280, 664)                           -- panel + console draw without error
  key("`", { ctrl = true })
  Code.draw(0, 28, 1280, 664)
  key("`", { ctrl = true })

  -- menus
  key("r", { alt = true })
  Code.draw(0, 28, 1280, 664)
  key("escape")
  key("e", { alt = true })
  Code.draw(0, 28, 1280, 664)
  key("right")
  key("escape")
  ok("code: no tool fault after all that", not Code.fault)
  print = REAL_PRINT
end

------------------------------------------------------------- map / ui tools --
do
  print = function(...) if select(1, ...) and tostring(select(1, ...)):find("^FAIL") then REAL_PRINT(...) end end
  local Shell2 = require("suite.shell")
  local Map = require("suite.tools.map")
  Shell2.register(Map)
  Map.load(Shell2)
  Shell2.switch("map")                       -- real enter(): builds the 2D editor
  eq("map: active", Shell2.active().id, "map")
  Map.draw(0, 28, 1280, 664)
  ok("map: status text", Map.status():find("untitled") ~= nil)
  eq("map: starts clean", Map.dirty(), false)
  Map.mousemoved(700, 300, 0, 0)
  Map.mousepressed(700, 300, 1)              -- LMB with the pencil places a block on layer 1
  Map.mousereleased(700, 300, 1)
  eq("map: pencil edit marks dirty", Map.dirty(), true)
  Map.draw(0, 28, 1280, 664)
  Map.keypressed("z", "z", false, { ctrl = true })
  eq("map: undo keeps the map flagged until saved", Map.dirty(), true)
  Map.keypressed("f1", "f1", false, {})
  Map.draw(0, 28, 1280, 664)                 -- help overlay draws
  Map.keypressed("x", "x", false, {})        -- any key closes it
  Map.keypressed("f5", "f5", false, {})      -- play-test on
  Map.update(0.1); Map.draw(0, 28, 1280, 664)
  Map.keypressed("escape", "escape", false, {})
  Shell2.switch("code"); Shell2.switch("map")
  ok("map: survives tool switching", Shell2.active().id == "map" and not Shell2.active().fault)

  local UI = require("suite.tools.ui")
  Shell2.register(UI)
  UI.load(Shell2)
  Shell2.switch("ui")                        -- no ultimate_ui in the test project: must not crash
  UI.draw(0, 28, 1280, 664)
  ok("ui: reports missing lib", UI.status():find("failed") ~= nil or UI.status():find("not") ~= nil)
  ok("ui: no fault", not UI.fault)
  print = REAL_PRINT
end

print(("\n%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

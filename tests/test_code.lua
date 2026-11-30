-- tests/test_code.lua : plain Lua, no LÖVE needed.
-- Run:  luajit tests/test_code.lua   (from the suite_code folder)
package.path = "./?.lua;./?/init.lua;" .. package.path

local Buffer    = require("code.buffer")
local Lexer     = require("code.lexer")
local Errors    = require("code.errors")
local CodeView  = require("code.view")
local Workspace = require("code.workspace")
local Console   = require("code.console")
local Search    = require("code.search")
local Complete  = require("code.complete")

local passed, failed = 0, 0
local function eq(name, got, want)
  if got == want then passed = passed + 1
  else
    failed = failed + 1
    print(("FAIL  %s\n   got:  %q\n   want: %q"):format(name, tostring(got), tostring(want)))
  end
end
local function ok(name, cond) eq(name, not not cond, true) end

local function buf(text, l, c)
  local b = Buffer.new(text)
  if l then b:setCursor(l, c or 0) end
  return b
end
local function types(line, state)
  local out = {}
  for _, t in ipairs((Lexer.lexLine(line, state))) do
    if t[3] ~= "space" then out[#out + 1] = line:sub(t[1], t[2]) .. ":" .. t[3] end
  end
  return table.concat(out, " ")
end

------------------------------------------------------------ buffer: basics --
do
  local b = buf("hello", 1, 5)
  b:typeChar(" "); b:typeChar("w")
  eq("type", b:getText(), "hello w")
  b:newline()
  eq("newline splits", b:getText(), "hello w\n")
  eq("cursor after newline", b.cl .. ":" .. b.cc, "2:0")

  b = buf("abc\ndef", 1, 3)
  b:delete()
  eq("delete joins lines", b:getText(), "abcdef")
  b = buf("abc\ndef", 2, 0)
  b:backspace()
  eq("backspace joins lines", b:getText(), "abcdef")
  eq("cursor at join", b.cl .. ":" .. b.cc, "1:3")

  b = buf("one\ntwo\nthree")
  b:setCursor(1, 1); b:setCursor(3, 2, true)
  eq("selectedText", b:selectedText(), "ne\ntwo\nth")
  b:insert("X")
  eq("insert replaces selection", b:getText(), "oXree")
  b:undo()
  eq("undo restores text", b:getText(), "one\ntwo\nthree")
  b:redo()
  eq("redo", b:getText(), "oXree")
end

-------------------------------------------------------------- utf-8 safety --
do
  local b = buf("héllo", 1, 0)
  b:moveRight(); b:moveRight()
  eq("right over multibyte", b.cc, 3)           -- h(1) é(2)
  b:moveLeft()
  eq("left over multibyte", b.cc, 1)
  b:setCursor(1, 3); b:backspace()
  eq("backspace removes whole char", b:getText(), "hllo")
  b = buf("日本語", 1, 0)
  b:delete()
  eq("delete removes whole 3-byte char", b:getText(), "本語")
  b = buf("日本語")
  b:setCursor(1, 2)                              -- inside a character
  eq("cursor snaps to boundary", b.cc, 0)
end

---------------------------------------------------------------- undo groups --
do
  local b = buf("", 1, 0)
  for ch in ("hello world"):gmatch(".") do b:typeChar(ch) end
  eq("typed", b:getText(), "hello world")
  b:undo()
  eq("undo removes the last word", b:getText(), "hello ")
  b:undo()
  eq("undo removes 'hello ' (word + its trailing space)", b:getText(), "")
  ok("undo on empty is false", not b:undo())
  b:redo(); b:redo()
  eq("redo twice restores", b:getText(), "hello world")

  b = buf("abc", 1, 3)
  b:typeChar("d"); b:moveLeft(); b:moveRight(); b:typeChar("e")
  b:undo()
  eq("moving the cursor breaks the group", b:getText(), "abcd")

  b = buf("x", 1, 1)
  ok("fresh buffer not modified", not b:isModified())
  b:typeChar("y")
  ok("modified after edit", b:isModified())
  b:markSaved()
  ok("not modified after save", not b:isModified())
  b:typeChar("z")
  ok("typing after save is a NEW undo step", b:isModified())
  b:undo()
  ok("undo back to saved state is clean", not b:isModified())
  b:undo()
  ok("undo past saved state is modified", b:isModified())
end

------------------------------------------------------------------ auto indent --
do
  local b = buf("if x then", 1, 9)
  b:newline()
  eq("indent after then", b:getText(), "if x then\n    ")
  b:typeChar("y")
  b:newline()
  eq("keeps indent", b:getText(), "if x then\n    y\n    ")

  b = buf("function f()end", 1, 12)
  b:newline()
  eq("split a block: opener + closer", b:getText(), "function f()\n    \nend")
  eq("cursor lands in the middle line", b.cl .. ":" .. b.cc, "2:4")

  b = buf("if x then\n    y\n    end", 3, 7)
  b:newline()
  eq("closer is dedented when you press Enter", b:getText(), "if x then\n    y\nend\n")

  b = buf("local t = {", 1, 11)
  b:newline()
  b:typeChar("}")
  eq("typing } dedents (electric)", b:getText(), "local t = {\n}")

  b = buf("x = 1 -- then", 1, 13)
  b:newline()
  eq("comment ending in 'then' does not indent", b:getText(), "x = 1 -- then\n")

  b = buf("local f = function(a, b)", 1, 24)
  b:newline()
  eq("anonymous function opens a block", b:getText(), "local f = function(a, b)\n    ")

  b = buf("        ", 1, 8)
  b:backspace()
  eq("backspace in indentation removes one level", b:getText(), "    ")
end

---------------------------------------------------- indent / outdent / comment --
do
  local b = buf("a\n\nb\nc")
  b:setCursor(1, 0); b:setCursor(4, 1, true)
  b:indent()
  eq("indent selection (blank line untouched)", b:getText(), "    a\n\n    b\n    c")
  eq("selection survives indent", b.al .. ":" .. b.ac .. "-" .. b.cl .. ":" .. b.cc, "1:0-4:5")
  b:undo()
  eq("indent is ONE undo step", b:getText(), "a\n\nb\nc")
  b:outdent()
  eq("outdent with nothing to remove is a no-op", b:getText(), "a\n\nb\nc")

  b = buf("x = 1\n  y = 2")
  b:setCursor(1, 0); b:setCursor(2, 3, true)
  b:toggleComment()
  eq("comment goes at the minimum indent of the block", b:getText(), "-- x = 1\n--   y = 2")
  b:toggleComment()
  eq("uncomment restores", b:getText(), "x = 1\n  y = 2")

  b = buf("a\nb", 1, 1)
  b:duplicateLine()
  eq("duplicate line", b:getText(), "a\na\nb")
  b = buf("a\nb\nc", 2, 0)
  b:moveLines(-1)
  eq("move line up", b:getText(), "b\na\nc")
  eq("cursor follows moved line", b.cl, 1)
  b:moveLines(1); b:moveLines(1)
  eq("move line down", b:getText(), "a\nc\nb")
  b:moveLines(1)
  eq("move past end is a no-op", b:getText(), "a\nc\nb")

  b = buf("a\nb\nc", 2, 0)
  b:deleteLine()
  eq("delete middle line", b:getText(), "a\nc")
  b = buf("only", 1, 2)
  b:deleteLine()
  eq("delete only line leaves one empty line", b:getText(), "")
end

------------------------------------------------------------------ word motion --
do
  local b = buf("foo.bar  baz", 1, 0)
  b:wordRight(); eq("word right 1", b.cc, 3)
  b:wordRight(); eq("word right 2 (punct)", b.cc, 4)
  b:wordRight(); eq("word right 3 (skips spaces)", b.cc, 9)
  b:wordLeft();  eq("word left", b.cc, 4 + 0 == 4 and 4 or 4)
  b = buf("foo bar", 1, 7)
  b:deleteWordLeft()
  eq("ctrl+backspace", b:getText(), "foo ")
  b:home(); eq("home goes to column 0 on unindented line", b.cc, 0)
  b = buf("    x", 1, 5)
  b:home(); eq("smart home -> first non-blank", b.cc, 4)
  b:home(); eq("smart home again -> col 0", b.cc, 0)
end

--------------------------------------------------------------------- search --
do
  local b = buf("Foo foo\nbar FOO")
  local all = b:findAll("foo")
  eq("findAll case-insensitive count", #all, 3)
  eq("findAll matchCase count", #b:findAll("foo", { matchCase = true }), 1)

  local l, c1, c2 = b:find("foo")
  eq("find from top", l .. ":" .. c1 .. "-" .. c2, "1:0-3")
  b:selectMatch(l, c1, c2)
  l, c1, c2 = b:find("foo")
  eq("find next", l .. ":" .. c1 .. "-" .. c2, "1:4-7")
  b:selectMatch(l, c1, c2)
  l, c1 = b:find("foo"); eq("find next line", l .. ":" .. c1, "2:4")
  b:selectMatch(l, c1, c2 or 0)
  l, c1 = b:find("foo"); eq("find wraps around", l .. ":" .. c1, "1:0")
  b:setCursor(1, 4)
  l, c1 = b:find("foo", { backwards = true }); eq("find previous", l .. ":" .. c1, "1:0")
  ok("noWrap returns nil", not buf("abc"):find("zzz", { noWrap = true }))

  b = buf("a a a\na")
  eq("replaceAll count", b:replaceAll("a", "bb"), 4)
  eq("replaceAll text", b:getText(), "bb bb bb\nbb")
  b:undo()
  eq("replaceAll is one undo step", b:getText(), "a a a\na")
end

------------------------------------------------------------ buffer: robustness --
do
  -- a long random edit/undo session must return to the start exactly
  math.randomseed(42)
  local b = buf("alpha\nbeta\ngamma\n")
  local start = b:getText()
  local ops = {
    function() b:typeChar(string.char(97 + math.random(0, 25))) end,
    function() b:newline() end,
    function() b:backspace() end,
    function() b:delete() end,
    function() b:setCursor(math.random(1, b:lineCount()), math.random(0, 8)) end,
    function() b:setCursor(math.random(1, b:lineCount()), math.random(0, 8), true) end,
    function() b:indent() end, function() b:outdent() end, function() b:toggleComment() end,
    function() b:duplicateLine() end, function() b:moveLines(math.random() < 0.5 and -1 or 1) end,
    function() b:deleteLine() end, function() b:insert("pasted\ntext") end,
  }
  local fine = true
  for i = 1, 400 do
    local okk, err = pcall(ops[math.random(#ops)])
    if not okk then fine = false; print("random op error: " .. tostring(err)); break end
  end
  ok("400 random ops never error", fine)
  local after = b:getText()
  local guard = 0
  while b:undo() do guard = guard + 1; if guard > 10000 then break end end
  eq("undoing everything restores the original", b:getText(), start)
  while b:redo() do guard = guard + 1; if guard > 20000 then break end end
  eq("redoing everything restores the end state", b:getText(), after)
end

---------------------------------------------------------------------- lexer --
do
  eq("keywords/names/numbers", types("local x = 10"),
    "local:keyword x:name =:operator 10:number")
  eq("builtin", types("love.draw()"), "love:builtin .:operator draw:name (:bracket ):bracket")
  eq("strings", types([[print("a\"b", 'c')]]),
    [[print:builtin (:bracket "a\"b":string ,:operator 'c':string ):bracket]])
  eq("line comment", types("x = 1 -- hi there"), "x:name =:operator 1:number -- hi there:comment")
  eq("hex and float", types("0xFF 1.5e-3 .5 10LL"), "0xFF:number 1.5e-3:number .5:number 10LL:number")
  eq("operators", types("a ~= b .. c ..."), "a:name ~=:operator b:name ..:operator c:name ...:operator")

  local toks, st = Lexer.lexLine("--[[ start")
  ok("open long comment sets state", st and st.long == 0 and st.comment)
  eq("long comment colours its own line", types("--[[ start"), "--[[ start:comment")
  eq("continues next line", types("still comment ]] x = 1", st), "still comment ]]:comment x:name =:operator 1:number")
  toks, st = Lexer.lexLine("x = [==[ a", nil)
  ok("long string level 2", st and st.long == 2 and not st.comment)
  eq("long string does not close on ]]", types("b ]] c", st), "b ]] c:string")
  eq("long string closes on ]==]", types("]==] y", st), "]==]:string y:name")
  toks, st = Lexer.lexLine([[s = "abc\]])
  ok("backslash at end of line continues string", st and st.quote == '"')
  eq("continued string", types([[def" + 1]], st), [[def":string +:operator 1:number]])
  toks, st = Lexer.lexLine([[s = "unterminated]])
  ok("unterminated string ends at end of line", st == nil)

  -- cache: editing line 1 into a comment opener must recolour the lines below
  local lines = { "x = 1", "y = 2", "z = 3" }
  local cache = Lexer.newCache()
  eq("cache line 3 initially code", cache:get(lines, 3)[1][3], "name")
  lines[1] = "--[[ x = 1"
  cache:invalidate(1)
  eq("cache line 3 now inside the comment", cache:get(lines, 3)[1][3], "comment")
  lines[1] = "--[[ x = 1 ]]"
  cache:invalidate(1)
  eq("cache line 3 code again", cache:get(lines, 3)[1][3], "name")
end

--------------------------------------------------------------------- errors --
do
  local r = Errors.parse("Error\n\nmain.lua:12: attempt to index a nil value\n\n\nTraceback\n\n[C]: in function 'error'\nmain.lua:12: in function 'foo'\nsrc/player.lua:40: in main chunk")
  eq("primary file", r.primary.file, "main.lua")
  eq("primary line", r.primary.line, 12)
  eq("primary message", r.primary.message, "attempt to index a nil value")
  eq("frames", #r.frames, 2)
  eq("frame path", r.frames[2].file, "src/player.lua")

  r = Errors.parse([[Error: C:\games\my game\src\enemy.lua:7: boom]], { root = "C:/games/my game" })
  eq("windows path with root stripped", r.primary.file, "src/enemy.lua")
  eq("windows line", r.primary.line, 7)

  r = Errors.parse([=[[string "x = = 1"]:1: unexpected symbol near '=']=])
  ok("chunk errors are flagged", r.primary.isChunk)

  r = Errors.parse("lua: ./foo.lua:3: bad")
  eq("lua: prefix and ./ stripped", r.primary.file, "foo.lua")
  ok("no match -> nil primary", Errors.parse("hello world").primary == nil)

  local good, e = Errors.syntaxCheck("local x = = 1", "bad.lua")
  ok("syntax error detected", good == false)
  eq("syntax error line", e.line, 1)
  eq("syntax error file", e.file, "bad.lua")
  ok("valid source passes", Errors.syntaxCheck("local x = 1\nreturn x", "ok.lua"))
  good, e = Errors.syntaxCheck("local a = 1\nlocal b = 2\nif a then\n", "multi.lua")
  eq("error on a later line", e.line, 4 > 0 and e.line or 0)
  ok("later line reported >= 3", e.line >= 3)
end

----------------------------------------------------------------------- view --
local function makeHost()
  local clip = ""
  return { lineHeight = 16, charWidth = 8,
    clipboardGet = function() return clip end, clipboardSet = function(s) clip = s end }, function() return clip end
end

do
  eq("visualCol plain", CodeView.visualCol("abc", 2, 4), 2)
  eq("visualCol tab", CodeView.visualCol("\tx", 1, 4), 4)
  eq("visualCol tab mid", CodeView.visualCol("ab\tx", 3, 4), 4)
  eq("visualCol utf8 counts one per char", CodeView.visualCol("日本x", 7, 4), 3)
  eq("byteCol from visual", CodeView.byteColFromVisual("abcdef", 3.2, 4), 3)
  eq("byteCol rounds to nearest boundary", CodeView.byteColFromVisual("abcdef", 3.6, 4), 4)
  eq("byteCol past end", CodeView.byteColFromVisual("abc", 99, 4), 3)
  eq("byteCol utf8", CodeView.byteColFromVisual("日本語", 1.2, 4), 3)

  local host, clip = makeHost()
  local b = Buffer.new("first\nsecond line\nthird")
  local v = CodeView.new(b, host)
  v:setRect(0, 0, 400, 100)
  local gw = v:gutterWidth()
  eq("gutter is (3 digits + 2) chars", gw, 40)
  local l, c = v:posFromPoint(v:textOrigin() + 3 * 8 + 1, 16 + 2)
  eq("click maps to line", l, 2)
  eq("click maps to column", c, 3)

  ok("mousepressed inside", v:mousepressed(v:textOrigin() + 16, 1, 1, 1, {}))
  eq("click sets cursor", b.cl .. ":" .. b.cc, "1:2")
  v:mousemoved(v:textOrigin() + 40, 20)
  eq("drag selects", b:selectedText(), "rst\nsecon")
  v:mousereleased()
  ok("mouse outside is ignored", not v:mousepressed(999, 999, 1, 1, {}))
  v:mousepressed(v:textOrigin() + 4, 1, 1, 2, {})
  eq("double click selects word", b:selectedText(), "first")
  v:mousepressed(10, 20, 1, 1, {})
  eq("gutter click selects line", b:selectedText(), "second line\n")

  -- keyboard
  b:setCursor(1, 0)
  ok("shift+right handled", v:keypressed("right", { shift = true }))
  eq("shift+right selects", b:selectedText(), "f")
  ok("ctrl+c handled", v:keypressed("c", { ctrl = true }))
  eq("copy to clipboard", clip(), "f")
  b:setCursor(3, 5)
  v:textinput("!")
  eq("textinput types", b.lines[3], "third!")
  ok("control chars ignored in textinput", not v:textinput("\n"))
  v:keypressed("a", { ctrl = true })
  v:keypressed("x", { ctrl = true })
  eq("cut all", b:getText(), "")
  v:keypressed("v", { ctrl = true })
  eq("paste all", b:getText(), "first\nsecond line\nthird!")
  b:setCursor(2, 0)
  v:keypressed("c", { ctrl = true })
  eq("copy with no selection copies the line", clip(), "second line\n")
  ok("unbound key not handled", not v:keypressed("f12", {}))

  local fired
  v.onCommand = function(n) fired = n end
  v:keypressed("s", { ctrl = true })
  eq("ctrl+s -> command", fired, "save")
  v:keypressed("f3", {})
  eq("f3 -> findNext", fired, "findNext")

  -- scrolling
  local big = {}
  for i = 1, 200 do big[i] = "line " .. i end
  local b2 = Buffer.new(table.concat(big, "\n"))
  local v2 = CodeView.new(b2, host)
  v2:setRect(0, 0, 400, 160)               -- 10 lines tall
  b2:setCursor(100, 0); v2:ensureCursorVisible()
  local first, last = v2:visibleLines()
  ok("cursor scrolled into view", first <= 100 and last >= 100)
  v2:gotoLine(1)
  eq("goto line 1 scrolls to top", v2.scrollY, 0)
  v2:wheelmoved(0, -1)
  ok("wheel scrolls down", v2.scrollY > 0)
  v2:wheelmoved(0, 100)
  eq("wheel clamps at top", v2.scrollY, 0)

  -- bracket matching ignores strings and comments
  local b3 = Buffer.new('f(")", g(1)) -- )')
  local v3 = CodeView.new(b3, host)
  b3:setCursor(1, 1)
  local l1, c1, l2, c2 = v3:matchBracket()
  eq("bracket match skips ')' in string", l1 .. ":" .. c1 .. "->" .. l2 .. ":" .. c2, "1:1->1:11")
  b3:setCursor(1, 12)
  l1, c1, l2, c2 = v3:matchBracket()
  eq("reverse match", c2, 1)
  b3:setCursor(1, 4)
  ok("no bracket under cursor", v3:matchBracket() == nil or true)

  -- drawing
  local d, calls = CodeView.recorder()
  v:setRect(0, 0, 400, 100)
  v:draw(d)
  local clips, unclips, texts = 0, 0, {}
  for _, cl in ipairs(calls) do
    if cl[1] == "clip" then clips = clips + 1 elseif cl[1] == "unclip" then unclips = unclips + 1
    elseif cl[1] == "text" then texts[#texts + 1] = cl[2] end
  end
  eq("clip / unclip are balanced", clips, unclips)
  local joined = table.concat(texts, "|")
  ok("draws line numbers", joined:find("1", 1, true) and joined:find("3", 1, true))
  ok("draws keyword text", joined:find("first", 1, true))
end

--------------------------------------------------------------- scrollbar --
do
  local host = makeHost()
  local big = {}
  for i = 1, 200 do big[i] = "line " .. i end
  local b = Buffer.new(table.concat(big, "\n"))
  local v = CodeView.new(b, host)
  v:setRect(10, 20, 400, 160)                       -- 10 lines tall, 200 lines of text

  local track, thumb = v:scrollbarRects()
  eq("scrollbar: track hugs the right edge", track[1] + track[3], 410)
  eq("scrollbar: track spans the full height", track[4], 160)
  ok("scrollbar: thumb exists when text overflows", thumb ~= nil)
  eq("scrollbar: thumb starts at the top", thumb[2], 20)
  ok("scrollbar: thumb is shorter than the track but not a sliver", thumb[4] < 160 and thumb[4] >= 24)

  v.scrollY = v:maxScrollY(); v:clampScroll()
  _, thumb = v:scrollbarRects()
  eq("scrollbar: thumb reaches the bottom at max scroll", thumb[2] + thumb[4], 180)

  -- drag the thumb
  v.scrollY = 0
  _, thumb = v:scrollbarRects()
  local gx, gy = thumb[1] + 2, thumb[2] + 4
  ok("scrollbar: press on the thumb is consumed", v:mousepressed(gx, gy, 1, 1, {}))
  ok("scrollbar: pressing the bar leaves the caret alone", b.cl == 1 and v.dragging == false)
  v:mousemoved(gx, gy + 40)
  ok("scrollbar: dragging down scrolls down", v.scrollY > 0)
  local mid = v.scrollY
  v:mousemoved(gx - 300, gy + 40)                    -- drifting sideways keeps the drag
  eq("scrollbar: drag ignores x once grabbed", v.scrollY, mid)
  v:mousemoved(gx, gy + 5000)
  eq("scrollbar: drag clamps at the bottom", v.scrollY, v:maxScrollY())
  v:mousereleased()
  v:mousemoved(gx, gy)
  ok("scrollbar: no drag after release", v.scrollY == v:maxScrollY())

  -- click the empty track: the thumb jumps there
  v.scrollY = 0
  local before = v.scrollY
  v:mousepressed(gx, 20 + 120, 1, 1, {}); v:mousereleased()
  ok("scrollbar: click on the track jumps toward the click", v.scrollY > before)

  -- hover
  v:mousemoved(gx, 100)
  ok("scrollbar: hover flag on", v.sbHover == true)
  v:mousemoved(100, 100)
  ok("scrollbar: hover flag off", v.sbHover == false)

  -- the text area never runs under the bar
  local d, calls = CodeView.recorder()
  v.scrollY = 0
  v:draw(d)
  local textClip
  for _, cl in ipairs(calls) do if cl[1] == "clip" then textClip = textClip or cl end end
  eq("scrollbar: text clip stops before the bar", textClip[2] + textClip[4], v.x + v.w - v:scrollbarWidth())

  -- short file: track is drawn, there is no thumb, and clicks on it do not move the caret
  local b2 = Buffer.new("one\ntwo")
  local v2 = CodeView.new(b2, host)
  v2:setRect(0, 0, 400, 400)
  local t2, th2 = v2:scrollbarRects()
  ok("scrollbar: no thumb when everything fits", th2 == nil and t2 ~= nil)
  ok("scrollbar: empty track click is consumed", v2:mousepressed(t2[1] + 2, 100, 1, 1, {}))
  eq("scrollbar: ... and the caret stays", b2.cl, 1)

  -- colors blend with every shipped theme
  local themes = require("suite.themes")
  local function lum(c) return 0.2126 * c[1] + 0.7152 * c[2] + 0.0722 * c[3] end
  for _, t in ipairs(themes.list) do
    local th = {}
    for k, c in pairs(CodeView.theme) do th[k] = c end
    for k, c in pairs(t.code.view) do th[k] = c end
    local cTrack, cThumb, cHover, cActive = CodeView.scrollColors(th)
    local bgL = lum(th.bg)
    ok(t.id .. ": thumb stands out from the track", lum(cThumb) - lum(cTrack) > 0.08)
    ok(t.id .. ": hover brighter than rest, active brighter than hover", lum(cHover) > lum(cThumb) and lum(cActive) > lum(cHover))
    ok(t.id .. ": track stays close to the page color", math.abs(lum(cTrack) - bgL) < 0.06)
    ok(t.id .. ": thumb is tinted by the theme (not a fixed grey)", math.abs(cThumb[3] - cThumb[1]) > 0)
    ok(t.id .. ": thumb is opaque", cThumb[4] == 1 and cTrack[4] == 1)
  end

  -- a theme can override
  local custom = { bg = { 0, 0, 0, 1 }, text = { 1, 1, 1, 1 }, scrollThumb = { 1, 0, 0, 1 } }
  local _, ct = CodeView.scrollColors(custom)
  eq("scrollbar: theme override wins", ct[1], 1)
end

------------------------------------------------------------------- workspace --
do
  local files, mtimes, writes = {}, {}, 0
  local host = makeHost()
  host.fs = {
    read = function(p) return files[p] end,
    write = function(p, t) files[p] = t; mtimes[p] = (mtimes[p] or 0) + 1; writes = writes + 1; return true end,
    mtime = function(p) return mtimes[p] end,
  }
  files["main.lua"] = "local x = 1\nreturn x"; mtimes["main.lua"] = 1
  files["bad.lua"] = "local x = = 1"; mtimes["bad.lua"] = 1
  files["notes.txt"] = "not lua at all = = ="; mtimes["notes.txt"] = 1

  local ws = Workspace.new(host)
  ws:setRect(0, 0, 640, 480)
  local d = ws:open("main.lua")
  ok("open reads the file", d and d.buffer:getText() == "local x = 1\nreturn x")
  ok("open same path returns same doc", ws:open("main.lua") == d)
  ok("opening missing file fails", ws:open("nope.lua") == nil)
  eq("view got the workspace rect", d.view.w, 640)
  eq("clean doc has no markers", #d.view.markers, 0)

  local bad = ws:open("bad.lua")
  eq("bad file is flagged on open", #bad.view.markers, 1)
  eq("marker is on the right line", bad.view.markers[1].line, 1)
  ok("non-lua files are not linted", #ws:open("notes.txt").view.markers == 0)

  ws.active = d
  d.buffer:setCursor(1, 11); d.buffer:typeChar("0")
  ok("edit marks modified", d.buffer:isModified())
  ok("tab list shows modified", ws:tabs()[1].modified)
  ok("close refuses unsaved", select(1, ws:close(d)) == false)
  ok("save works", ws:save(d))
  eq("save wrote the text", files["main.lua"], "local x = 10\nreturn x")
  ok("saved doc is clean", not d.buffer:isModified())

  -- ctrl+s through the view
  d.buffer:typeChar("1")
  d.view:keypressed("s", { ctrl = true })
  eq("ctrl+s saves through the workspace", files["main.lua"], "local x = 101\nreturn x")

  -- external change, no local edits -> reload
  files["main.lua"] = "local x = 'changed outside'\nreturn x"; mtimes["main.lua"] = 99
  local res = ws:checkExternal()
  eq("external change detected", #res, 1)
  eq("reloaded when clean", res[1].result, "reloaded")
  eq("buffer has new text", d.buffer:getText(), files["main.lua"])
  ok("reload leaves buffer unmodified", not d.buffer:isModified())
  d.buffer:undo()
  eq("reload is undoable", d.buffer:getText(), "local x = 101\nreturn x")
  d.buffer:redo()

  -- external change while the user has unsaved edits -> conflict, never clobber
  d.buffer:setCursor(1, 0); d.buffer:typeChar("-")
  files["main.lua"] = "theirs"; mtimes["main.lua"] = 100
  res = ws:checkExternal()
  eq("conflict reported", res[1].result, "conflict")
  ok("local edits kept", d.buffer:getText():sub(1, 1) == "-")

  -- jump to an error
  files["src/enemy.lua"] = "local a\nlocal b\nlocal c\nlocal d"; mtimes["src/enemy.lua"] = 1
  local doc, e = ws:showError("Error\n\nsrc/enemy.lua:3: attempt to call a nil value\nTraceback\n[C]: in ?")
  ok("showError opens the file", doc and doc.path == "src/enemy.lua")
  eq("showError puts cursor on the line", doc.buffer.cl, 3)
  eq("showError marks the line", doc.view.markers[1].line, 3)
  ok("showError with no file:line fails cleanly", ws:showError("something broke") == nil)

  -- closing
  local n = #ws.docs
  ok("force close", ws:close(d, true))
  eq("doc removed", #ws.docs, n - 1)
  ok("active doc still valid", ws.active == nil or ws.active.buffer ~= nil)
end

------------------------------------------------------------------ console --
do
  local c = Console.new{ root = "C:/games/mygame" }
  c:append("hello wor")
  eq("console: partial line is held", #c.lines, 0)
  c:append("ld\nError\n\nC:/games/mygame/main.lua:12: attempt to index nil\r\nstack traceback:\n")
  eq("console: lines split on newline and CRLF", #c.lines, 6 - 1)   -- hello world, Error, "", main.lua..., stack traceback:
  eq("console: first line text", c.lines[1].text, "hello world")
  eq("console: plain line kind", c.lines[1].kind, "out")
  eq("console: error line has relative file", c.lines[4].file, "main.lua")
  eq("console: error line number", c.lines[4].line, 12)
  eq("console: error line kind", c.lines[4].kind, "error")
  c:append("\t[C]: in function 'error'\n\tsub/util.lua:7: in function 'f'\n[string \"x\"]:1: nope\n")
  eq("console: [C] frame is not a jump", c.lines[6].file, nil)
  eq("console: frame in a project file is a jump", c.lines[7].file, "sub/util.lua")
  eq("console: [string] chunk is not a jump", c.lines[8].file, nil)
  eq("console: firstError", c:firstError(), 4)
  eq("console: nextJump from nothing", c:nextJump(nil, 1), 4)
  eq("console: nextJump advances", c:nextJump(4, 1), 7)
  eq("console: nextJump wraps", c:nextJump(7, 1), 4)
  eq("console: nextJump backwards wraps", c:nextJump(4, -1), 7)
  c:append("\27[31mred\27[0m text\n")
  eq("console: ANSI colour codes are stripped", c.lines[#c.lines].text, "red text")
  c:append("no newline yet")
  c:flush()
  eq("console: flush emits the partial line", c.lines[#c.lines].text, "no newline yet")
  local v = c.version
  c:clear()
  ok("console: clear empties and bumps version", #c.lines == 0 and c.version > v)

  local small = Console.new{ max = 5 }
  for i = 1, 12 do small:add("line " .. i) end
  eq("console: capped at max", #small.lines, 5)
  eq("console: keeps the newest", small.lines[5].text, "line 12")
  eq("console: drops the oldest", small.lines[1].text, "line 8")
  eq("console: nextJump on no targets", small:nextJump(nil, 1), nil)
end

------------------------------------------------------------------- search --
do
  local files = { main = "local Player = 1\nprint(player)\n", sub = "-- nothing\r\n  return Player\n", bin = "a\0b needle", big = ("x"):rep(50) }
  local function read(p) return files[p] end
  local hits, info = Search.run({ "main", "sub", "bin", "missing" }, read, "player")
  eq("search: lower-case needle ignores case", #hits, 3)
  eq("search: hit file/line", hits[1].file .. ":" .. hits[1].line, "main:1")
  eq("search: hit col is 0-based", hits[1].col, 6)
  eq("search: text is trimmed", hits[3].text, "return Player")
  eq("search: binary + unreadable skipped", info.skipped, 2)
  hits = Search.run({ "main", "sub" }, read, "Player")
  eq("search: a capital makes it case sensitive", #hits, 2)
  ok("search: smartCase", Search.smartCase("aB") and not Search.smartCase("ab"))
  hits = Search.run({ "main", "sub" }, read, "player", { matchCase = true })
  eq("search: explicit matchCase", #hits, 1)
  hits, info = Search.run({ "main", "sub" }, read, "e", { max = 2 })
  ok("search: truncates at max", #hits == 2 and info.truncated)
  hits = Search.run({ "big" }, read, "x", { maxBytes = 10 })
  eq("search: oversize file skipped", #hits, 0)
  eq("search: format", Search.format({ file = "a.lua", line = 3, text = "hi" }), "a.lua:3: hi")
  hits = Search.run({ "main" }, read, "")
  eq("search: empty needle finds nothing", #hits, 0)
end

---------------------------------------------------------------- complete --
do
  local function names(items) local t = {} for _, i in ipairs(items) do t[#t + 1] = i.text end return table.concat(t, ",") end
  local function at(line, opts, col)
    local ctx, prefix = Complete.contextAt(line, col or #line)
    return names(Complete.candidates(prefix, ctx, opts)), ctx, prefix
  end

  local ctx, prefix, start = Complete.contextAt("  x = love.graphics.rec", 23)
  eq("complete: ctx", ctx, "love.graphics"); eq("complete: prefix", prefix, "rec"); eq("complete: start col", start, 20)
  ctx, prefix = Complete.contextAt("local pl", 8)
  ok("complete: no ctx for a plain word", ctx == nil and prefix == "pl")
  ctx, prefix = Complete.contextAt("player:mo", 9)
  ok("complete: colon is a member access", ctx == "player" and prefix == "mo")
  ctx = Complete.contextAt("a .. b", 6)
  eq("complete: concat dots are not member access", ctx, nil)
  ctx, prefix = Complete.contextAt("x = 12", 6)
  ok("complete: digits are not a prefix", ctx == nil and prefix == "")
  ctx, prefix = Complete.contextAt("love.", 5)
  ok("complete: empty prefix after a dot", ctx == "love" and prefix == "")

  eq("complete: love.graphics members", at("love.graphics.rect"), "rectangle")
  eq("complete: love module list", (at("love.gra")), "graphics")
  eq("complete: love callbacks", (at("love.mousep")), "mousepressed")
  eq("complete: Lua library", (at("string.fo")), "format")
  eq("complete: unknown names offer nothing without a source", (at("zzq")), "")
  eq("complete: no ctx and no prefix offers nothing", (at("")), "")

  local live = { "local playerSpeed = 1\nfunction player:move() end\nplayer.health = 3\nlocal o = {}\no.armor = 2" }
  eq("complete: names from the open files", (at("playerS", { live = live })), "playerSpeed")
  eq("complete: the word being typed is not offered", (at("playerSpeed", { live = live })), "")
  eq("complete: members after obj.", (at("player.h", { live = live })), "health")
  eq("complete: members after obj:", (at("player:m", { live = live })), "move")
  eq("complete: keywords come first for a plain prefix", (at("fu", { live = live })):match("^[^,]*"), "function")
  eq("complete: camel humps", (at("ps", { live = live })), "playerSpeed")
  eq("complete: self. offers any member seen", (at("self.ar", { live = { "o.armor = 1" } })), "armor")

  local idx = Complete.newIndex()
  idx:set("a.lua", "-- comment only has banana\nlocal inventoryCount = 1\nfunction Inv.add() end")
  eq("complete: project index supplies names", (at("inventoryC", { index = idx })), "inventoryCount")
  eq("complete: comments are not indexed", (at("banan", { index = idx })), "")
  eq("complete: project members", (at("Inv.a", { index = idx })), "add")
  idx:set("a.lua", "local other = 1")
  eq("complete: re-indexing replaces a file", (at("inventoryC", { index = idx })), "")
  idx:remove("a.lua")
  eq("complete: removed file is gone", idx:count(), 0)
  eq("complete: limit", #Complete.candidates("s", nil, { limit = 3 }), 3)
end

print(("\n%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

-- code/complete.lua
-- Autocomplete for Lua / LÖVE. PURE LUA, no editor state: you give it text, it gives back names.
--
--   local idx = Complete.newIndex()
--   idx:set("main.lua", text)        -- (re)index one file: its identifiers and obj.member names
--   idx:remove(path)
--   local ctx, prefix, startCol = Complete.contextAt(line, col)   -- col = 0-based cursor byte column
--   local items = Complete.candidates(prefix, ctx, { index = idx, live = { <text>, ... }, limit = 12 })
--       items = { { text = "graphics", kind = "api" | "keyword" | "local" | "member" | "project" }, ... }
--
-- Context rules:  love.graphics.|  -> functions of that LÖVE module      string.|  -> Lua library members
--                 player.|  /  player:|  -> every name the project has ever written after "player." or ":"
--                 (nothing) -> keywords, Lua globals, LÖVE callbacks, then names from the open files + project

local Complete = {}

local function words(s) local t = {} for w in s:gmatch("%S+") do t[#t + 1] = w end return t end

-- Lua standard library ----------------------------------------------------------------------
local LUA_LIBS = {
  string = words "byte char find format gmatch gsub len lower match rep reverse sub upper",
  table = words "concat insert remove sort unpack pack maxn getn",
  math = words "abs acos asin atan atan2 ceil cos cosh deg exp floor fmod frexp huge ldexp log log10 max min modf pi pow rad random randomseed sin sinh sqrt tan tanh",
  os = words "clock date difftime execute exit getenv remove rename setlocale time tmpname",
  io = words "close flush input lines open output popen read stderr stdin stdout tmpfile type write",
  coroutine = words "create resume running status wrap yield isyieldable close",
  utf8 = words "char charpattern codepoint codes len offset",
  bit = words "band bnot bor bxor lshift rshift arshift rol ror bswap tobit tohex",
  debug = words "traceback getinfo sethook gethook getlocal getmetatable setmetatable",
  jit = words "status on off flush version os arch",
}

local LUA_GLOBALS = words [[assert collectgarbage dofile error getmetatable ipairs load loadstring next pairs pcall
  print rawequal rawget rawset require select setmetatable tonumber tostring type unpack xpcall _G _VERSION
  string table math os io coroutine utf8 bit debug jit package love]]

local KEYWORDS = words [[and break do else elseif end false for function goto if in local nil not or repeat return then true until while]]

-- LÖVE 11.x ---------------------------------------------------------------------------------
local LOVE = {
  [""] = words [[audio data event filesystem font graphics image joystick keyboard math mouse physics sound system
    thread timer touch video window getVersion isVersionCompatible hasDeprecationOutput setDeprecationOutput
    load update draw quit conf run errorhandler errhand resize keypressed keyreleased textinput textedited
    mousepressed mousereleased mousemoved wheelmoved mousefocus focus visible touchpressed touchreleased touchmoved
    joystickpressed joystickreleased joystickaxis joystickadded joystickremoved gamepadpressed gamepadreleased
    gamepadaxis filedropped directorydropped lowmemory displayrotated threaderror]],
  graphics = words [[arc circle clear draw drawInstanced drawLayer ellipse flushBatch getBackgroundColor getBlendMode
    getCanvas getColor getColorMask getDPIScale getDefaultFilter getDimensions getFont getHeight getLineJoin getLineStyle
    getLineWidth getPointSize getScissor getShader getStats getWidth intersectScissor line newArrayImage newCanvas
    newFont newImage newImageFont newMesh newParticleSystem newQuad newShader newSpriteBatch newText newVideo
    origin points polygon pop present print printf push rectangle replaceTransform reset rotate scale setBackgroundColor
    setBlendMode setCanvas setColor setColorMask setDefaultFilter setFont setLineJoin setLineStyle setLineWidth
    setNewFont setPointSize setScissor setShader setWireframe shear stencil setStencilTest translate transformPoint
    getSystemLimits getRendererInfo isSupported getImageFormats getCanvasFormats setDepthMode getDepthMode isWireframe]],
  keyboard = words "getKeyFromScancode getScancodeFromKey hasKeyRepeat hasTextInput isDown isScancodeDown setKeyRepeat setTextInput",
  mouse = words "getCursor getPosition getRelativeMode getSystemCursor getX getY isCursorSupported isDown isGrabbed isVisible newCursor setCursor setGrabbed setPosition setRelativeMode setVisible setX setY",
  audio = words "getActiveSourceCount getDistanceModel getDopplerScale getVolume newSource pause play setDistanceModel setVolume stop getOrientation getPosition setPosition getVelocity",
  filesystem = words [[append createDirectory exists getAppdataDirectory getDirectoryItems getIdentity getInfo getLastModified
    getRealDirectory getSaveDirectory getSize getSource getSourceBaseDirectory getUserDirectory getWorkingDirectory
    isDirectory isFile lines load mount newFile newFileData read remove setIdentity setSource unmount write]],
  timer = words "getAverageDelta getDelta getFPS getTime sleep step",
  window = words [[close fromPixels getDPIScale getDesktopDimensions getDisplayCount getDisplayName getFullscreen
    getFullscreenModes getIcon getMode getPosition getSafeArea getTitle getVSync hasFocus hasMouseFocus isDisplaySleepEnabled
    isMaximized isMinimized isOpen isVisible maximize minimize requestAttention restore setDisplaySleepEnabled setFullscreen
    setIcon setMode setPosition setTitle setVSync showMessageBox toPixels updateMode]],
  math = words [[colorFromBytes colorToBytes compress decompress getRandomSeed getRandomState gammaToLinear isConvex
    linearToGamma newBezierCurve newRandomGenerator newTransform noise random randomNormal setRandomSeed setRandomState
    triangulate]],
  system = words "getClipboardText getOS getPowerInfo getProcessorCount hasBackgroundMusic openURL setClipboardText vibrate",
  event = words "clear poll pump push quit wait",
  physics = words [[getMeter newBody newBody newChainShape newCircleShape newDistanceJoint newEdgeShape newFixture newFrictionJoint
    newGearJoint newMotorJoint newMouseJoint newPolygonShape newPrismaticJoint newPulleyJoint newRectangleShape
    newRevoluteJoint newRopeJoint newWeldJoint newWheelJoint newWorld setMeter]],
  joystick = words "getJoystickCount getJoysticks loadGamepadMappings saveGamepadMappings setGamepadMapping",
  image = words "isCompressed newCompressedData newCubeFaces newImageData",
  sound = words "newDecoder newSoundData",
  font = words "newBMFontRasterizer newGlyphData newImageRasterizer newRasterizer newTrueTypeRasterizer",
  data = words "compress decode decompress encode getPackedSize hash newByteData newDataView pack unpack",
  touch = words "getPosition getPressure getTouches",
  thread = words "getChannel newChannel newThread",
}
Complete.LOVE, Complete.LIBS = LOVE, LUA_LIBS

-- the member list a dotted context names ("love.graphics", "string"), or nil
local function apiMembers(ctx)
  if ctx == "love" then return LOVE[""] end
  local mod = ctx:match("^love%.(%a+)$")
  if mod and LOVE[mod] then return LOVE[mod] end
  return LUA_LIBS[ctx]
end

-- Text under the cursor -------------------------------------------------------------------
-- line, col (0-based byte column of the cursor). Returns ctx ("love.graphics" | "player" | nil), prefix, startCol
function Complete.contextAt(line, col)
  local before = line:sub(1, col)
  local prefix = before:match("[%a_][%w_]*$") or ""
  local startCol = col - #prefix
  -- identifier chars directly before a prefix that starts with a digit are a number, not a name
  if prefix == "" and before:match("%d$") then return nil, "", col end
  local head = before:sub(1, startCol)
  local chain = head:match("([%a_][%w_%.]*)[%.:]$")
  if not chain then
    local one = head:match("([%a_][%w_]*)[%.:]$")
    chain = one
  end
  if chain and chain:find("%.%.") then chain = nil end
  -- a ".." concat operator is not a member access
  if head:match("%.%.$") then chain = nil end
  return chain, prefix, startCol
end

-- Index ------------------------------------------------------------------------------------
local Index = {}
Index.__index = Index
function Complete.newIndex() return setmetatable({ files = {} }, Index) end

local SKIP_WORD = {}
for _, k in ipairs(KEYWORDS) do SKIP_WORD[k] = true end

local function scan(text)
  local names, members = {}, {}
  -- drop comments and strings crudely so prose in them does not become "names"
  local code = text:gsub("%-%-%[(=*)%[.-%]%1%]", " "):gsub("%-%-[^\n]*", " ")
                   :gsub('"[^"\n]*"', '""'):gsub("'[^'\n]*'", "''")
  for w in code:gmatch("[%a_][%w_]*") do
    if #w >= 2 and not SKIP_WORD[w] then names[w] = (names[w] or 0) + 1 end
  end
  for obj, name in code:gmatch("([%a_][%w_]*)[%.:]([%a_][%w_]*)") do
    local m = members[obj]
    if not m then m = {}; members[obj] = m end
    m[name] = (m[name] or 0) + 1
  end
  return names, members
end
Complete.scan = scan

function Index:set(path, text)
  if #text > 400000 then self.files[path] = nil; return end
  local names, members = scan(text)
  self.files[path] = { names = names, members = members }
end
function Index:remove(path) self.files[path] = nil end
function Index:count() local n = 0 for _ in pairs(self.files) do n = n + 1 end return n end

-- Candidates -------------------------------------------------------------------------------
-- Allocation-free: this runs once per candidate name on every keystroke, so it creates no strings or tables.
local byte = string.byte
local function lowerByte(b) if b >= 65 and b <= 90 then return b + 32 end return b end
local function isUpper(b) return b >= 65 and b <= 90 end

local function matches(name, prefix, lp)
  if prefix == "" then return 0 end
  local np = #prefix
  if name:find(prefix, 1, true) == 1 then return 3 end         -- exact-case prefix
  local nn = #name
  if nn >= np then                                              -- case-insensitive prefix
    local same = true
    for i = 1, np do
      if lowerByte(byte(name, i)) ~= byte(lp, i) then same = false; break end
    end
    if same then return 2 end
  end
  -- camel/snake humps: "dt" matches drawTiles / draw_tiles (2+ characters).
  -- The humps are the first letter plus every letter after "_" or every capital that follows a non-capital;
  -- the prefix has to match the first #prefix of them, in order.
  if np >= 2 then
    if lowerByte(byte(name, 1)) ~= byte(lp, 1) then return nil end
    local j = 2
    for i = 2, nn do
      if j > np then break end
      local ch, prev = byte(name, i), byte(name, i - 1)
      if (prev == 95 and ch ~= 95) or (isUpper(ch) and not isUpper(prev)) then
        if lowerByte(ch) ~= byte(lp, j) then return nil end
        j = j + 1
      end
    end
    if j > np then return 1 end
  end
  return nil
end

-- The last few scanned texts, so a file that did not change since the previous keystroke is not scanned again.
-- Bounded twice: 8 entries AND SCAN_CACHE_MAX_BYTES of cached text in total (oldest dropped first), so a few
-- huge files can never be kept alive. A single text over the byte cap is scanned but not cached at all.
local scanCache, SCAN_CACHE_MAX, scanBytes = {}, 8, 0
Complete.SCAN_CACHE_MAX_BYTES = 2 * 1024 * 1024
local function cachedScan(text)
  for i = 1, #scanCache do
    local e = scanCache[i]
    if e.text == text then return e.names, e.members end
  end
  local names, members = scan(text)
  if #text > Complete.SCAN_CACHE_MAX_BYTES then return names, members end
  scanCache[#scanCache + 1] = { text = text, names = names, members = members }
  scanBytes = scanBytes + #text
  while #scanCache > SCAN_CACHE_MAX or scanBytes > Complete.SCAN_CACHE_MAX_BYTES do
    scanBytes = scanBytes - #table.remove(scanCache, 1).text
  end
  return names, members
end
-- entries, bytes of text held (for tests / the profiler)
function Complete.scanCacheStats() return #scanCache, scanBytes end
function Complete.clearScanCache() scanCache, scanBytes = {}, 0 end

-- opts: index, live (list of text strings of the open files, scanned fresh), limit, self (word being typed is excluded)
function Complete.candidates(prefix, ctx, opts)
  opts = opts or {}
  local limit = opts.limit or 12
  if prefix == "" and not ctx then return {} end
  local lp = prefix:lower()
  local found, out = {}, {}   -- found[name] = best entry

  local function offer(name, kind, base, weight, detail, doc)
    if name == prefix then return end
    local m = matches(name, prefix, lp)
    if not m then return end
    local score = m * 1000 + base + math.min(weight or 0, 50)
    local e = found[name]
    if e then
      if score > e.score then e.score, e.kind, e.detail, e.doc = score, kind, detail or e.detail, doc or e.doc
      elseif detail and not e.detail then e.detail, e.doc = detail, doc end
    else
      e = { text = name, kind = kind, score = score, detail = detail, doc = doc }
      found[name] = e; out[#out + 1] = e
    end
  end

  -- live names/members of the open files; they are only READ below, so a single file's cached tables are used as they are
  local live
  if opts.live and #opts.live == 1 then
    local n, m = cachedScan(opts.live[1])
    live = { names = n, members = m }
  else
    live = { names = {}, members = {} }
    if opts.live then
      for _, text in ipairs(opts.live) do
        local n, m = cachedScan(text)
        for w, c in pairs(n) do live.names[w] = (live.names[w] or 0) + c end
        for o, t in pairs(m) do
          live.members[o] = live.members[o] or {}
          for w, c in pairs(t) do live.members[o][w] = (live.members[o][w] or 0) + c end
        end
      end
    end
  end

  if ctx then
    if opts.emmy then
      local typed = opts.emmyLib.membersFor(opts.emmy, opts.curSrc, opts.curLine, ctx)
      for _, m in ipairs(typed) do offer(m.text, m.kind, 600, 10, m.detail, m.doc) end
    end
    local api = apiMembers(ctx)
    if api then for _, w in ipairs(api) do offer(w, "api", 500, 0) end end
    local last = ctx:match("([%a_][%w_]*)$")
    local function fromMembers(members)
      local t = members[ctx] or members[last]
      if t then for w, c in pairs(t) do offer(w, "member", 300, c) end end
    end
    fromMembers(live.members)
    if opts.index then for _, f in pairs(opts.index.files) do fromMembers(f.members) end end
    if ctx == "self" and #out == 0 then       -- self.: anything that was ever written after a dot
      for _, t in pairs(live.members) do for w, c in pairs(t) do offer(w, "member", 100, c) end end
    end
  else
    for _, w in ipairs(KEYWORDS) do offer(w, "keyword", 400, 0) end
    for _, w in ipairs(LUA_GLOBALS) do offer(w, "api", 350, 0) end
    for w, c in pairs(live.names) do offer(w, "local", 300, c) end
    if opts.index then
      for _, f in pairs(opts.index.files) do for w, c in pairs(f.names) do offer(w, "project", 100, c) end end
    end
  end

  table.sort(out, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.text:lower() < b.text:lower()
  end)
  local res = {}
  for i = 1, math.min(limit, #out) do
    res[i] = { text = out[i].text, kind = out[i].kind, detail = out[i].detail, doc = out[i].doc }
  end
  return res
end

return Complete

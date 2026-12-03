-- tests/test_emmylua.lua : pure-Lua EmmyLua / LuaCATS + LÖVE2D completion, signatures, hover, F12.
package.path = "./?.lua;./?/init.lua;" .. package.path

local passed, failed = 0, 0
local function eq(name, got, want)
  if got == want then passed = passed + 1
  else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(name, tostring(got), tostring(want))) end
end
local function ok(name, c) eq(name, not not c, true) end
local function has(name, text, needle) ok(name .. " (" .. tostring(needle) .. ")", tostring(text):find(needle, 1, true)) end

local code     = require("code")
local Complete = code.Complete
local EmmyLua  = code.EmmyLua

local playerSrc = table.concat({
  "--- Player entity",
  "---@class Player",
  "---@field hp number Current health",
  "---@field name string",
  "local Player = {}",
  "",
  "--- Deal damage to the player.",
  "---@param dmg number Amount of damage",
  "---@return number remaining",
  "function Player:hit(dmg)",
  "  self.hp = self.hp - dmg",
  "  return self.hp",
  "end",
  "",
  "return Player",
}, "\n") .. "\n"

local mainSrc = table.concat({
  "local sprite = love.graphics.newImage('hero.png')",
  "---@type Player",
  "local p = {}",
  "function love.draw()",
  "  love.graphics.draw(sprite, 10, 20)",
  "  p:hit(5)",
  "end",
}, "\n") .. "\n"

local idx = EmmyLua.newIndex()
EmmyLua.set(idx, "player.lua", playerSrc)
EmmyLua.set(idx, "main.lua", mainSrc)

-- 1. Class, fields, and methods
do
  local items = Complete.candidates("", "p", {
    index = Complete.newIndex(),
    emmy = idx, emmyLib = EmmyLua, curSrc = mainSrc, curLine = 6,
  })
  local byText = {}
  for _, it in ipairs(items) do byText[it.text] = it end
  ok("typed field hp suggested", byText.hp ~= nil)
  eq("field kind", byText.hp and byText.hp.kind, "field")
  eq("field detail", byText.hp and byText.hp.detail, "number")
  ok("typed method hit suggested", byText.hit ~= nil)
  eq("method kind", byText.hit and byText.hit.kind, "method")
end

-- 2. LOVE2D constructor type inference
do
  local members = EmmyLua.membersFor(idx, mainSrc, 4, "sprite")
  local byText = {}
  for _, m in ipairs(members) do byText[m.text] = m end
  ok("love.Image getDimensions inferred", byText.getDimensions ~= nil)
  ok("love.Image setFilter inferred", byText.setFilter ~= nil)
end

-- 3. `self` inside Player:hit
do
  local members = EmmyLua.membersFor(idx, playerSrc, 11, "self")
  local byText = {}
  for _, m in ipairs(members) do byText[m.text] = m end
  ok("self resolves to Player.hp", byText.hp ~= nil)
  ok("self resolves to Player:hit", byText.hit ~= nil)
end

-- 4. Signature hint inside call
do
  local line = "  love.graphics.draw(sprite, 10, "
  local sig = EmmyLua.signatureAt(idx, mainSrc, line, 5, #line)
  ok("signature found for love.graphics.draw", sig ~= nil)
  eq("signature activeParam counts commas", sig and sig.activeParam, 3)
  has("signature has drawable param", sig and sig.sig, "drawable")

  local line2 = "  p:hit("
  local sig2 = EmmyLua.signatureAt(idx, mainSrc, line2, 6, #line2)
  ok("signature found for p:hit", sig2 ~= nil)
  eq("p:hit return type", sig2 and sig2.ret, "number")
  has("p:hit doc", sig2 and sig2.doc, "Deal damage")
end

-- 5. Hover & Go-to-Definition (F12)
do
  local h = EmmyLua.hoverAt(idx, mainSrc, "  love.graphics.draw(sprite, 10, 20)", 5, 17)
  ok("hover on love.graphics.draw", h ~= nil)
  has("hover title", h and h.title, "love.graphics.draw")

  local def = EmmyLua.definitionAt(idx, mainSrc, "  p:hit(5)", 6, 5)
  ok("F12 definition found for p:hit", def ~= nil)
  eq("F12 jumps to player.lua", def and def.file, "player.lua")
  eq("F12 jumps to line 10", def and def.line, 10)
end

print(("test_emmylua: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

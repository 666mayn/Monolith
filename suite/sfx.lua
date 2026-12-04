local sfx = { enabled = true, volume = 0.6, typingMode = "mechanical" }

sfx.TYPING_MODES = {
  { id = "mechanical", name = "Mechanical", pitch = 2.00, gain = 0.72, isDefault = true },
  { id = "industrial", name = "Industrial", pitch = 1.00, gain = 0.80 },
  { id = "typewriter", name = "Typewriter", pitch = 0.65, gain = 0.80 },
}

local FILES = {
  typing       = { path = "assets/typing_clicks.ogg",              voices = 1, gain = 0.72, pitch = 2.00 },
  backspace    = { path = "assets/backspacing_clicks_popout.ogg",  voices = 1, gain = 0.8 },
  syntax       = { path = "assets/syntax_error_save.ogg",          voices = 2, gain = 1.0 },
  save         = { path = "assets/filesave.ogg",                   voices = 2, gain = 1.0 },
  delete       = { path = "assets/delete_close_error.ogg",         voices = 2, gain = 1.0 },
  hint         = { path = "assets/hintdismiss_popoutrehome.ogg",   voices = 2, gain = 1.0 },
  popout       = { path = "assets/backspacing_clicks_popout.ogg",  voices = 2, gain = 1.0 },
  popoutrehome = { path = "assets/hintdismiss_popoutrehome.ogg",   voices = 2, gain = 1.0 },
}

function sfx.setTypingMode(id)
  local chosen = sfx.TYPING_MODES[1]
  for _, m in ipairs(sfx.TYPING_MODES) do
    if m.id == id then chosen = m; break end
  end
  sfx.typingMode = chosen.id
  FILES.typing.pitch = chosen.pitch
  FILES.typing.gain  = chosen.gain
  return chosen
end

function sfx.typingModeInfo(id)
  id = id or sfx.typingMode
  for _, m in ipairs(sfx.TYPING_MODES) do
    if m.id == id then return m end
  end
  return sfx.TYPING_MODES[1]
end

local pools = {}      -- name -> { sources = {...}, next = 1 } | false (could not load: do not retry)

local function audioReady()
  return love and love.audio and love.audio.newSource and love.filesystem and love.filesystem.getInfo
end

local function load(name)
  local def = FILES[name]
  if not def then return false end
  if not audioReady() or not love.filesystem.getInfo(def.path) then return false end
  local ok, first = pcall(love.audio.newSource, def.path, "static")
  if not ok or not first then return false end
  local pool = { sources = { first }, next = 1 }
  for i = 2, def.voices do
    local okc, c = pcall(function() return first:clone() end)
    if okc and c then pool.sources[i] = c end
  end
  return pool
end

function sfx.play(name)
  if not sfx.enabled then return end
  local pool = pools[name]
  if pool == nil then pool = load(name); pools[name] = pool end
  if not pool then return end
  local def = FILES[name]
  local src = pool.sources[pool.next]
  pool.next = pool.next % #pool.sources + 1
  pcall(function()
    src:stop()
    src:setVolume(sfx.volume * (def.gain or 1))
    src:setPitch(def.pitch or 1)
    src:play()
  end)
end

function sfx.wrap(shell)
  return setmetatable({
    toast = function(text, secs, kind, quiet)
      if kind == "error" and not quiet then sfx.play("delete") end
      return shell.toast(text, secs, kind)
    end,
  }, {
    __index = shell,
    __newindex = function(_, k, v) shell[k] = v end,
  })
end

return sfx

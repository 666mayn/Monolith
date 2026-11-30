-- suite/themes.lua
-- The color themes shared by the Code page and the Map editor's surrounding UI
-- (Options > Suite Themes / Map Editor Themes). Onyx is the original look and is written out
-- exactly; the others are derived from a backdrop color + an accent.
--
--   themes.list                       { { id, name, code = {chrome, view}, map = {...} }, ... }
--   themes.byId(id) -> theme          (falls back to Onyx)
--   code: chrome = the Code page palette (tabs, bars, menus, panel), view = the editor's own palette
--   map:  the Map editor's PANEL colors only (header, panels, buttons, borders, the backdrop behind
--         them). The map itself (canvas, grid, tiles) is never part of a theme.

local themes = {}

local function clamp01(v) return math.max(0, math.min(1, v)) end
local function shade(c, add, a) return { clamp01(c[1] + add), clamp01(c[2] + add), clamp01(c[3] + add), a or 1 } end
local function scale(c, k, a) return { clamp01(c[1] * k), clamp01(c[2] * k), clamp01(c[3] * k), a or 1 } end

local function derive(bg, accent)
  return {
    code = {
      chrome = { bg = bg, tabActive = bg, tab = shade(bg, 0.025), bar = shade(bg, 0.010), menu = shade(bg, 0.035),
                 panel = scale(bg, 0.89), menuSel = accent, line = scale(accent, 0.87) },
      view = { bg = bg, gutter = scale(bg, 0.79), currentLine = shade(bg, 0.035),
               selection = scale(accent, 0.85, 0.65), bracketMatch = shade(accent, 0.12, 0.55) },
    },
    map = {
      backdrop = scale(bg, 0.89), header = scale(bg, 0.90), panel = shade(bg, 0.020),
      button = shade(bg, 0.075), hover = shade(bg, 0.135), border = shade(bg, 0.145),
      active = scale(accent, 0.87), primary = scale(accent, 1.20), primaryHover = scale(accent, 1.45),
    },
  }
end

local function make(id, name, bg, accent)
  local t = derive(bg, accent)
  t.id, t.name = id, name
  return t
end

local onyx = {
  id = "onyx", name = "Onyx",
  code = {
    chrome = { bg = { 0.095, 0.105, 0.135, 1 }, tabActive = { 0.095, 0.105, 0.135, 1 }, tab = { 0.12, 0.13, 0.17, 1 },
               bar = { 0.105, 0.115, 0.145, 1 }, menu = { 0.13, 0.145, 0.19, 1 }, panel = { 0.085, 0.092, 0.12, 1 },
               menuSel = { 0.22, 0.34, 0.60, 1 }, line = { 0.19, 0.30, 0.52, 1 } },
    view = { bg = { 0.095, 0.105, 0.135, 1 }, gutter = { 0.075, 0.083, 0.108, 1 }, currentLine = { 0.13, 0.145, 0.185, 1 },
             selection = { 0.18, 0.34, 0.62, 0.65 }, bracketMatch = { 0.35, 0.45, 0.70, 0.55 } },
  },
  map = {
    backdrop = { 0.085, 0.09, 0.115, 1 }, header = { 0.085, 0.092, 0.12, 1 }, panel = { 0.115, 0.125, 0.16, 1 },
    button = { 0.17, 0.19, 0.245, 1 }, hover = { 0.23, 0.26, 0.34, 1 }, border = { 0.24, 0.26, 0.33, 1 },
    active = { 0.19, 0.30, 0.52, 1 }, primary = { 0.20, 0.40, 0.72, 1 }, primaryHover = { 0.28, 0.50, 0.86, 1 },
  },
}

themes.list = {
  onyx,
  make("midnight", "Midnight", { 0.040, 0.060, 0.130, 1 }, { 0.20, 0.38, 0.80, 1 }),
  make("graphite", "Graphite", { 0.130, 0.130, 0.140, 1 }, { 0.40, 0.42, 0.48, 1 }),
  make("forest",   "Forest",   { 0.070, 0.110, 0.090, 1 }, { 0.20, 0.50, 0.35, 1 }),
  make("plum",     "Plum",     { 0.120, 0.080, 0.140, 1 }, { 0.50, 0.30, 0.62, 1 }),
  make("ember",    "Ember",    { 0.140, 0.090, 0.080, 1 }, { 0.68, 0.34, 0.22, 1 }),
}

function themes.byId(id)
  for _, t in ipairs(themes.list) do if t.id == id then return t end end
  return themes.list[1]
end

return themes

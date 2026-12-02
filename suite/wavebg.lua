-- suite/wavebg.lua
-- A faint, slowly moving "lined topography" wave pattern behind the Code editor's text. Used by the Code tool
-- ONLY (Map, UI and Build never call it, so they pay nothing).
--
-- All the work is done by the GPU:
--   * a small fragment shader draws the contour lines into a full-resolution canvas (at most ~30 times a second).
--     Each line is anti-aliased analytically (its distance in pixels is worked out from the field's slope), so the
--     lines stay smooth, even-width "noodles" instead of stair-stepped.
--   * that canvas is then stretched over the wanted rectangle with one textured quad, tinted with the active
--     theme's accent colour and a tiny alpha, so it blends into every theme.
-- The CPU does nothing per pixel and nothing at all while the pattern is off, while another tool is active, or when
-- the shader cannot be built (then every call is a silent no-op).
--
--   wavebg.setLevel("off" | "subtle" | "medium")   wavebg.level()   wavebg.levels
--   wavebg.draw(x, y, w, h, tint)                  draw the pattern over that rectangle (window coordinates)

local WaveBG = {}

WaveBG.levels = {
  { id = "off",    name = "Off",    alpha = 0 },
  { id = "subtle", name = "Subtle", alpha = 0.16 },
  { id = "medium", name = "Medium", alpha = 0.30 },
}
local level = "subtle"

local SCALE = 1                 -- canvas pixels = window pixels / SCALE (1 = full resolution; 2 = half, cheaper)
local LINE_PX = 2.2             -- line thickness in window pixels
local FPS = 30                  -- the canvas is redrawn at most this often; the stretched draw is every frame
local SPEED = 1.0               -- 1 = the calm default drift

local SRC = [[
extern number time;
extern vec2 res;                // window size in pixels
extern vec2 csize;              // canvas size in pixels
extern number lineW;            // line thickness in canvas pixels
extern number aa;               // half-width of the anti-aliased edge in canvas pixels
const float SPACING = 34.0;     // window pixels between two lines

// the height field: lines are its contours. sc = canvas pixel position.
float field(vec2 sc, float t) {
  vec2 q = sc / csize;                      // 0..1 over the whole window
  vec2 p = q * res / 700.0;
  float w = 0.0;
  w += sin(p.x * 2.3 + t * 0.35 + sin(p.y * 1.7 - t * 0.21) * 1.3) * 0.55;
  w += sin(p.x * 1.1 - p.y * 0.9 + t * 0.27) * 0.80;
  w += sin(p.x * 4.1 + p.y * 2.2 - t * 0.42) * 0.16;
  w += sin(p.y * 3.1 + sin(p.x * 1.4 + t * 0.18) * 1.1 - t * 0.15) * 0.30;
  return q.y * res.y / SPACING + w * 2.4;
}

vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
  float t = time;
  float f = field(sc, t);

  // how fast the field changes per canvas pixel: turns "distance in field units" into "distance in pixels",
  // so every line has the same smooth, anti-aliased width wherever it is (no stair-stepping)
  float g = length(vec2(field(sc + vec2(1.0, 0.0), t) - f, field(sc + vec2(0.0, 1.0), t) - f));
  g = max(g, 0.06);                         // flat spots of the field never turn into fat bands

  float d = abs(fract(f) - 0.5) / g;        // pixels from the middle of the nearest line
  float hw = lineW * 0.5;
  float l = 1.0 - smoothstep(hw - aa, hw + aa, d);

  // lines get lighter and darker across the picture
  vec2 p = (sc / csize) * res / 700.0;
  l *= 0.55 + 0.45 * sin(p.x * 0.9 + p.y * 0.6 - t * 0.10);

  return vec4(l, l, l, l);                  // premultiplied: white line, coverage in alpha
}
]]

-- Final composite: the lines are so faint that they only span a few of the 8-bit brightness levels, and that
-- quantisation shows up as stair-steps along every line. A hair of triangular noise (well under one level) added
-- just before the value is rounded turns those steps into a smooth gradient. Only line pixels get it.
local DITHER_SRC = [[
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
  vec4 t = Texel(tex, uv) * color;
  if (t.a > 0.0) {
    float n1 = fract(sin(dot(sc, vec2(12.9898, 78.233))) * 43758.5453);
    float n2 = fract(sin(dot(sc + 37.0, vec2(39.3468, 11.135))) * 24634.6345);
    t.rgb = max(t.rgb + (n1 + n2 - 1.0) / 255.0, 0.0);
  }
  return t;
}
]]

local shader, dither, canvas, quad
local cw, ch, winW, winH = 0, 0, 0, 0
local lastRender = -1
local broken = false

local function setup()
  if shader or broken then return not broken end
  if not (love and love.graphics and love.graphics.newShader and love.graphics.newCanvas) then broken = true; return false end
  local ok, s = pcall(love.graphics.newShader, SRC)
  if not ok then broken = true; print("[monolith] wave background off: " .. tostring(s)); return false end
  shader = s
  local okd, ds = pcall(love.graphics.newShader, DITHER_SRC)
  dither = okd and ds or nil            -- without it the lines are just a little less smooth
  return true
end

local function alphaOf()
  for _, l in ipairs(WaveBG.levels) do if l.id == level then return l.alpha end end
  return 0
end

function WaveBG.level() return level end
function WaveBG.setLevel(id)
  for _, l in ipairs(WaveBG.levels) do if l.id == id then level = id; return true end end
  return false
end
function WaveBG.on() return alphaOf() > 0 and not broken end

local function ensureCanvas(w, h)
  local nw, nh = math.max(8, math.floor(w / SCALE)), math.max(8, math.floor(h / SCALE))
  if canvas and nw == cw and nh == ch then winW, winH = w, h; return true end
  local ok, c = pcall(love.graphics.newCanvas, nw, nh)
  if not ok or not c then broken = true; canvas = nil; return false end
  c:setFilter("linear", "linear")
  canvas, cw, ch, winW, winH = c, nw, nh, w, h
  lastRender = -1
  return true
end

local function render(now)
  local g = love.graphics
  g.push("all")
  local ok, err = pcall(function()
    g.origin()
    g.setScissor()
    g.setCanvas(canvas)
    g.clear(0, 0, 0, 0)
    g.setBlendMode("replace")
    g.setShader(shader)
    shader:send("time", now * SPEED)
    shader:send("res", { winW, winH })
    shader:send("csize", { cw, ch })
    shader:send("lineW", LINE_PX / SCALE)
    shader:send("aa", 1.3 / SCALE)
    g.setColor(1, 1, 1, 1)
    g.rectangle("fill", 0, 0, cw, ch)
  end)
  g.pop()
  if not ok then broken = true; print("[monolith] wave background off: " .. tostring(err)) end
end

-- tint: { r, g, b } of the theme's accent. It is lifted a little toward white so a dark accent still shows.
function WaveBG.draw(x, y, w, h, tint)
  local a = alphaOf()
  if a <= 0 or broken or w <= 1 or h <= 1 then return end
  if not setup() then return end
  local g = love.graphics
  local ww, wh = g.getDimensions()
  if not ensureCanvas(ww, wh) then return end

  local now = love.timer.getTime()
  if lastRender < 0 or now - lastRender >= 1 / FPS then
    render(now)
    lastRender = now
    if broken then return end
  end

  tint = tint or { 0.5, 0.6, 0.9 }
  local r = tint[1] + (1 - tint[1]) * 0.35
  local gr = tint[2] + (1 - tint[2]) * 0.35
  local b = tint[3] + (1 - tint[3]) * 0.35

  local kx, ky = cw / winW, ch / winH
  if not quad then quad = g.newQuad(0, 0, 1, 1, cw, ch) end
  quad:setViewport(x * kx, y * ky, w * kx, h * ky, cw, ch)

  local pm, pa = g.getBlendMode()
  local prevShader = g.getShader()
  g.setBlendMode("alpha", "premultiplied")
  g.setColor(r * a, gr * a, b * a, a)
  if dither then g.setShader(dither) end
  g.draw(canvas, quad, x, y, 0, 1 / kx, 1 / ky)
  g.setShader(prevShader)
  g.setBlendMode(pm, pa)
  g.setColor(1, 1, 1, 1)
end

return WaveBG

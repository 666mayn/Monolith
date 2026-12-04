local Surfaces = {}

Surfaces.defaults = {
  { id = "default", label = "Default", color = { 0.55, 0.55, 0.58 } },   -- grey
}

Surfaces.types = {}
Surfaces.byId = {}

function Surfaces.setTypes(list)
  Surfaces.types, Surfaces.byId = {}, {}
  for i, t in ipairs(list or Surfaces.defaults) do
    local copy = { id = t.id, label = t.label or t.id, color = { t.color[1], t.color[2], t.color[3] }, index = i }
    Surfaces.types[i] = copy
    Surfaces.byId[copy.id] = copy
  end
end

Surfaces.setTypes(Surfaces.defaults)

function Surfaces.palette()
  local p = {}
  for i, t in ipairs(Surfaces.types) do
    p[i] = { name = t.label, surface = t.id, color = { t.color[1], t.color[2], t.color[3] }, solid = true }
  end
  return p
end

function Surfaces.find(palette, id)
  for i, d in ipairs(palette) do if d.surface == id then return i end end
end

return Surfaces

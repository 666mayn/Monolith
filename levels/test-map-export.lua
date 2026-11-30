-- g3d-mapedit map. Edit it with the editor; load it with mapedit.Map.load().
return {
  format = "g3d-mapedit", version = 1,
  name = "test-map-export",
  sky = {0.45, 0.62, 0.85},
  palette = {
    {name = "Default", color = {0.55, 0.55, 0.58}, solid = true},
  },
  chunks = {
    {0, 0, 0, {256,1,3840,0}},
  },
  entities = {
  },
}

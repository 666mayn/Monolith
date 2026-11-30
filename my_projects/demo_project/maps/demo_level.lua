-- g3d-mapedit map. Edit it with the editor; load it with mapedit.Map.load().
return {
  format = "g3d-mapedit", version = 1,
  name = "demo_level",
  sky = {0.1, 0.12, 0.18},
  palette = {
    {name = "Wall", color = {0.62, 0.34, 0.3}, solid = true, surface = "wall"},
    {name = "Floor", color = {0.34, 0.38, 0.46}, solid = true, surface = "floor"},
    {name = "Rug", color = {0.42, 0.3, 0.52}, solid = true, surface = "floor"},
    {name = "Bush", color = {0.28, 0.62, 0.34}, solid = false, surface = "ground"},
  },
  chunks = {
    {0, 0, 0, {17,2,1,3,1,2,1,3,1,2,1,3,1,2,1,3,10,2,1,3,1,2,1,3,1,2,1,3,10,2,1,3,1,2,1,3,1,2,1,3,1,2,1,3,10,2,1,3,1,2,1,3,1,2,1,3,10,2,1,3,1,2,1,3,1,2,1,3,1,2,1,3,152,2,16,0,17,1,2,0,3,1,7,0,4,1,2,0,1,1,9,0,1,1,1,0,2,1,2,0,3,1,7,0,4,1,8,0,1,1,6,0,1,1,8,0,1,1,6,0,1,1,8,0,11,1,1,0,5,1,6,0,1,1,8,0,1,1,3,0,4,1,4,0,2,1,8,0,2,1,4,0,2,1,8,0,2,1,8,0,1,1,3,0,4,1,15,0,1,1,8,0,1,1,6,0,16,1,3600,0}},
    {1, 0, 0, {10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,6,0,10,2,22,0,10,1,15,0,1,1,15,0,1,1,15,0,1,1,15,0,1,1,15,0,1,1,7,0,9,1,15,0,1,1,15,0,1,1,6,0,1,1,8,0,1,1,10,0,1,4,4,0,1,1,15,0,1,1,15,0,1,1,15,0,1,1,6,0,10,1,3606,0}},
  },
  entities = {
    {type = "pickup", name = "gem", x = 2.5, y = 12.5, z = 1, yaw = 0, props = {["amount"] = 10, ["item"] = "gem"}},
    {type = "pickup", name = "gem", x = 12.5, y = 12.5, z = 1, yaw = 0, props = {["amount"] = 10, ["item"] = "gem"}},
    {type = "pickup", name = "gem", x = 21.5, y = 12.5, z = 1, yaw = 0, props = {["amount"] = 10, ["item"] = "gem"}},
    {type = "pickup", name = "gem", x = 14.5, y = 9.5, z = 1, yaw = 0, props = {["amount"] = 10, ["item"] = "gem"}},
    {type = "pickup", name = "gem", x = 24.5, y = 7.5, z = 1, yaw = 0, props = {["amount"] = 10, ["item"] = "gem"}},
    {type = "player_start", name = "", x = 3.5, y = 5.5, z = 1, yaw = 0, props = {}},
    {type = "pickup", name = "gem", x = 4.5, y = 2.5, z = 1, yaw = 0, props = {["amount"] = 10, ["item"] = "gem"}},
    {type = "pickup", name = "gem", x = 9.5, y = 2.5, z = 1, yaw = 0, props = {["amount"] = 10, ["item"] = "gem"}},
    {type = "enemy_spawn", name = "guard", x = 21.5, y = 2.5, z = 1, yaw = 0, props = {["count"] = 1, ["enemy"] = "guard"}},
    {type = "enemy_spawn", name = "slime", x = 23.5, y = 2.5, z = 1, yaw = 0, props = {["count"] = 1, ["enemy"] = "slime"}},
    {type = "waypoint", name = "", x = 17.5, y = 4.5, z = 1, yaw = 0, props = {["order"] = 1, ["route"] = "patrol"}},
    {type = "waypoint", name = "", x = 22.5, y = 4.5, z = 1, yaw = 0, props = {["order"] = 2, ["route"] = "patrol"}},
    {type = "waypoint", name = "", x = 22.5, y = 1.5, z = 1, yaw = 0, props = {["order"] = 3, ["route"] = "patrol"}},
    {type = "waypoint", name = "", x = 17.5, y = 1.5, z = 1, yaw = 0, props = {["order"] = 4, ["route"] = "patrol"}},
  },
}

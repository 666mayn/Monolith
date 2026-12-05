local Backend = require("ai.backend")

local reqCh = love.thread.getChannel("monolith_ai_req")
local resCh = love.thread.getChannel("monolith_ai_res")

while true do
  local req = reqCh:demand()
  if req == "quit" or (type(req) == "table" and req.op == "quit") then
    break
  elseif type(req) == "table" then
    if req.op == "listModels" then
      local res = Backend.listModels(req.cfg)
      resCh:push({ id = req.id, op = "listModels", result = res })
    elseif req.op == "probeBackends" then
      local res = Backend.probeBackends(req.cfg)
      resCh:push({ id = req.id, op = "probeBackends", result = res })
    elseif req.op == "askFunction" then
      local res = Backend.askFunction(req.cfg, req.opts)
      resCh:push({ id = req.id, op = "askFunction", result = res })
    end
  end
end

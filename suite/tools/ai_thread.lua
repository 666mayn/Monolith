local Ollama = require("ai.ollama")

local reqCh = love.thread.getChannel("monolith_ai_req")
local resCh = love.thread.getChannel("monolith_ai_res")

while true do
  local req = reqCh:demand()
  if req == "quit" or (type(req) == "table" and req.op == "quit") then
    break
  elseif type(req) == "table" then
    if req.op == "listModels" then
      local res = Ollama.listModels(req.cfg)
      resCh:push({ id = req.id, op = "listModels", result = res })
    elseif req.op == "askFunction" then
      local res = Ollama.askFunction(req.cfg, req.opts)
      resCh:push({ id = req.id, op = "askFunction", result = res })
    end
  end
end

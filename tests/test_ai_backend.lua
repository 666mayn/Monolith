package.path = "./?.lua;./?/init.lua;" .. package.path

local passed, failed = 0, 0
local function eq(name, got, want)
  if got == want then
    passed = passed + 1
  else
    failed = failed + 1
    print(("FAIL  %s\n   got:  %s\n   want: %s"):format(name, tostring(got), tostring(want)))
  end
end
local function ok(name, cond) eq(name, not not cond, true) end
local function has(name, text, needle) ok(name .. " (" .. tostring(needle) .. ")", tostring(text):find(needle, 1, true)) end

local Json   = require("ai.json")
local Backend = require("ai.backend")

do
  local raw = Json.encode({ model = "qwen2.5-coder:7b", stream = false, prompt = "a\n\"b\"\\c" })
  local dec, err = Json.decode(raw)
  eq("json roundtrip no error", err, nil)
  eq("json roundtrip model", dec.model, "qwen2.5-coder:7b")
  eq("json roundtrip bool", dec.stream, false)
  eq("json roundtrip escapes", dec.prompt, "a\n\"b\"\\c")

  local arr = Json.decode('[1, 2.5, true, "hi", {"k":null}]')
  eq("json array len", #arr, 5)
  eq("json array float", arr[2], 2.5)
  eq("json array nested null", arr[5].k, nil)

  local u = Json.decode('{"s":"\\u0041\\u2713"}')
  eq("json unicode escape", u.s, "A\226\156\147")
end

do
  local seenReq
  local cfg = {
    url = "http://127.0.0.1:11434/",
    transport = function(req)
      seenReq = req
      return 200, Json.encode({
        models = {
          { name = "qwen2.5-coder:7b" },
          { name = "llama3.2:3b" },
        },
      })
    end,
  }
  local res = Backend.listModels(cfg)
  eq("listModels normalizes trailing slash", seenReq.url, "http://127.0.0.1:11434/api/tags")
  eq("listModels method", seenReq.method, "GET")
  eq("listModels ok", res.ok, true)
  eq("listModels count", #res.models, 2)
  eq("listModels first", res.models[1], "qwen2.5-coder:7b")
end

do
  local res = Backend.listModels({
    transport = function() return nil, nil, "connection refused" end,
  })
  eq("offline returns ok=false", res.ok, false)
  has("offline error mentions unreachable", res.error, "unreachable")
end

do
  local src = table.concat({
    "local M = {}",
    "function M.alpha(x)",
    "  return x + 1",
    "end",
    "function M.beta(y)",
    "  return y * 2",
    "end",
    "return M",
  }, "\n") .. "\n"

  local requests = {}
  local cfg = {
    url = "http://127.0.0.1:11434",
    model = "qwen2.5-coder:7b",
    transport = function(req)
      requests[#requests + 1] = Json.decode(req.body)
      return 200, Json.encode({
        model = "qwen2.5-coder:7b",
        response = "Here is the update:\n```lua\nfunction M.alpha(x)\n  return x + 10\nend\n```",
        context = { 1, 2, 3, 4 }, -- Ollama returns a context array; our hook MUST NOT reuse it
        prompt_eval_count = 42,
        eval_count = 18,
      })
    end,
  }

  local state = Backend.newState()
  local r1 = Backend.askFunction(cfg, {
    src = src,
    line = 3, -- inside M.alpha
    file = "player.lua",
    instruction = "Add 10 instead of 1",
  }, state)

  eq("askFunction ok", r1.ok, true)
  eq("askFunction cleared flag", r1.cleared, true)
  eq("state cleared after call", state.cleared, true)
  eq("state context nil after call", state.context, nil)
  eq("state context_tokens 0 after call", state.context_tokens, 0)
  eq("state requests_sent incremented", state.requests_sent, 1)
  eq("payload stream=false", requests[1].stream, false)
  eq("payload has NO carried context", requests[1].context, nil)
  has("prompt contains M.alpha", requests[1].prompt, "function M.alpha(x)")
  eq("prompt does NOT contain M.beta", requests[1].prompt:find("M.beta", 1, true), nil)
  ok("extracted lua code block", r1.code ~= nil)

  local r2 = Backend.askFunction(cfg, {
    src = src,
    line = 6, -- inside M.beta
    file = "player.lua",
    instruction = "Explain",
  }, state)
  eq("second call ok", r2.ok, true)
  eq("second call has NO carried context", requests[2].context, nil)
  has("second prompt contains M.beta", requests[2].prompt, "function M.beta(y)")
  eq("second prompt does NOT contain M.alpha", requests[2].prompt:find("M.alpha", 1, true), nil)
  eq("state cleared after second call", state.cleared, true)

  local patched, perr = Backend.applyPatch(src, r1.range, r1.code, "player.lua")
  eq("applyPatch no error", perr, nil)
  has("patched contains new body", patched, "return x + 10")
  has("patched keeps M.beta intact", patched, "function M.beta(y)")

  local badPatch, berr = Backend.applyPatch(src, r1.range, "function M.alpha(x)\n  return (", "player.lua")
  eq("bad syntax patch rejected", badPatch, nil)
  has("bad syntax error message", berr, "syntax check failed")
end

do
  local brokenSrc = table.concat({
    "function ok_fn()",
    "  return 1",
    "end",
    "function broken_fn(x)",
    "  if x then",
    "    return 2",
    "  end",
    "",
    "function after_fn()",
    "  return 3",
    "end",
  }, "\n") .. "\n"

  local sentPrompt
  local res = Backend.askFunction({
    model = "qwen2.5-coder:7b",
    transport = function(req)
      sentPrompt = Json.decode(req.body).prompt
      return 200, Json.encode({ response = "Missing end." })
    end,
  }, {
    src = brokenSrc,
    errmsg = "main.lua:11: 'end' expected (to close 'function' at line 4) near '<eof>'",
    instruction = "Fix the syntax error",
  })
  eq("repair_range ask ok", res.ok, true)
  has("repair prompt includes broken_fn", sentPrompt, "function broken_fn(x)")
  eq("repair prompt excludes ok_fn", sentPrompt:find("ok_fn", 1, true), nil)

  local partialPatch, partialErr = Backend.applyPatch(
    brokenSrc,
    { line_start = 1, line_end = 3 },
    "function ok_fn()\n  return 42\nend",
    "main.lua"
  )
  eq("partial patch in broken file succeeds", partialErr, nil)
  has("partial patch updated ok_fn", partialPatch, "return 42")
end

do
  local AI = require("suite.tools.ai")
  eq("tool id", AI.id, "ai")
  eq("tool title", AI.title, "AI Assistant")
  eq("tool has load", type(AI.load), "function")
  eq("tool has enter", type(AI.enter), "function")
  eq("tool has update", type(AI.update), "function")
  eq("tool has draw", type(AI.draw), "function")
  eq("tool has keypressed", type(AI.keypressed), "function")
  eq("tool has mousepressed", type(AI.mousepressed), "function")
  eq("tool has wheelmoved", type(AI.wheelmoved), "function")
  eq("tool has status", type(AI.status), "function")
  eq("tool has projectChanged", type(AI.projectChanged), "function")
  eq("tool has snapshot", type(AI.snapshot), "function")
  eq("tool has restore", type(AI.restore), "function")

  local snap = AI.snapshot()
  ok("snapshot returns table", type(snap) == "table")
  snap.promptText = "Check memory leak"
  snap.lastResult = { ok = true, reply = "Looks clean.", cleared = true }
  AI.restore(snap)
  local snap2 = AI.snapshot()
  eq("restore preserves promptText", snap2.promptText, "Check memory leak")
  eq("restore preserves lastResult reply", snap2.lastResult and snap2.lastResult.reply, "Looks clean.")
end

do
  eq("default model is none", Backend.DEFAULT_MODEL, "none")
  local called = false
  local res = Backend.generate({
    transport = function() called = true; return 200, "{}" end,
  }, "hi")
  eq("generate with none returns ok=false", res.ok, false)
  eq("generate with none does not hit transport", called, false)
  has("generate with none explains why", res.error, "No Ollama model selected")
end

do
  local src = table.concat({
    "local M = {}",
    "function M.one() return 1 end",
    "function M.two() return 2 end",
    "function M.three() return 3 end",
    "return M",
  }, "\n") .. "\n"

  local sentPrompt
  local cfg = {
    model = "qwen2.5-coder:14b",
    transport = function(req)
      sentPrompt = Json.decode(req.body).prompt
      return 200, Json.encode({
        response = "```lua\nfunction M.two() return 20 end\n```",
        prompt_eval_count = 80,
        eval_count = 15,
      })
    end,
  }

  local res = Backend.askFunction(cfg, {
    src = src,
    file = "m.lua",
    chunks = {
      { name = "M.one", line_start = 2, line_end = 2 },
      { name = "M.two", line_start = 3, line_end = 3 },
    },
    instruction = "Review both",
  })
  eq("multi-select ok", res.ok, true)
  eq("multi-select fn_count", res.fn_count, 2)
  eq("multi-select total_lines", res.total_lines, 2)
  has("multi-select prompt includes M.one", sentPrompt, "M.one")
  has("multi-select prompt includes M.two", sentPrompt, "M.two")
  eq("multi-select excludes M.three", sentPrompt:find("M.three", 1, true), nil)
  eq("multi-select matches returned patch range by name", res.range and res.range.name, "M.two")

  local bigLines = { "function big1()" }
  for i = 1, 70 do bigLines[#bigLines + 1] = "  local x = " .. i end
  bigLines[#bigLines + 1] = "end"
  bigLines[#bigLines + 1] = "function big2()"
  for i = 1, 70 do bigLines[#bigLines + 1] = "  local y = " .. i end
  bigLines[#bigLines + 1] = "end"
  local bigSrc = table.concat(bigLines, "\n") .. "\n"

  local rejected = Backend.askFunction(cfg, {
    src = bigSrc,
    chunks = {
      { name = "big1", line_start = 1, line_end = 72 },
      { name = "big2", line_start = 73, line_end = 144 },
    },
  })
  eq("multi-select over 120 lines rejected", rejected.ok, false)
  has("multi-select limit error message", rejected.error, "limit 120")

  local singleBig = Backend.askFunction(cfg, {
    src = bigSrc,
    chunks = { { name = "big1", line_start = 1, line_end = 72 } },
    lineLimit = 50,
  })
  eq("single function over limit still allowed", singleBig.ok, true)
end

do
  eq("auditPath in subdir", Backend.auditPath("scripts/player.lua"), "scripts/player-Audit.txt")
  eq("auditPath at root", Backend.auditPath("main.lua"), "main-Audit.txt")

  local rep = Backend.formatAuditReport("scripts/player.lua", "qwen2.5-coder:14b", {
    { name = "Player.hit", line_start = 10, line_end = 15, ok = true, reply = "Looks clean." },
    { name = "Player.die", line_start = 17, line_end = 22, ok = false, error = "timeout" },
  }, "2026-12-03 01:20:00")
  has("audit header has file", rep, "scripts/player.lua")
  has("audit header has model", rep, "qwen2.5-coder:14b")
  has("audit entry 1", rep, "[1/2] Player.hit (lines 10-15)")
  has("audit entry 1 reply", rep, "Looks clean.")
  has("audit entry 2 error", rep, "ERROR: timeout")
end

do
  local seenUrl
  local janRes = Backend.listModels({
    url = "http://127.0.0.1:1337/v1",
    transport = function(req)
      seenUrl = req.url
      return 200, Json.encode({ data = { { id = "jan-v1-4b" }, { id = "qwen-coder" } } })
    end,
  })
  eq("jan listModels avoids double /v1", seenUrl, "http://127.0.0.1:1337/v1/models")
  eq("jan listModels ok", janRes.ok, true)
  eq("jan listModels backend name", janRes.backend, "Jan")
  eq("jan listModels count", #janRes.models, 2)
  eq("jan listModels first", janRes.models[1], "jan-v1-4b")

  local seenChatUrl, seenBody
  local lmsRes = Backend.askFunction({
    url = "http://127.0.0.1:1234",
    model = "lmstudio-coder",
    transport = function(req)
      seenChatUrl = req.url
      seenBody = Json.decode(req.body)
      return 200, Json.encode({
        model = "lmstudio-coder",
        choices = { { message = { content = "```lua\nfunction f(x)\n  return x + 2\nend\n```" } } },
        usage = { prompt_tokens = 12, completion_tokens = 8 },
      })
    end,
  }, {
    src = "function f(x)\n  return x + 1\nend\n",
    line = 1,
    instruction = "Add 2",
  })
  eq("lmstudio chat completions url", seenChatUrl, "http://127.0.0.1:1234/v1/chat/completions")
  eq("lmstudio sends messages array", type(seenBody.messages), "table")
  eq("lmstudio askFunction ok", lmsRes.ok, true)
  eq("lmstudio askFunction tokens", lmsRes.eval_count, 8)
  has("lmstudio extracted lua block", lmsRes.code, "return x + 2")

  local probeRes = Backend.probeBackends({
    transport = function(req)
      if req.url == "http://127.0.0.1:1337/v1/models" then
        return 200, Json.encode({ data = { { id = "jan-model" } } })
      end
      return nil, nil, "connection refused"
    end,
  })
  eq("probeBackends ok", probeRes.ok, true)
  eq("probeBackends detects Jan", probeRes.backend, "Jan")
  eq("probeBackends url", probeRes.url, "http://127.0.0.1:1337")
  eq("probeBackends model", probeRes.models[1], "jan-model")

  local timeoutRes = Backend.askFunction({
    url = "http://127.0.0.1:1234",
    model = "qwen3.5-27b:2",
    transport = function() return nil, nil, "timeout" end,
  }, {
    src = "function f(x)\n  return x + 1\nend\n",
    line = 1,
    instruction = "Explain",
  })
  eq("timeout ok=false", timeoutRes.ok, false)
  has("timeout reports Local AI Backend Timeout", timeoutRes.error, "Local AI Backend Timeout (LM Studio)")
end

print(("test_ai_backend: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

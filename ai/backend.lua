local Chunker = require("ai.chunker")
local Json    = require("ai.json")

local Backend = {}

Backend.DEFAULT_URL        = "http://127.0.0.1:11434"
Backend.DEFAULT_MODEL      = "none"
Backend.DEFAULT_TIMEOUT    = 300
Backend.DEFAULT_LINE_LIMIT = 120
Backend.DEFAULT_SYSTEM     =
  "You are a concise Lua and LOVE2D coding assistant inside Monolith. " ..
  "You are given one or a small set of Lua functions at a time with no prior conversation history. " ..
  "If you return modified code, wrap the complete updated function in a single ```lua code block."

Backend.BACKENDS = {
  { id = "ollama",    name = "Ollama",    url = "http://127.0.0.1:11434", api = "ollama" },
  { id = "llamacpp",  name = "llama.cpp", url = "http://127.0.0.1:8080",  api = "openai" },
  { id = "jan",       name = "Jan",       url = "http://127.0.0.1:1337",  api = "openai" },
  { id = "lmstudio",  name = "LM Studio", url = "http://127.0.0.1:1234",  api = "openai" },
  { id = "localai",   name = "LocalAI",   url = "http://127.0.0.1:8080",  api = "openai" },
  { id = "vllm",      name = "vLLM",      url = "http://127.0.0.1:8000",  api = "openai" },
  { id = "koboldcpp", name = "KoboldCpp", url = "http://127.0.0.1:5001",  api = "openai" },
  { id = "gpt4all",   name = "GPT4All",   url = "http://127.0.0.1:4891",  api = "openai" },
}

function Backend.backendById(id)
  if type(id) ~= "string" then return nil end
  for _, b in ipairs(Backend.BACKENDS) do
    if b.id == id then return b end
  end
  return nil
end

function Backend.detectBackend(cfg)
  if cfg and cfg.backend and cfg.backend ~= "" and cfg.backend ~= "auto" then
    local b = Backend.backendById(cfg.backend)
    if b then return b end
  end
  local u = tostring((cfg and cfg.url) or Backend.DEFAULT_URL):lower()
  local port = u:match(":(%d+)")
  if port then
    for _, b in ipairs(Backend.BACKENDS) do
      if b.url:match(":(%d+)") == port then return b end
    end
  end
  if u:match("/v1/?$") then
    return { id = "openai", name = "Local AI", url = u, api = "openai" }
  end
  return Backend.BACKENDS[1]
end

local function normalizeUrl(url)
  local u = tostring(url or Backend.DEFAULT_URL):match("^%s*(.-)%s*$")
  if u == "" then u = Backend.DEFAULT_URL end
  return (u:gsub("/+$", ""))
end

local function openaiPath(baseUrl, sub)
  if baseUrl:match("/v1$") then return sub end
  return "/v1" .. sub
end

local function defaultTransport(req)
  local okHttp, http = pcall(require, "socket.http")
  local okLtn, ltn12 = pcall(require, "ltn12")
  if not okHttp or not okLtn then
    return nil, nil, "LuaSocket (socket.http / ltn12) is not available"
  end

  local prevTimeout = http.TIMEOUT
  http.TIMEOUT = req.timeout or Backend.DEFAULT_TIMEOUT

  local chunks = {}
  local headers = {}
  local source
  if req.body ~= nil then
    headers["Content-Type"]   = "application/json"
    headers["Content-Length"] = tostring(#req.body)
    source = ltn12.source.string(req.body)
  end

  local ok, status, _, statusLine = http.request{
    url     = req.url,
    method  = req.method or "GET",
    headers = headers,
    source  = source,
    sink    = ltn12.sink.table(chunks),
  }

  http.TIMEOUT = prevTimeout

  if not ok then
    return nil, nil, tostring(status or "connection failed")
  end
  return tonumber(status) or 0, table.concat(chunks), statusLine
end

local function requestJson(cfg, method, path, payload, label)
  local transport = (cfg and cfg.transport) or defaultTransport
  local url = normalizeUrl(cfg and cfg.url) .. path
  local body = payload ~= nil and Json.encode(payload) or nil
  local name = label or Backend.detectBackend(cfg).name
  local status, raw, err = transport{
    method  = method,
    url     = url,
    body    = body,
    timeout = (cfg and cfg.timeout) or Backend.DEFAULT_TIMEOUT,
  }
  if not status then
    if tostring(err):lower():find("timeout", 1, true) then
      return nil, ("Local AI Backend Timeout (%s)"):format(name)
    end
    return nil, name .. " unreachable: " .. tostring(err)
  end
  if status < 200 or status >= 300 then
    local detail = raw and raw ~= "" and (": " .. raw:sub(1, 200)) or ""
    return nil, ("%s HTTP %d%s"):format(name, status, detail)
  end
  local decoded, derr = Json.decode(raw or "")
  if not decoded then
    return nil, ("Invalid JSON from %s: %s"):format(name, tostring(derr))
  end
  return decoded
end

function Backend.newState()
  return {
    active_chunk   = nil,
    context_tokens = 0,
    cleared        = true,
    requests_sent  = 0,
  }
end

function Backend.clearContext(state)
  if type(state) ~= "table" then return end
  state.context        = nil
  state.context_tokens = 0
  state.cleared        = true
end

function Backend.listModels(cfg)
  local backend = Backend.detectBackend(cfg)
  local base = normalizeUrl(cfg and cfg.url)
  local path = backend.api == "openai" and openaiPath(base, "/models") or "/api/tags"
  local data, err = requestJson(cfg, "GET", path)
  if not data then return { ok = false, error = err, models = {}, backend = backend.name, backend_id = backend.id } end
  local models = {}
  if type(data.models) == "table" then
    for _, m in ipairs(data.models) do
      if type(m) == "table" and type(m.name) == "string" then
        models[#models + 1] = m.name
      end
    end
  elseif type(data.data) == "table" then
    for _, m in ipairs(data.data) do
      if type(m) == "table" and type(m.id) == "string" then
        models[#models + 1] = m.id
      end
    end
  end
  return { ok = true, models = models, backend = backend.name, backend_id = backend.id }
end

function Backend.probeBackends(cfg)
  local timeout = (cfg and cfg.probeTimeout) or 1
  local transport = cfg and cfg.transport
  local online = {}
  local seenUrls = {}
  for _, b in ipairs(Backend.BACKENDS) do
    if not seenUrls[b.url] then
      seenUrls[b.url] = true
      local res = Backend.listModels({
        url = b.url,
        backend = b.id,
        timeout = timeout,
        transport = transport,
      })
      if res.ok then
        online[#online + 1] = {
          id = b.id,
          name = b.name,
          url = b.url,
          models = res.models or {},
        }
      end
    end
  end
  if #online == 0 then
    return { ok = false, error = "No local AI backends reachable", models = {}, online = {} }
  end
  local first = online[1]
  return {
    ok = true,
    backend = first.name,
    backend_id = first.id,
    url = first.url,
    models = first.models,
    online = online,
  }
end

function Backend.generate(cfg, prompt, system)
  local backend = Backend.detectBackend(cfg)
  local model = (cfg and cfg.model and cfg.model ~= "") and cfg.model or Backend.DEFAULT_MODEL
  if model == "none" then
    return { ok = false, error = "No " .. backend.name .. " model selected (ping / models or set a model)", model = model }
  end
  local sys = system ~= nil and system or (cfg and cfg.system) or Backend.DEFAULT_SYSTEM
  if backend.api == "openai" then
    local base = normalizeUrl(cfg and cfg.url)
    local payload = {
      model = model,
      messages = {
        { role = "system", content = sys },
        { role = "user", content = tostring(prompt or "") },
      },
      stream = false,
    }
    local data, err = requestJson(cfg, "POST", openaiPath(base, "/chat/completions"), payload)
    if not data then return { ok = false, error = err, model = model } end
    if data.error then
      local emsg = type(data.error) == "table" and (data.error.message or "error") or tostring(data.error)
      return { ok = false, error = emsg, model = model }
    end
    local choice = type(data.choices) == "table" and data.choices[1] or nil
    local reply = choice and ((choice.message and choice.message.content) or choice.text) or ""
    local usage = type(data.usage) == "table" and data.usage or {}
    return {
      ok                = true,
      reply             = tostring(reply),
      model             = data.model or model,
      prompt_eval_count = tonumber(usage.prompt_tokens) or 0,
      eval_count        = tonumber(usage.completion_tokens) or 0,
    }
  end
  local payload = {
    model  = model,
    prompt = tostring(prompt or ""),
    system = sys,
    stream = false,
  }
  local data, err = requestJson(cfg, "POST", "/api/generate", payload)
  if not data then return { ok = false, error = err, model = model } end
  if data.error then return { ok = false, error = tostring(data.error), model = model } end
  return {
    ok                = true,
    reply             = tostring(data.response or ""),
    model             = data.model or model,
    prompt_eval_count = tonumber(data.prompt_eval_count) or 0,
    eval_count        = tonumber(data.eval_count) or 0,
  }
end

function Backend.selectFunction(src, opts)
  if type(src) ~= "string" or src == "" then
    return nil, "source is empty"
  end
  opts = opts or {}
  if type(opts.chunk) == "table" and opts.chunk.line_start and opts.chunk.line_end then
    return opts.chunk, Chunker.text(src, opts.chunk)
  end
  if opts.errmsg and opts.errmsg ~= "" then
    local r = Chunker.repair_range(src, opts.errmsg)
    if r then return r, Chunker.text(src, r) end
  end
  if type(opts.line) == "number" then
    local c = Chunker.at(src, opts.line)
    if c then return c, Chunker.text(src, c) end
  end
  return nil, "no function found at target"
end

function Backend.selectFunctions(src, opts)
  if type(src) ~= "string" or src == "" then
    return nil, "source is empty"
  end
  opts = opts or {}
  if type(opts.chunks) == "table" and #opts.chunks > 0 then
    local limit = tonumber(opts.lineLimit) or Backend.DEFAULT_LINE_LIMIT
    local items, totalLines = {}, 0
    for _, r in ipairs(opts.chunks) do
      if type(r) == "table" and r.line_start and r.line_end then
        local text = Chunker.text(src, r)
        local n = (r.line_end - r.line_start + 1)
        totalLines = totalLines + n
        items[#items + 1] = { range = r, text = text, lines = n }
      end
    end
    if #items == 0 then return nil, "no valid function ranges selected" end
    if #items > 1 and limit > 0 and totalLines > limit then
      return nil, ("selected functions total %d lines (limit %d)"):format(totalLines, limit)
    end
    return items, totalLines
  end

  local r, textOrErr = Backend.selectFunction(src, opts)
  if not r then return nil, textOrErr end
  local n = (r.line_end - r.line_start + 1)
  return { { range = r, text = textOrErr, lines = n } }, n
end

function Backend.buildPromptMulti(opts, items)
  local parts = {}
  local fileLabel = opts.file and opts.file ~= "" and opts.file or "script.lua"
  if #items == 1 then
    local r = items[1].range
    local fnName = (r.chunk and r.chunk.name) or r.name or "(function)"
    parts[#parts + 1] = ("File: %s | Function: %s (lines %d-%d)")
      :format(fileLabel, fnName, r.line_start, r.line_end)
    if opts.errmsg and opts.errmsg ~= "" then
      parts[#parts + 1] = "Error: " .. tostring(opts.errmsg)
    end
    parts[#parts + 1] = ""
    parts[#parts + 1] = "```lua"
    parts[#parts + 1] = items[1].text
    parts[#parts + 1] = "```"
  else
    parts[#parts + 1] = ("File: %s | Selected Functions (%d):"):format(fileLabel, #items)
    parts[#parts + 1] = ""
    parts[#parts + 1] = "```lua"
    for i, item in ipairs(items) do
      local r = item.range
      local fnName = (r.chunk and r.chunk.name) or r.name or "(function)"
      if i > 1 then parts[#parts + 1] = "" end
      parts[#parts + 1] = ("-- [%d/%d] %s (lines %d-%d)"):format(i, #items, fnName, r.line_start, r.line_end)
      parts[#parts + 1] = item.text
    end
    parts[#parts + 1] = "```"
  end
  parts[#parts + 1] = ""
  parts[#parts + 1] = "Task: " .. (opts.instruction and opts.instruction ~= "" and opts.instruction or "Explain this code and flag any bugs.")
  return table.concat(parts, "\n")
end

function Backend.buildPrompt(opts, range, fnText)
  return Backend.buildPromptMulti(opts, { { range = range, text = fnText } })
end

function Backend.extractLuaBlock(text)
  if type(text) ~= "string" then return nil end
  local code = text:match("```[lL][uU][aA]%s*\r?\n(.-)\r?\n```")
    or text:match("```%s*\r?\n(.-)\r?\n```")
  if not code then return nil end
  return (code:gsub("^%s*\n", ""):gsub("\n%s*$", ""))
end

local function matchPatchRange(items, code)
  if #items == 1 then return items[1].range end
  if not code then return nil end
  local firstLine = code:match("^[^\r\n]+") or ""
  local fnName = firstLine:match("function%s+([%w_%.%:]+)%s*%(")
  if not fnName then return nil end
  local match
  for _, item in ipairs(items) do
    local name = (item.range.chunk and item.range.chunk.name) or item.range.name
    if name == fnName then
      if match then return nil end -- ambiguous
      match = item.range
    end
  end
  return match
end

function Backend.askFunction(cfg, opts, state)
  opts = opts or {}
  local items, totalOrErr = Backend.selectFunctions(opts.src, opts)
  if not items then
    Backend.clearContext(state)
    return { ok = false, error = totalOrErr, cleared = true }
  end

  local primaryRange = items[1].range
  if type(state) == "table" then
    state.active_chunk   = primaryRange
    state.cleared        = false
    state.requests_sent  = (state.requests_sent or 0) + 1
  end

  local prompt = Backend.buildPromptMulti(opts, items)
  local res    = Backend.generate(cfg, prompt, opts.system)

  Backend.clearContext(state)

  if not res.ok then
    return { ok = false, error = res.error, model = res.model, range = primaryRange, cleared = true }
  end

  local code = Backend.extractLuaBlock(res.reply)
  return {
    ok                = true,
    reply             = res.reply,
    code              = code,
    range             = matchPatchRange(items, code),
    fn_text           = items[1].text,
    fn_count          = #items,
    total_lines       = totalOrErr,
    model             = res.model,
    prompt_eval_count = res.prompt_eval_count,
    eval_count        = res.eval_count,
    cleared           = true,
  }
end

function Backend.applyPatch(src, range, newCode, filename)
  if type(newCode) ~= "string" or newCode == "" then
    return nil, "replacement code is empty"
  end
  local patched, err = Chunker.splice(src, range, newCode)
  if not patched then return nil, err end
  local loader = loadstring or load
  local fn, serr = loader(patched, "=" .. (filename or "chunk"))
  if fn then return patched end
  local origFn = loader(src, "=" .. (filename or "chunk"))
  if not origFn then
    local chunkFn = loader(newCode, "=" .. (filename or "chunk"))
    if chunkFn then return patched end
  end
  return nil, "syntax check failed: " .. tostring(serr)
end

function Backend.auditPath(filePath)
  local p = tostring(filePath or "script.lua"):gsub("\\", "/")
  local stem = p:match("^(.*)%.[^/%.]+$") or p
  return stem .. "-Audit.txt"
end

function Backend.formatAuditReport(filePath, model, entries, timestamp)
  local out = {
    "Monolith AI File Audit: " .. tostring(filePath or "(unknown)"),
    ("Model: %s  |  Functions: %d  |  Date: %s"):format(
      tostring(model or "unknown"),
      #(entries or {}),
      tostring(timestamp or os.date("%Y-%m-%d %H:%M:%S"))
    ),
    "Context policy: single-function isolation (context cleared after every function)",
    "",
  }
  for i, e in ipairs(entries or {}) do
    out[#out + 1] = "================================================================"
    out[#out + 1] = ("[%d/%d] %s (lines %s-%s)"):format(
      i, #entries,
      tostring(e.name or "function"),
      tostring(e.line_start or "?"),
      tostring(e.line_end or "?")
    )
    out[#out + 1] = "----------------------------------------------------------------"
    if e.ok then
      out[#out + 1] = tostring(e.reply or "")
    else
      out[#out + 1] = "ERROR: " .. tostring(e.error or "unknown error")
    end
    out[#out + 1] = ""
  end
  return table.concat(out, "\n")
end

return Backend

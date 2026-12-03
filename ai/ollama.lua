-- ai/ollama.lua
-- Clean, stateless-per-function Ollama HTTP hook for Monolith.
-- Pure Lua (uses LuaSocket when no custom `transport` is supplied).
--
-- Design:
--   * Sends ONE Lua function at a time (extracted via ai/chunker.lua).
--   * Never carries `context` across requests: every call starts fresh and
--     clears local context state immediately after completion.
--   * Extracts ```lua ... ``` blocks and validates syntax before splicing back.

local Chunker = require("ai.chunker")
local Json    = require("ai.json")

local Ollama = {}

Ollama.DEFAULT_URL        = "http://127.0.0.1:11434"
Ollama.DEFAULT_MODEL      = "none"
Ollama.DEFAULT_TIMEOUT    = 60
Ollama.DEFAULT_LINE_LIMIT = 120
Ollama.DEFAULT_SYSTEM     =
  "You are a concise Lua and LOVE2D coding assistant inside Monolith. " ..
  "You are given one or a small set of Lua functions at a time with no prior conversation history. " ..
  "If you return modified code, wrap the complete updated function in a single ```lua code block."

local function normalizeUrl(url)
  local u = tostring(url or Ollama.DEFAULT_URL):match("^%s*(.-)%s*$")
  if u == "" then u = Ollama.DEFAULT_URL end
  return (u:gsub("/+$", ""))
end

local function defaultTransport(req)
  local okHttp, http = pcall(require, "socket.http")
  local okLtn, ltn12 = pcall(require, "ltn12")
  if not okHttp or not okLtn then
    return nil, nil, "LuaSocket (socket.http / ltn12) is not available"
  end

  local prevTimeout = http.TIMEOUT
  http.TIMEOUT = req.timeout or Ollama.DEFAULT_TIMEOUT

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

local function requestJson(cfg, method, path, payload)
  local transport = (cfg and cfg.transport) or defaultTransport
  local url = normalizeUrl(cfg and cfg.url) .. path
  local body = payload ~= nil and Json.encode(payload) or nil
  local status, raw, err = transport{
    method  = method,
    url     = url,
    body    = body,
    timeout = (cfg and cfg.timeout) or Ollama.DEFAULT_TIMEOUT,
  }
  if not status then
    return nil, "Ollama unreachable: " .. tostring(err)
  end
  if status < 200 or status >= 300 then
    local detail = raw and raw ~= "" and (": " .. raw:sub(1, 200)) or ""
    return nil, ("Ollama HTTP %d%s"):format(status, detail)
  end
  local decoded, derr = Json.decode(raw or "")
  if not decoded then
    return nil, "Invalid JSON from Ollama: " .. tostring(derr)
  end
  return decoded
end

------------------------------------------------------------------ context --

function Ollama.newState()
  return {
    active_chunk   = nil,
    context_tokens = 0,
    cleared        = true,
    requests_sent  = 0,
  }
end

-- Explicitly clear any per-request context state after a function is processed.
function Ollama.clearContext(state)
  if type(state) ~= "table" then return end
  state.context        = nil
  state.context_tokens = 0
  state.cleared        = true
end

---------------------------------------------------------------- endpoints --

-- GET /api/tags -> { ok = true, models = { "name1", ... } } or { ok = false, error = ... }
function Ollama.listModels(cfg)
  local data, err = requestJson(cfg, "GET", "/api/tags")
  if not data then return { ok = false, error = err, models = {} } end
  local models = {}
  if type(data.models) == "table" then
    for _, m in ipairs(data.models) do
      if type(m) == "table" and type(m.name) == "string" then
        models[#models + 1] = m.name
      end
    end
  end
  return { ok = true, models = models }
end

-- POST /api/generate with stream=false and NO `context` field (always fresh context).
function Ollama.generate(cfg, prompt, system)
  local model = (cfg and cfg.model and cfg.model ~= "") and cfg.model or Ollama.DEFAULT_MODEL
  if model == "none" then
    return { ok = false, error = "No Ollama model selected (ping /api/tags or set a model)", model = model }
  end
  local payload = {
    model  = model,
    prompt = tostring(prompt or ""),
    system = system ~= nil and system or (cfg and cfg.system) or Ollama.DEFAULT_SYSTEM,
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

--------------------------------------------------- single-function hook --

-- Resolve which single function range to send.
-- Priority: opts.chunk > opts.errmsg (repair_range) > opts.line (at).
function Ollama.selectFunction(src, opts)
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

-- Resolve one or more function ranges to send.
-- Supports opts.chunks (array of ranges, subject to opts.lineLimit) or single-function fallback.
function Ollama.selectFunctions(src, opts)
  if type(src) ~= "string" or src == "" then
    return nil, "source is empty"
  end
  opts = opts or {}
  if type(opts.chunks) == "table" and #opts.chunks > 0 then
    local limit = tonumber(opts.lineLimit) or Ollama.DEFAULT_LINE_LIMIT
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

  local r, textOrErr = Ollama.selectFunction(src, opts)
  if not r then return nil, textOrErr end
  local n = (r.line_end - r.line_start + 1)
  return { { range = r, text = textOrErr, lines = n } }, n
end

function Ollama.buildPromptMulti(opts, items)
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

function Ollama.buildPrompt(opts, range, fnText)
  return Ollama.buildPromptMulti(opts, { { range = range, text = fnText } })
end

-- Extract the first ```lua ... ``` (or ``` ... ```) fenced code block from a reply.
function Ollama.extractLuaBlock(text)
  if type(text) ~= "string" then return nil end
  local code = text:match("```[lL][uU][aA]%s*\r?\n(.-)\r?\n```")
    or text:match("```%s*\r?\n(.-)\r?\n```")
  if not code then return nil end
  return (code:gsub("^%s*\n", ""):gsub("\n%s*$", ""))
end

-- Match a returned ```lua block back to one of the sent ranges if unambiguous.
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

-- Send one or more functions to Ollama, then immediately clear context.
function Ollama.askFunction(cfg, opts, state)
  opts = opts or {}
  local items, totalOrErr = Ollama.selectFunctions(opts.src, opts)
  if not items then
    Ollama.clearContext(state)
    return { ok = false, error = totalOrErr, cleared = true }
  end

  local primaryRange = items[1].range
  if type(state) == "table" then
    state.active_chunk   = primaryRange
    state.cleared        = false
    state.requests_sent  = (state.requests_sent or 0) + 1
  end

  local prompt = Ollama.buildPromptMulti(opts, items)
  local res    = Ollama.generate(cfg, prompt, opts.system)

  -- Clear context immediately after the request finishes.
  Ollama.clearContext(state)

  if not res.ok then
    return { ok = false, error = res.error, model = res.model, range = primaryRange, cleared = true }
  end

  local code = Ollama.extractLuaBlock(res.reply)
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

-- Splice `newCode` into `src` at `range` and syntax-check before returning.
-- If `src` already failed to compile elsewhere, validate `newCode` standalone so
-- broken functions can be repaired one at a time.
function Ollama.applyPatch(src, range, newCode, filename)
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

--------------------------------------------------------------- file audit --

function Ollama.auditPath(filePath)
  local p = tostring(filePath or "script.lua"):gsub("\\", "/")
  local stem = p:match("^(.*)%.[^/%.]+$") or p
  return stem .. "-Audit.txt"
end

function Ollama.formatAuditReport(filePath, model, entries, timestamp)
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

return Ollama

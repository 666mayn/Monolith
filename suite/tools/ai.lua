-- suite/tools/ai.lua
-- The AI Assistant tool (Alt+5): connects to a local HTTP Ollama instance,
-- extracts ONE Lua function at a time via ai/chunker.lua, sends it with
-- zero prior history, and clears context immediately after each response.

local glue    = require("suite.glue")
local Project = require("suite.project")
local themes  = require("suite.themes")
local WaveBG  = require("suite.wavebg")
local code    = require("code")
local Chunker = require("ai.chunker")
local Ollama  = require("ai.ollama")

local Lexer = code.Lexer
local View  = code.View

local AI = { id = "ai", title = "AI Assistant" }
AI.window = { width = 1180, height = 740 }

local SETTINGS = "monolith_ai.txt"
local shell

-- Ollama connection & worker thread state
local cfg = { url = Ollama.DEFAULT_URL, model = Ollama.DEFAULT_MODEL, timeout = 60 }
local models = {}
local connState = "idle"   -- "idle" | "checking" | "online" | "offline"
local connInfo  = "Not checked"
local busy      = false
local reqId     = 0
local pendingId = nil
local ctxState  = Ollama.newState()
local thread, reqCh, resCh
local auditJob  = nil      -- { file, src, model, queue = {...}, idx = 1, entries = {} }

-- Project files & chunk state
local files         = {}
local selFileIdx    = 1
local fileSrc       = ""
local chunks        = {}
local problems      = {}
local selChunkIdx   = 1
local checkedChunks = {}   -- idx -> true (multi-function checkbox selection)
local LINE_LIMIT    = Ollama.DEFAULT_LINE_LIMIT

-- Prompt & response state
local promptText   = "Explain what this function does and flag any bugs."
local promptFocus  = false
local lastResult   = nil   -- Ollama.askFunction result
local fnScroll     = 0
local replyScroll  = 0
local fileScroll   = 0
local chunkScroll  = 0

-- Hitboxes rebuilt each draw()
local buttons    = {}
local fileRects  = {}
local chunkRects = {}
local promptBox  = nil
local paneRects  = {}      -- { files, chunks, fnView, replyView }

------------------------------------------------------------------ settings --

local function loadSettings()
  local ok, text = pcall(function()
    return love.filesystem.getInfo(SETTINGS) and love.filesystem.read(SETTINGS)
  end)
  if not ok or type(text) ~= "string" then return end
  local u = text:match("url=([^\r\n]+)")
  local m = text:match("model=([^\r\n]+)")
  if u and u ~= "" then cfg.url = u end
  if m and m ~= "" then cfg.model = m end
end

local function saveSettings()
  local body = ("url=%s\nmodel=%s\n"):format(cfg.url or Ollama.DEFAULT_URL, cfg.model or Ollama.DEFAULT_MODEL)
  pcall(love.filesystem.write, SETTINGS, body)
end

------------------------------------------------------------ background thread --

local function ensureThread()
  if thread and thread:isRunning() then return true end
  if not love.thread then return false end
  reqCh  = love.thread.getChannel("monolith_ai_req")
  resCh  = love.thread.getChannel("monolith_ai_res")
  thread = love.thread.newThread("suite/tools/ai_thread.lua")
  thread:start()
  return true
end

local function dispatch(op, payload)
  if not ensureThread() then
    shell.toast("love.thread unavailable", 4, "error")
    return nil
  end
  reqId = reqId + 1
  local msg = { id = reqId, op = op, cfg = { url = cfg.url, model = cfg.model, timeout = cfg.timeout } }
  for k, v in pairs(payload or {}) do msg[k] = v end
  reqCh:push(msg)
  return reqId
end

local function refreshModels()
  if busy then return end
  connState = "checking"
  connInfo  = "Connecting..."
  pendingId = dispatch("listModels")
end

---------------------------------------------------------- project & chunks --

local SKIP_DIRS = { [".git"] = true, build = true, exports = true }

local function isVirtualPath(path)
  return type(path) == "string" and (path:match("^tools:") ~= nil or path:match("^dev:") ~= nil)
end

local function scanLuaFiles(dir, out, listFn, prefix)
  listFn = listFn or glue.listFolder
  prefix = prefix or ""
  local dirs, fileList = listFn(dir)
  for _, name in ipairs(dirs or {}) do
    if not name:match("^%.") and not SKIP_DIRS[name] then
      local rel = (dir == "" or dir == nil) and name or (dir .. "/" .. name)
      scanLuaFiles(rel, out, listFn, prefix)
    end
  end
  for _, name in ipairs(fileList or {}) do
    if not name:match("^%.") and name:match("%.lua$") then
      local rel = (dir == "" or dir == nil) and name or (dir .. "/" .. name)
      out[#out + 1] = prefix .. rel
    end
  end
end

local function loadSelectedFile(keepSelection)
  local prevChunkName = keepSelection and chunks[selChunkIdx] and chunks[selChunkIdx].name or nil
  local prevChunkIdx  = keepSelection and selChunkIdx or nil
  local prevFnScroll  = keepSelection and fnScroll or 0

  chunks, problems, fileSrc = {}, {}, ""
  selChunkIdx = 1
  if not keepSelection then checkedChunks = {} end
  fnScroll = prevFnScroll
  if not keepSelection then chunkScroll = 0 end

  local path = files[selFileIdx]
  if not path then return end
  fileSrc = (isVirtualPath(path) and glue.fs.read(path) or glue.readProjectBytes(path)) or ""
  chunks, problems = Chunker.index(fileSrc)

  -- Clamp any kept checkedChunks to the new chunk list
  local validChecked = {}
  for idx in pairs(checkedChunks) do
    if chunks[idx] then validChecked[idx] = true end
  end
  checkedChunks = validChecked

  if keepSelection and #chunks > 0 then
    if prevChunkName then
      for i, c in ipairs(chunks) do
        if c.name == prevChunkName then selChunkIdx = i; return end
      end
    end
    if prevChunkIdx then
      selChunkIdx = math.max(1, math.min(prevChunkIdx, #chunks))
      return
    end
  end

  -- Prefer the first named complete function if available
  for i, c in ipairs(chunks) do
    if c.complete and c.name then selChunkIdx = i; break end
  end
end

local function rescanProject(keepSelection, desiredPath, desiredChunkName, desiredChunkIdx)
  local prevPath = desiredPath or files[selFileIdx]
  files = {}
  if not keepSelection then fileScroll = 0 end
  if Project.hasProject() then
    scanLuaFiles("", files, glue.listFolder, "")
  end
  scanLuaFiles("", files, glue.listTools, "tools:")
  if glue.isDevMode() then
    scanLuaFiles("", files, glue.listDev, "dev:")
  end
  if #files == 0 then
    fileSrc, chunks, problems = "", {}, {}
    return
  end
  table.sort(files)
  selFileIdx = 1
  if prevPath then
    for i, p in ipairs(files) do
      if p == prevPath then selFileIdx = i; break end
    end
  end
  if desiredChunkName or desiredChunkIdx then
    chunks = { { name = desiredChunkName or nil } }
    selChunkIdx = desiredChunkIdx or 1
  end
  loadSelectedFile(keepSelection)
end

local function chunkRange(idx)
  local c = chunks[idx]
  if not c then return nil end
  if c.complete and c.line_start and c.line_end then return c end
  return Chunker.repair_range(fileSrc, nil)
end

local function selectedChunk()
  return chunkRange(selChunkIdx)
end

local function rangeLines(r)
  return (r and r.line_start and r.line_end) and (r.line_end - r.line_start + 1) or 0
end

local function activeSelection()
  local list, total, checkedCount = {}, 0, 0
  for i = 1, #chunks do
    if checkedChunks[i] then
      checkedCount = checkedCount + 1
      local r = chunkRange(i)
      if r then
        list[#list + 1] = r
        total = total + rangeLines(r)
      end
    end
  end
  if checkedCount > 0 then
    return list, total, checkedCount
  end
  local single = selectedChunk()
  if single then
    return { single }, rangeLines(single), 0
  end
  return {}, 0, 0
end

local function toggleChunk(idx)
  if not chunks[idx] then return end
  if checkedChunks[idx] then
    checkedChunks[idx] = nil
    fnScroll = 0
    return
  end
  local r = chunkRange(idx)
  if not r then return end
  local _, curTotal, curCount = activeSelection()
  local addLines = rangeLines(r)
  if curCount >= 1 and (curTotal + addLines) > LINE_LIMIT then
    shell.toast(("Line limit reached (%d / %d lines max for multi-select)"):format(curTotal + addLines, LINE_LIMIT), 3, "error")
    return
  end
  checkedChunks[idx] = true
  fnScroll = 0
end

local function clearChecks()
  checkedChunks = {}
  fnScroll = 0
end

------------------------------------------------------------------- actions --

local function clearContext()
  auditJob = nil
  Ollama.clearContext(ctxState)
  lastResult = nil
  replyScroll = 0
  shell.toast("Context cleared", 1.5, "info")
end

local AUDIT_PROMPT = "Review this Lua function for bugs, nil-index risks, edge cases, or logic errors. Be concise; if it looks clean, say so."
local AUDIT_BASE_SEC_PER_LINE = 0.65   -- cushioned ~0.65s/line baseline (e.g. ~150 lines ~ 1:40)

local function nowSec()
  return (love and love.timer and love.timer.getTime) and love.timer.getTime() or os.clock()
end

local function fmtDuration(secs)
  local s = math.max(0, math.floor(secs + 0.5))
  return ("%d:%02d"):format(math.floor(s / 60), s % 60)
end

local function dispatchAuditNext()
  if not auditJob then return end
  local c = auditJob.queue[auditJob.idx]
  if not c then auditJob = nil; return end
  busy = true
  ctxState.cleared = false
  pendingId = dispatch("askFunction", {
    opts = {
      src         = auditJob.src,
      chunk       = c,
      file        = auditJob.file,
      instruction = AUDIT_PROMPT,
    },
  })
end

local function startAudit()
  local path = files[selFileIdx]
  if not Project.hasProject() and not isVirtualPath(path) then
    return shell.toast("Open a project first (Ctrl+Shift+O)", 3, "error")
  end
  if not cfg.model or cfg.model == "" or cfg.model == "none" then
    return shell.toast("No model selected — ping Ollama (T) or set model (Shift+M)", 3.5, "error")
  end
  if busy or auditJob then
    return shell.toast("Ollama is still running...", 2, "info")
  end
  if not path or #chunks == 0 then
    return shell.toast("Select a Lua file with functions first", 3, "error")
  end

  local queue, totalAuditLines = {}, 0
  for i, c in ipairs(chunks) do
    if c.name then
      local r = chunkRange(i)
      if r then
        local lnCount = math.max(1, (r.line_end - r.line_start + 1))
        totalAuditLines = totalAuditLines + lnCount
        queue[#queue + 1] = {
          name       = c.name,
          line_start = r.line_start,
          line_end   = r.line_end,
          lines      = lnCount,
        }
      end
    end
  end
  if #queue == 0 then
    return shell.toast("No named functions found in " .. path, 3, "error")
  end

  replyScroll = 0
  lastResult = { ok = true, reply = ("Auditing %s (1/%d: %s)..."):format(path, #queue, queue[1].name), model = cfg.model }
  auditJob = {
    file = path, src = fileSrc, model = cfg.model, queue = queue, idx = 1, entries = {},
    startedAt = nowSec(), totalLines = totalAuditLines, doneLines = 0, estPerLine = AUDIT_BASE_SEC_PER_LINE,
  }
  dispatchAuditNext()
end

local function sendPrompt(overrideInstruction)
  local path = files[selFileIdx]
  if not Project.hasProject() and not isVirtualPath(path) then
    return shell.toast("Open a project first (Ctrl+Shift+O)", 3, "error")
  end
  if not cfg.model or cfg.model == "" or cfg.model == "none" then
    return shell.toast("No model selected — ping Ollama (T) or set model (Shift+M)", 3.5, "error")
  end
  if busy then
    return shell.toast("Ollama is still generating...", 2, "info")
  end
  local selRanges, totalLines, checkedCount = activeSelection()
  if #selRanges == 0 then
    return shell.toast("Select a Lua function first", 3, "error")
  end
  if checkedCount > 1 and totalLines > LINE_LIMIT then
    return shell.toast(("Selected functions total %d lines (limit %d)"):format(totalLines, LINE_LIMIT), 3.5, "error")
  end
  local instr = overrideInstruction or promptText
  if instr:match("^%s*$") then
    return shell.toast("Enter an instruction first", 2.5, "error")
  end

  busy = true
  replyScroll = 0
  ctxState.cleared = false
  local opts = {
    src         = fileSrc,
    file        = files[selFileIdx],
    instruction = instr,
    lineLimit   = LINE_LIMIT,
  }
  if #selRanges > 1 then
    opts.chunks = selRanges
  else
    opts.chunk = selRanges[1]
  end
  pendingId = dispatch("askFunction", { opts = opts })
end

local function applyPatch()
  if not lastResult or not lastResult.ok or not lastResult.code or not lastResult.range then
    return shell.toast("No code patch in the last reply", 3, "error")
  end
  local path = files[selFileIdx]
  if not path then return end
  local unsaved = shell.unsaved(AI.id)
  if #unsaved > 0 then
    return shell.toast("Save unsaved work in " .. table.concat(unsaved, ", ") .. " first", 4, "error")
  end

  local patched, err = Ollama.applyPatch(fileSrc, lastResult.range, lastResult.code, path)
  if not patched then
    return shell.toast("Patch rejected: " .. tostring(err), 5, "error")
  end

  local ok, werr
  if isVirtualPath(path) then
    ok, werr = glue.fs.write(path, patched)
  else
    ok, werr = glue.writeFile(Project.name(), path, patched)
  end
  if not ok then
    return shell.toast("Write failed: " .. tostring(werr), 5, "error")
  end

  shell.toast("Patched " .. path .. " (syntax OK)", 3, "ok")
  loadSelectedFile()
  shell.callTool("code", "open", path)
end

local function editUrl()
  shell.prompt{
    label = "Local Ollama HTTP URL",
    text  = cfg.url,
    selectAll = true,
    onSubmit = function(text)
      text = (text or ""):match("^%s*(.-)%s*$")
      if text == "" then return "keep" end
      cfg.url = text:gsub("/+$", "")
      saveSettings()
      refreshModels()
    end,
  }
end

local function editModel()
  shell.prompt{
    label = "Ollama model name (e.g. qwen2.5-coder:7b)",
    text  = cfg.model == "none" and "" or cfg.model,
    selectAll = true,
    onSubmit = function(text)
      text = (text or ""):match("^%s*(.-)%s*$")
      cfg.model = text == "" and "none" or text
      saveSettings()
    end,
  }
end

local function cycleModel()
  if #models == 0 then return editModel() end
  local idx = 1
  for i, m in ipairs(models) do
    if m == cfg.model then idx = (i % #models) + 1; break end
  end
  cfg.model = models[idx]
  saveSettings()
  shell.toast("Model: " .. cfg.model, 2, "info")
end

------------------------------------------------------------------- helpers --

local function wrapText(text, maxChars)
  local lines = {}
  maxChars = math.max(20, maxChars)
  for raw in (tostring(text or "") .. "\n"):gmatch("([^\n]*)\n") do
    local s = raw:gsub("\r$", "")
    if #s <= maxChars then
      lines[#lines + 1] = s
    else
      local i = 1
      while i <= #s do
        local j = math.min(#s, i + maxChars - 1)
        if j < #s then
          local sp = s:sub(i, j):match("^.*()%s")
          if sp and sp > 8 then j = i + sp - 1 end
        end
        lines[#lines + 1] = s:sub(i, j):gsub("%s+$", "")
        i = j + 1
        while i <= #s and s:sub(i, i) == " " do i = i + 1 end
      end
    end
  end
  return lines
end

local function hit(r, x, y)
  return r and x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local aiThemeId = "onyx"

local function loadSuiteOptions()
  local ok, text = pcall(function()
    return love.filesystem.getInfo("monolith_code_options.txt") and love.filesystem.read("monolith_code_options.txt")
  end)
  if ok and type(text) == "string" then
    local id = text:match("aitheme=([^\r\n]+)")
    if id and id ~= "" then aiThemeId = id end
    local lim = tonumber(text:match("ailinelimit=(%d+)"))
    if lim and lim > 0 then LINE_LIMIT = lim end
  end
end

local function theme()
  local T = shell.theme
  local th = themes.byId(aiThemeId).code
  local ch, vw = th.chrome, View.theme
  return {
    bg      = ch.bg,
    bar     = ch.bar,
    panel   = ch.panel,
    tab     = ch.tab,
    menu    = ch.menu,
    sel     = ch.menuSel,
    line    = ch.line,
    gutter  = vw.gutter or ch.panel,
    gutterT = vw.gutterText or T.dim,
    divider = { ch.line[1], ch.line[2], ch.line[3], 0.35 },
    text    = T.text,
    dim     = T.dim,
    accent  = T.accent,
    ok      = T.ok,
    err     = T.error,
    warn    = { 0.95, 0.75, 0.30, 1 },
  }
end

-- Draw one line of Lua with `code/lexer.lua` + `View.theme` colors.
local function drawLuaLine(d, cw, line, x, y, lexState, fallback)
  local toks, nextState = Lexer.lexLine(line, lexState)
  local cx = x
  for _, tok in ipairs(toks) do
    local s, e, kind = tok[1], tok[2], tok[3]
    local seg = line:sub(s, e)
    if kind ~= "space" then
      local col = View.theme[kind] or fallback
      d.text(seg, cx, y, col)
    end
    cx = cx + glue.textWidth(seg)
  end
  return nextState
end

local function drawScrollbar(d, rx, ry, rw, rh, scroll, contentH, col)
  if contentH <= rh or rh <= 0 then return end
  local th = math.max(16, rh * (rh / contentH))
  local ty = ry + (rh - th) * (scroll / (contentH - rh))
  d.rect(rx + rw - 5, ty, 3, th, { col[1], col[2], col[3], 0.45 })
end

------------------------------------------------------------------ contract --

local pendingRestore

function AI.load(sh)
  shell = sh
  loadSettings()
  loadSuiteOptions()
end

function AI.reloadOptions()
  loadSuiteOptions()
  rescanProject(true)
end

function AI.enter()
  if pendingRestore then
    local s = pendingRestore
    pendingRestore = nil
    rescanProject(true, s.file or nil, s.chunkName or nil, s.selChunkIdx)
    fnScroll      = s.fnScroll or 0
    replyScroll   = s.replyScroll or 0
    fileScroll    = s.fileScroll or 0
    chunkScroll   = s.chunkScroll or 0
  else
    rescanProject(true)
  end
  if connState == "idle" then refreshModels() end
end

function AI.snapshot()
  local c = chunks[selChunkIdx]
  local checkedList = {}
  for idx in pairs(checkedChunks) do checkedList[#checkedList + 1] = idx end
  table.sort(checkedList)
  return {
    file          = files[selFileIdx] or false,
    chunkName     = (c and c.name) or false,
    selChunkIdx   = selChunkIdx,
    checkedChunks = checkedList,
    promptText    = promptText,
    lastResult    = lastResult or false,
    fnScroll      = fnScroll,
    replyScroll   = replyScroll,
    fileScroll    = fileScroll,
    chunkScroll   = chunkScroll,
    models        = models,
    connState     = connState,
    connInfo      = connInfo,
    url           = cfg.url,
    model         = cfg.model,
  }
end

function AI.restore(s)
  if type(s) ~= "table" then return end
  if type(s.promptText) == "string" then promptText = s.promptText end
  if type(s.lastResult) == "table" then lastResult = s.lastResult else lastResult = nil end
  if type(s.models) == "table" then models = s.models end
  if type(s.connState) == "string" then connState = s.connState end
  if type(s.connInfo) == "string" then connInfo = s.connInfo end
  if type(s.url) == "string" and s.url ~= "" then cfg.url = s.url end
  if type(s.model) == "string" and s.model ~= "" then cfg.model = s.model end
  checkedChunks = {}
  if type(s.checkedChunks) == "table" then
    for _, idx in ipairs(s.checkedChunks) do checkedChunks[idx] = true end
  end
  pendingRestore = s
end

function AI.projectChanged()
  lastResult = nil
  Ollama.clearContext(ctxState)
  rescanProject()
end

function AI.status()
  local ctx = ctxState.cleared and "ctx:0 (cleared)" or "ctx:active"
  local file = files[selFileIdx] or "(no file)"
  return ("AI Assistant  |  %s  |  %s  |  %s  |  %s"):format(cfg.url, cfg.model, ctx, file)
end

function AI.update()
  if not resCh then return end
  while true do
    local msg = resCh:pop()
    if not msg then break end
    if msg.op == "listModels" then
      local res = msg.result
      if res.ok then
        models = res.models or {}
        connState = "online"
        connInfo  = ("Online (%d models)"):format(#models)
        if #models > 0 then
          local found = false
          for _, m in ipairs(models) do if m == cfg.model then found = true; break end end
          if not found then cfg.model = models[1]; saveSettings() end
        end
      else
        connState = "offline"
        connInfo  = res.error or "Offline"
      end
    elseif msg.op == "askFunction" and msg.id == pendingId then
      busy = false
      local res = msg.result
      Ollama.clearContext(ctxState)
      if auditJob then
        local cur = auditJob.queue[auditJob.idx]
        auditJob.entries[#auditJob.entries + 1] = {
          name              = cur and cur.name or "function",
          line_start        = cur and cur.line_start,
          line_end          = cur and cur.line_end,
          ok                = res.ok,
          reply             = res.reply,
          error             = res.error,
          prompt_eval_count = res.prompt_eval_count,
          eval_count        = res.eval_count,
        }
        if res.ok then connState = "online" else connState = "offline" end
        auditJob.doneLines = auditJob.doneLines + (cur and cur.lines or 1)
        local elapsed = math.max(0.1, nowSec() - (auditJob.startedAt or nowSec()))
        auditJob.estPerLine = elapsed / math.max(1, auditJob.doneLines)
        if auditJob.idx < #auditJob.queue then
          auditJob.idx = auditJob.idx + 1
          local nxt = auditJob.queue[auditJob.idx]
          lastResult = {
            ok    = true,
            model = auditJob.model,
            reply = ("Auditing %s (%d/%d: %s)..."):format(auditJob.file, auditJob.idx, #auditJob.queue, nxt.name),
          }
          dispatchAuditNext()
        else
          local job = auditJob
          auditJob = nil
          local outPath = Ollama.auditPath(job.file)
          local report  = Ollama.formatAuditReport(job.file, job.model, job.entries)
          local okW, werr
          if isVirtualPath(job.file) then
            okW, werr = glue.fs.write(outPath, report)
          else
            okW, werr = glue.writeFile(Project.name(), outPath, report)
          end
          lastResult = { ok = true, reply = report, model = job.model, cleared = true }
          replyScroll = 0
          if okW then
            shell.toast(("Saved %s (%d functions in %s)"):format(outPath, #job.entries, fmtDuration(elapsed)), 4, "ok")
            shell.callTool("code", "refreshExplorer")
          else
            shell.toast("Audit finished, but write failed: " .. tostring(werr), 5, "error")
          end
        end
      else
        lastResult = res
        if res.ok then
          connState = "online"
          shell.toast("Response received (context cleared)", 2.5, "ok")
        else
          connState = "offline"
          shell.toast(res.error or "Request failed", 4, "error")
        end
      end
    end
  end
end

function AI.textinput(t)
  if not promptFocus then return end
  promptText = promptText .. t
end

function AI.keypressed(key, _, isrepeat, mods)
  mods = mods or {}
  if promptFocus then
    if key == "escape" then
      promptFocus = false
    elseif key == "return" or key == "kpenter" then
      if mods.shift then promptText = promptText .. "\n" else promptFocus = false; sendPrompt() end
    elseif key == "backspace" then
      if #promptText > 0 then
        local byteoffset = #promptText
        while byteoffset > 1 and promptText:byte(byteoffset) >= 0x80 and promptText:byte(byteoffset) < 0xC0 do
          byteoffset = byteoffset - 1
        end
        promptText = promptText:sub(1, byteoffset - 1)
      end
    elseif key == "v" and (mods.ctrl or mods.gui) then
      local clip = glue.host.clipboardGet()
      if clip and clip ~= "" then promptText = promptText .. clip end
    end
    return
  end

  if isrepeat or mods.ctrl or mods.alt then return end
  if key == "/" or key == "i" then promptFocus = true
  elseif key == "return" or key == "kpenter" then sendPrompt()
  elseif key == "e" then sendPrompt("Explain concisely what this function does.")
  elseif key == "f" then sendPrompt("Fix any bugs and clean up this function.")
  elseif key == "c" then clearContext()
  elseif key == "b" then startAudit()
  elseif key == "x" then clearChecks(); shell.toast("Cleared function checkboxes", 1.5)
  elseif key == "space" and #chunks > 0 then toggleChunk(selChunkIdx)
  elseif key == "a" then applyPatch()
  elseif key == "t" then refreshModels()
  elseif key == "u" then editUrl()
  elseif key == "m" then if mods.shift then editModel() else cycleModel() end
  elseif key == "r" or key == "f5" then rescanProject(); shell.toast("Rescanned project", 1.5)
  elseif key == "up" and #chunks > 0 then
    selChunkIdx = math.max(1, selChunkIdx - 1); fnScroll = 0
  elseif key == "down" and #chunks > 0 then
    selChunkIdx = math.min(#chunks, selChunkIdx + 1); fnScroll = 0
  end
end

function AI.wheelmoved(_, dy)
  local mx, my = love.mouse.getPosition()
  local step = -dy * glue.host.lineHeight * 3
  if hit(paneRects.files, mx, my) then fileScroll = math.max(0, fileScroll + step)
  elseif hit(paneRects.chunks, mx, my) then chunkScroll = math.max(0, chunkScroll + step)
  elseif hit(paneRects.fnView, mx, my) then fnScroll = math.max(0, fnScroll + step)
  elseif hit(paneRects.replyView, mx, my) then replyScroll = math.max(0, replyScroll + step) end
end

local ACTIONS = {
  url     = editUrl,
  model   = cycleModel,
  test    = refreshModels,
  send    = function() sendPrompt() end,
  explain = function() sendPrompt("Explain concisely what this function does.") end,
  fix     = function() sendPrompt("Fix any bugs and clean up this function.") end,
  clear   = clearContext,
  audit   = startAudit,
  apply   = applyPatch,
}

function AI.mousepressed(x, y, button)
  if button ~= 1 then return end
  if auditJob then
    for _, b in ipairs(buttons) do
      if b.id == "clear" and hit(b, x, y) then clearContext(); return end
    end
    return
  end
  promptFocus = hit(promptBox, x, y)
  if promptFocus then return end

  for _, b in ipairs(buttons) do
    if hit(b, x, y) and ACTIONS[b.id] then ACTIONS[b.id](); return end
  end
  for _, r in ipairs(fileRects) do
    if hit(r, x, y) then selFileIdx = r.idx; loadSelectedFile(); return end
  end
  for _, r in ipairs(chunkRects) do
    if hit(r, x, y) then
      selChunkIdx = r.idx
      if r.checkW and x < r.x + r.checkW then
        toggleChunk(r.idx)
      else
        fnScroll = 0
      end
      return
    end
  end
end

function AI.draw(x, y, w, h)
  local d, host = glue.draw, glue.host
  local C, lh, cw = theme(), host.lineHeight, host.charWidth
  local mx, my = love.mouse.getPosition()

  d.rect(x, y, w, h, C.bg)
  pcall(WaveBG.draw, x, y, w, h, C.line)

  buttons, fileRects, chunkRects = {}, {}, {}
  local pad = 12
  local cx, cy = x + pad, y + pad

  -- Top bar: flat Explorer/Code-style header strip
  local topH = lh + 10
  d.rect(x, y, w, topH, { C.bar[1], C.bar[2], C.bar[3], 0.92 })
  d.rect(x, y + topH, w, 1, C.divider)
  d.text("AI ASSISTANT  -  Single-Function Ollama Reviewer", cx, y + 5, C.text)

  local badgeColor = connState == "online" and C.ok or (connState == "checking" and C.warn or C.err)
  local statusTxt  = busy and "Thinking..." or connInfo
  local ctxTxt     = ctxState.cleared and "Context: 0 (cleared)" or "Context: 1 fn (active)"
  local rightInfo  = statusTxt .. "   |   " .. ctxTxt
  d.text(rightInfo, x + w - pad - glue.textWidth(rightInfo), y + 5, busy and C.warn or badgeColor)
  cy = y + topH + 8

  -- Connection toolbar (flat buttons matching Code menu/toolbar style)
  local bh = lh + 8
  local bx = cx
  local topBtns = {
    { "url",   "URL: " .. cfg.url .. "  (U)" },
    { "model", "Model: " .. cfg.model .. "  (M)" },
    { "test",  "Ping / Models  (T)" },
  }
  for _, spec in ipairs(topBtns) do
    local bw = glue.textWidth(spec[2]) + 18
    local hovered = mx >= bx and mx < bx + bw and my >= cy and my < cy + bh
    d.rect(bx, cy, bw, bh, hovered and C.tab or C.panel)
    d.frame(bx, cy, bw, bh, C.divider, 1)
    d.text(spec[2], bx + 9, cy + 4, C.text)
    buttons[#buttons + 1] = { id = spec[1], x = bx, y = cy, w = bw, h = bh }
    bx = bx + bw + 8
  end
  cy = cy + bh + 10

  if not Project.hasProject() and #files == 0 then
    d.text("No project open. Press Ctrl+Shift+O to open a project.", cx, cy, C.warn)
    return
  end

  local bodyH  = y + h - pad - cy
  local leftW  = math.max(240, math.min(330, math.floor(w * 0.27)))
  local rightX = cx + leftW + 10
  local rightW = x + w - pad - rightX
  local hdrH   = lh + 8

  -- Left column: Explorer-style flat panels with subtle dividers
  local filesH  = math.floor(bodyH * 0.44)
  local chunksY = cy + filesH + 8
  local chunksH = bodyH - filesH - 8

  paneRects.files = { x = cx, y = cy, w = leftW, h = filesH }
  d.rect(cx, cy, leftW, filesH, { C.panel[1], C.panel[2], C.panel[3], 0.90 })
  d.rect(cx, cy, leftW, hdrH, C.bar)
  d.rect(cx, cy + hdrH, leftW, 1, C.divider)
  d.text("EXPLORER (.lua)", cx + 10, cy + 4, C.dim)
  local listY = cy + hdrH + 4
  local listH = filesH - hdrH - 6
  local maxFilesH = #files * (lh + 2)
  fileScroll = math.max(0, math.min(fileScroll, math.max(0, maxFilesH - listH)))
  d.clip(cx + 1, listY, leftW - 2, listH)
  for i, path in ipairs(files) do
    local iy = listY + (i - 1) * (lh + 2) - fileScroll
    if iy + lh >= listY and iy <= listY + listH then
      if i == selFileIdx then d.rect(cx, iy, leftW, lh + 2, C.sel) end
      d.text(path, cx + 10, iy + 1, i == selFileIdx and C.text or C.dim)
      fileRects[#fileRects + 1] = { idx = i, x = cx, y = iy, w = leftW, h = lh + 2 }
    end
  end
  d.unclip()
  drawScrollbar(d, cx, listY, leftW, listH, fileScroll, maxFilesH, C.dim)

  local selRanges, totalLines, checkedCount = activeSelection()

  paneRects.chunks = { x = cx, y = chunksY, w = leftW, h = chunksH }
  d.rect(cx, chunksY, leftW, chunksH, { C.panel[1], C.panel[2], C.panel[3], 0.90 })
  d.rect(cx, chunksY, leftW, hdrH, C.bar)
  d.rect(cx, chunksY + hdrH, leftW, 1, C.divider)
  local fnListHdr = checkedCount > 0
    and ("FUNCTIONS (%d)  -  %d checked (X:clear)"):format(#chunks, checkedCount)
    or ("FUNCTIONS (%d)  -  Space/click [ ]"):format(#chunks)
  d.text(fnListHdr, cx + 10, chunksY + 4, C.dim)
  local cListY = chunksY + hdrH + 4
  local cListH = chunksH - hdrH - 6
  local maxChunksH = #chunks * (lh + 2)
  chunkScroll = math.max(0, math.min(chunkScroll, math.max(0, maxChunksH - cListH)))
  local checkW = 10 + glue.textWidth("[x] ")
  d.clip(cx + 1, cListY, leftW - 2, cListH)
  for i, c in ipairs(chunks) do
    local iy = cListY + (i - 1) * (lh + 2) - chunkScroll
    if iy + lh >= cListY and iy <= cListY + cListH then
      if i == selChunkIdx then d.rect(cx, iy, leftW, lh + 2, C.sel) end
      local isChecked = checkedChunks[i] == true
      local box = isChecked and "[x] " or "[ ] "
      local label = ("%s:%d-%s"):format(c.name or "<anon>", c.line_start, c.line_end and tostring(c.line_end) or "?")
      local col = not c.complete and C.err or ((i == selChunkIdx or isChecked) and C.text or C.dim)
      d.text(box, cx + 10, iy + 1, isChecked and C.ok or C.dim)
      d.text(label, cx + checkW, iy + 1, col)
      chunkRects[#chunkRects + 1] = { idx = i, x = cx, y = iy, w = leftW, h = lh + 2, checkW = checkW }
    end
  end
  d.unclip()
  drawScrollbar(d, cx, cListY, leftW, cListH, chunkScroll, maxChunksH, C.dim)

  -- Right column: Code-editor-style Context (with gutter + Lua syntax highlighting)
  local fnH = math.floor(bodyH * 0.38)
  local fnRows, maxLn = {}, 1
  if #selRanges == 0 then
    fnRows[1] = { ln = nil, text = "-- (select a function on the left)", isHeader = false }
  else
    for ri, r in ipairs(selRanges) do
      if #selRanges > 1 then
        local fnName = (r.chunk and r.chunk.name) or r.name or "function"
        fnRows[#fnRows + 1] = { ln = nil, text = ("-- [%d/%d] %s (lines %d-%d)"):format(ri, #selRanges, fnName, r.line_start, r.line_end), isHeader = true }
      end
      local ln = r.line_start
      for s in (Chunker.text(fileSrc, r) .. "\n"):gmatch("([^\n]*)\n") do
        fnRows[#fnRows + 1] = { ln = ln, text = s, isHeader = false }
        ln = ln + 1
      end
      if r.line_end > maxLn then maxLn = r.line_end end
    end
  end

  paneRects.fnView = { x = rightX, y = cy, w = rightW, h = fnH }
  d.rect(rightX, cy, rightW, fnH, { C.bg[1], C.bg[2], C.bg[3], 0.82 })
  d.rect(rightX, cy, rightW, hdrH, C.bar)
  d.rect(rightX, cy + hdrH, rightW, 1, C.divider)
  local fnTitle
  if #selRanges == 0 then
    fnTitle = "CONTEXT  |  none"
  elseif #selRanges == 1 then
    local r = selRanges[1]
    fnTitle = ("CONTEXT  |  %s  (lines %d-%d)"):format(r.name or (r.chunk and r.chunk.name) or "function", r.line_start, r.line_end)
  else
    fnTitle = ("CONTEXT  |  %d functions"):format(#selRanges)
  end
  d.text(fnTitle, rightX + 10, cy + 4, C.text)
  if #selRanges > 0 then
    local limTxt = ("Lines: %d / %d"):format(totalLines, LINE_LIMIT)
    local limCol = totalLines > LINE_LIMIT and C.warn or C.dim
    d.text(limTxt, rightX + rightW - 10 - glue.textWidth(limTxt), cy + 4, limCol)
  end

  local fvY = cy + hdrH + 1
  local fvH = fnH - hdrH - 2
  local digits = math.max(3, #tostring(maxLn))
  local gutterW = (digits + 2) * cw + 6
  d.rect(rightX, fvY, gutterW, fvH, { C.gutter[1], C.gutter[2], C.gutter[3], 0.90 })
  d.rect(rightX + gutterW, fvY, 1, fvH, C.divider)

  local contentFnH = #fnRows * lh
  fnScroll = math.max(0, math.min(fnScroll, math.max(0, contentFnH - fvH)))
  d.clip(rightX, fvY, rightW, fvH)
  local lexState
  for i, row in ipairs(fnRows) do
    local ly = fvY + (i - 1) * lh - fnScroll
    if row.isHeader then lexState = nil end
    if ly + lh >= fvY and ly <= fvY + fvH then
      if row.ln then
        local lnStr = tostring(row.ln)
        d.text(lnStr, rightX + gutterW - 8 - glue.textWidth(lnStr), ly, C.gutterT)
      end
      if row.isHeader then
        d.rect(rightX + gutterW + 1, ly, rightW - gutterW - 2, lh, { C.bar[1], C.bar[2], C.bar[3], 0.85 })
        d.text(row.text, rightX + gutterW + 10, ly, C.accent)
      else
        lexState = drawLuaLine(d, cw, row.text, rightX + gutterW + 10, ly, lexState, C.text)
      end
    elseif not row.isHeader then
      local _, nx = Lexer.lexLine(row.text, lexState)
      lexState = nx
    end
  end
  d.unclip()
  drawScrollbar(d, rightX, fvY, rightW, fvH, fnScroll, contentFnH, C.dim)

  -- Prompt box
  local py = cy + fnH + 8
  local pbH = lh * 2 + 12
  promptBox = { x = rightX, y = py, w = rightW, h = pbH }
  d.rect(rightX, py, rightW, pbH, C.bar)
  d.frame(rightX, py, rightW, pbH, promptFocus and C.accent or C.divider, 1)
  local pLines = wrapText(promptText .. (promptFocus and "_" or ""), math.floor((rightW - 16) / math.max(6, cw)))
  d.clip(rightX + 4, py + 4, rightW - 8, pbH - 8)
  for i = 1, math.min(2, #pLines) do
    d.text(pLines[i], rightX + 8, py + 6 + (i - 1) * lh, C.text)
  end
  d.unclip()

  -- Action buttons
  local ay = py + pbH + 8
  local abx = rightX
  local actionSpecs = {
    { "send",    busy and not auditJob and "Sending..." or "Send  (Enter)", true },
    { "explain", "Explain  (E)", false },
    { "fix",     "Fix / Clean  (F)", false },
    { "audit",   auditJob and ("Auditing " .. auditJob.idx .. "/" .. #auditJob.queue) or "Audit File  (B)", false },
    { "clear",   auditJob and "Cancel  (C)" or "Clear Context  (C)", false },
  }
  if lastResult and lastResult.ok and lastResult.code then
    actionSpecs[#actionSpecs + 1] = { "apply", "Apply Patch  (A)", true }
  end
  for _, spec in ipairs(actionSpecs) do
    local bw = glue.textWidth(spec[2]) + 18
    local hovered = mx >= abx and mx < abx + bw and my >= ay and my < ay + bh
    local bg = spec[3] and (hovered and C.sel or C.line) or (hovered and C.tab or C.panel)
    d.rect(abx, ay, bw, bh, bg)
    d.frame(abx, ay, bw, bh, spec[3] and C.accent or C.divider, 1)
    d.text(spec[2], abx + 9, ay + 4, C.text)
    buttons[#buttons + 1] = { id = spec[1], x = abx, y = ay, w = bw, h = bh }
    abx = abx + bw + 8
  end

  -- Response pane (with syntax-highlighted ```lua blocks)
  local ry = ay + bh + 8
  local rh = y + h - pad - ry
  if rh < lh * 2 then return end
  paneRects.replyView = { x = rightX, y = ry, w = rightW, h = rh }
  d.rect(rightX, ry, rightW, rh, { C.panel[1], C.panel[2], C.panel[3], 0.90 })
  d.rect(rightX, ry, rightW, hdrH, C.bar)
  d.rect(rightX, ry + hdrH, rightW, 1, C.divider)

  local replyHeader = "OLLAMA REPLY"
  if lastResult and lastResult.ok then
    replyHeader = ("OLLAMA REPLY  |  %s  |  tokens: %d in / %d out  |  context cleared")
      :format(lastResult.model or cfg.model, lastResult.prompt_eval_count or 0, lastResult.eval_count or 0)
  elseif lastResult and not lastResult.ok then
    replyHeader = "OLLAMA ERROR  |  context cleared"
  end
  d.text(replyHeader, rightX + 10, ry + 4, (lastResult and not lastResult.ok) and C.err or C.dim)

  local bodyText = ""
  if busy then bodyText = "Waiting for local Ollama response..."
  elseif lastResult then bodyText = lastResult.ok and lastResult.reply or tostring(lastResult.error)
  else bodyText = "Select a function on the left, enter a prompt (press / or click the box), and press Enter." end

  local rLines = wrapText(bodyText, math.floor((rightW - 20) / math.max(6, cw)))
  local rvY = ry + hdrH + 4
  local rvH = rh - hdrH - 6
  local contentReplyH = #rLines * lh
  replyScroll = math.max(0, math.min(replyScroll, math.max(0, contentReplyH - rvH)))
  d.clip(rightX + 1, rvY, rightW - 2, rvH)
  local inCode, rLexState = false, nil
  for i, l in ipairs(rLines) do
    local ly = rvY + (i - 1) * lh - replyScroll
    local isFence = l:match("^%s*```") ~= nil
    if isFence then
      inCode = not inCode
      rLexState = nil
      if ly + lh >= rvY and ly <= rvY + rvH then d.text(l, rightX + 10, ly, C.dim) end
    elseif inCode then
      if ly + lh >= rvY and ly <= rvY + rvH then
        d.rect(rightX + 6, ly, rightW - 14, lh, { C.bg[1], C.bg[2], C.bg[3], 0.65 })
        rLexState = drawLuaLine(d, cw, l, rightX + 12, ly, rLexState, C.text)
      else
        local _, nx = Lexer.lexLine(l, rLexState)
        rLexState = nx
      end
    else
      if ly + lh >= rvY and ly <= rvY + rvH then d.text(l, rightX + 10, ly, C.text) end
    end
  end
  d.unclip()
  drawScrollbar(d, rightX, rvY, rightW, rvH, replyScroll, contentReplyH, C.dim)

  -- Auditing modal overlay
  if auditJob then
    d.rect(x, y, w, h, { 0, 0, 0, 0.72 })
    local curFn = auditJob.queue[auditJob.idx]
    local title = ("Auditing...  (%d/%d: %s)"):format(
      auditJob.idx, #auditJob.queue, curFn and curFn.name or "function"
    )
    local elapsed = math.max(0, nowSec() - (auditJob.startedAt or nowSec()))
    local estPerLine = auditJob.estPerLine or AUDIT_BASE_SEC_PER_LINE
    local totalL = math.max(1, auditJob.totalLines or 1)
    local doneL  = math.min(totalL, auditJob.doneLines or 0)
    local remSecs = math.max(0, (totalL - doneL) * estPerLine * 1.15)
    local totSecs = totalL * estPerLine * 1.15
    local timerTxt = ("Elapsed: %s   |   Est. left: ~%s   (est. total ~%s)"):format(
      fmtDuration(elapsed), fmtDuration(remSecs), fmtDuration(totSecs)
    )
    local hintTxt = "Hint: sends your ollama agent your functions one by one and audits them, saving the feedback in a cozy file right next to what it just audited!"
    local hint2Txt = "Sometimes this takes awhile, go grab a coffee while you wait."
    local boxW = math.min(w - 48, math.max(440, glue.textWidth(title) + 88, glue.textWidth(timerTxt) + 64))
    local wrapCols = math.floor((boxW - 44) / math.max(6, cw))
    local hintLines = wrapText(hintTxt, wrapCols)
    local hint2Lines = wrapText(hint2Txt, wrapCols)
    local boxH = lh * (4.8 + #hintLines + #hint2Lines) + bh + 46
    local bx0 = x + math.floor((w - boxW) * 0.5)
    local by0 = y + math.floor((h - boxH) * 0.5)

    d.rect(bx0, by0, boxW, boxH, C.panel)
    d.frame(bx0, by0, boxW, boxH, C.accent, 1)
    d.text(title, bx0 + math.floor((boxW - glue.textWidth(title)) * 0.5), by0 + 16, C.text)

    -- Subtle progress bar under title (line-weighted)
    local barW = boxW - 44
    local barX = bx0 + 22
    local barY = by0 + 18 + lh + 4
    d.rect(barX, barY, barW, 4, C.bar)
    local frac = math.max(0, math.min(1, doneL / totalL))
    d.rect(barX, barY, math.floor(barW * frac), 4, C.accent)

    local ty = barY + 12
    d.text(timerTxt, bx0 + math.floor((boxW - glue.textWidth(timerTxt)) * 0.5), ty, C.accent)

    local hy = ty + lh + 10
    for _, hl in ipairs(hintLines) do
      d.text(hl, bx0 + math.floor((boxW - glue.textWidth(hl)) * 0.5), hy, C.dim)
      hy = hy + lh
    end
    hy = hy + 6
    for _, hl in ipairs(hint2Lines) do
      d.text(hl, bx0 + math.floor((boxW - glue.textWidth(hl)) * 0.5), hy, C.dim)
      hy = hy + lh
    end

    local cLabel = "Cancel  (C)"
    local cbw = glue.textWidth(cLabel) + 22
    local cbx = bx0 + math.floor((boxW - cbw) * 0.5)
    local cby = by0 + boxH - bh - 14
    local hov = mx >= cbx and mx < cbx + cbw and my >= cby and my < cby + bh
    d.rect(cbx, cby, cbw, bh, hov and C.sel or C.bar)
    d.frame(cbx, cby, cbw, bh, C.divider, 1)
    d.text(cLabel, cbx + 11, cby + 4, C.text)
    buttons = { { id = "clear", x = cbx, y = cby, w = cbw, h = bh } }
  end
end

return AI

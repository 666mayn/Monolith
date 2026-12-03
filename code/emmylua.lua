-- code/emmylua.lua
-- Pure-Lua EmmyLua / LuaCATS parser, type resolver, LÖVE2D signature helper,
-- hover inspector, and Go-to-Definition index. No `love` dependency.

local BASE = ((...) or ""):match("^(.*%.)[^.]+$") or ""
local LoveAPI = require(BASE .. "love_api")

local EmmyLua = {}

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end

local function splitLines(src)
  local lines, n, pos = {}, 0, 1
  while true do
    local e = src:find("\n", pos, true)
    if not e then
      if pos <= #src then n = n + 1; lines[n] = (src:sub(pos):gsub("\r$", "")) end
      return lines
    end
    n = n + 1; lines[n] = (src:sub(pos, e - 1):gsub("\r$", "")); pos = e + 1
  end
end

-- Parse a single file's EmmyLua annotations, functions, and local type hints.
function EmmyLua.parse(path, src)
  local classes, symbols, varTypes = {}, {}, {}
  if type(src) ~= "string" or src == "" then
    return { classes = classes, symbols = symbols, varTypes = varTypes }
  end

  local lines = splitLines(src)
  local pendingDoc, pendingParams, pendingReturns = {}, {}, {}
  local pendingType, activeClass = nil, nil

  local function clearPending()
    pendingDoc, pendingParams, pendingReturns, pendingType = {}, {}, {}, nil
  end

  local function ensureClass(name, line)
    if not classes[name] then
      classes[name] = { name = name, fields = {}, methods = {}, file = path, line = line }
    end
    return classes[name]
  end

  for ln = 1, #lines do
    local line = lines[ln]
    local tag = line:match("^%s*%-%-%-@(.+)$")
    if tag then
      local cls, parent = tag:match("^class%s+([%w_%.]+)%s*:%s*([%w_%.]+)")
      if not cls then cls = tag:match("^class%s+([%w_%.]+)") end
      if cls then
        local c = ensureClass(cls, ln)
        if parent then c.parent = parent end
        if #pendingDoc > 0 then c.doc = table.concat(pendingDoc, " ") end
        activeClass = c
        pendingDoc = {}
      else
        local fldRest = tag:match("^field%s+(.+)$")
        if fldRest and activeClass then
          fldRest = fldRest:gsub("^public%s+", ""):gsub("^private%s+", ""):gsub("^protected%s+", "")
          local fname, ftype, fdoc = fldRest:match("^([%w_]+)%s+([%w_%.%[%]]+)%s*(.*)$")
          if fname then
            activeClass.fields[fname] = { name = fname, type = ftype, doc = trim(fdoc) }
          end
        else
          local pname, ptype, pdoc = tag:match("^param%s+([%w_%.]+)%s+([%w_%.%|%[%]]+)%s*(.*)$")
          if pname then
            pendingParams[#pendingParams + 1] = { name = pname, type = ptype, doc = trim(pdoc) }
          else
            local rtype, rdoc = tag:match("^return%s+([%w_%.%|%[%]]+)%s*(.*)$")
            if rtype then
              pendingReturns[#pendingReturns + 1] = { type = rtype, doc = trim(rdoc) }
            else
              local tname = tag:match("^type%s+([%w_%.]+)")
              if tname then pendingType = tname end
            end
          end
        end
      end
    elseif line:match("^%s*%-%-%-") then
      local docText = trim((line:gsub("^%s*%-%-%-+", "")))
      if docText ~= "" then pendingDoc[#pendingDoc + 1] = docText end
    else
      -- Not an EmmyLua comment: check for function header or typed variable
      local fnName, fnArgs = line:match("^%s*local%s+function%s+([%w_%.%:]+)%s*(%b())")
      if not fnName then fnName, fnArgs = line:match("^%s*function%s+([%w_%.%:]+)%s*(%b())") end
      if not fnName then fnName, fnArgs = line:match("^%s*([%w_%.]+)%s*=%s*function%s*(%b())") end

      if fnName then
        local doc = #pendingDoc > 0 and table.concat(pendingDoc, " ") or nil
        local retStr = #pendingReturns > 0 and pendingReturns[1].type or nil
        local sym = {
          name = fnName, sig = fnArgs, params = pendingParams, returns = pendingReturns,
          ret = retStr, doc = doc, file = path, line = ln,
        }
        symbols[fnName] = sym

        -- Attach method to class if `Class:method` or `Class.method`
        local owner, sep, meth = fnName:match("^([%w_%.]+)([%.:])([%w_]+)$")
        if owner and meth then
          local c = classes[owner]
          if c then
            c.methods[meth] = { name = meth, full = fnName, sig = fnArgs, ret = retStr, doc = doc, colon = (sep == ":"), line = ln }
          end
        end
        for _, p in ipairs(pendingParams) do
          varTypes[p.name] = p.type
        end
        clearPending()
        activeClass = nil
      else
        local varName, rhs = line:match("^%s*local%s+([%w_]+)%s*=%s*(.+)$")
        if not varName then varName, rhs = line:match("^%s*([%w_]+)%s*=%s*(.+)$") end
        if varName then
          if pendingType then
            varTypes[varName] = pendingType
          elseif rhs then
            local callee = rhs:match("^([%w_%.]+)%s*%(")
            if callee and LoveAPI.funcs[callee] and LoveAPI.funcs[callee].ret then
              varTypes[varName] = LoveAPI.funcs[callee].ret
            else
              local clsCtor = rhs:match("^([%w_]+)[%.:]new%s*%(")
              if clsCtor then varTypes[varName] = clsCtor end
            end
          end
          clearPending()
          activeClass = nil
        elseif line:find("%S") then
          clearPending()
          activeClass = nil
        end
      end
    end
  end

  return { classes = classes, symbols = symbols, varTypes = varTypes }
end

---------------------------------------------------------------------- index --

function EmmyLua.newIndex()
  return { files = {} }
end

function EmmyLua.set(idx, path, src)
  if not idx or not path then return end
  idx.files[path] = EmmyLua.parse(path, src)
end

function EmmyLua.remove(idx, path)
  if idx and path then idx.files[path] = nil end
end

local function findClass(idx, name)
  if not idx or not name then return nil end
  for _, f in pairs(idx.files) do
    if f.classes[name] then return f.classes[name] end
  end
  return nil
end

local function findSymbol(idx, name)
  if not idx or not name then return nil end
  for _, f in pairs(idx.files) do
    if f.symbols[name] then return f.symbols[name] end
  end
  return nil
end

-- Resolve the type of `objExpr` at `line` in `src` (handles `self`, local types, params, and classes).
function EmmyLua.resolveType(idx, src, line, objExpr)
  if not objExpr or objExpr == "" then return nil end
  if LoveAPI.types[objExpr] or findClass(idx, objExpr) then return objExpr end

  local parsed = src and EmmyLua.parse("(live)", src) or nil
  if objExpr == "self" and src and line then
    local lines = splitLines(src)
    for ln = math.min(line, #lines), 1, -1 do
      local owner = lines[ln]:match("^%s*function%s+([%w_%.]+):[%w_]+%s*%(")
      if owner then return owner end
    end
  end
  if parsed and parsed.varTypes[objExpr] then return parsed.varTypes[objExpr] end
  if idx then
    for _, f in pairs(idx.files) do
      if f.varTypes[objExpr] then return f.varTypes[objExpr] end
    end
  end
  return nil
end

-- Typed fields & methods for `objExpr.` or `objExpr:`
function EmmyLua.membersFor(idx, src, line, objExpr)
  local typeName = EmmyLua.resolveType(idx, src, line, objExpr)
  if not typeName then return {} end

  local out, seen = {}, {}
  local function add(text, kind, detail, doc)
    if seen[text] then return end
    seen[text] = true
    out[#out + 1] = { text = text, kind = kind, detail = detail, doc = doc }
  end

  local loveType = LoveAPI.types[typeName]
  if loveType then
    for name, info in pairs(loveType) do
      add(name, "api", info.sig .. (info.ret and (" -> " .. info.ret) or ""), info.doc)
    end
  end

  local cur, guard = findClass(idx, typeName), 0
  while cur and guard < 8 do
    for name, f in pairs(cur.fields) do
      add(name, "field", f.type, f.doc)
    end
    for name, m in pairs(cur.methods) do
      add(name, "method", (m.sig or "()") .. (m.ret and (" -> " .. m.ret) or ""), m.doc)
    end
    cur = cur.parent and findClass(idx, cur.parent) or nil
    guard = guard + 1
  end
  return out
end

--------------------------------------------------------------- call & hover --

-- Scan backwards from `col` (0-based) to find the enclosing `callee(arg1, arg2|`
function EmmyLua.signatureAt(idx, src, lineText, lineNum, col)
  if type(lineText) ~= "string" then return nil end
  local before = lineText:sub(1, col)
  local depth, commas, openPos = 0, 0, nil
  for i = #before, 1, -1 do
    local c = before:sub(i, i)
    if c == ")" then
      depth = depth + 1
    elseif c == "(" then
      if depth == 0 then openPos = i; break end
      depth = depth - 1
    elseif c == "," and depth == 0 then
      commas = commas + 1
    end
  end
  if not openPos then return nil end

  local callee = before:sub(1, openPos - 1):match("([%w_%.%:]+)%s*$")
  if not callee then return nil end

  local info = LoveAPI.funcs[callee]
  if info then
    return { name = callee, sig = info.sig, ret = info.ret, doc = info.doc, activeParam = commas + 1 }
  end

  local sym = findSymbol(idx, callee)
  if not sym and src then
    local live = EmmyLua.parse("(live)", src)
    sym = live.symbols[callee]
  end
  if sym then
    return { name = sym.name, sig = sym.sig, ret = sym.ret, doc = sym.doc, activeParam = commas + 1 }
  end

  local obj, meth = callee:match("^([%w_]+)[:.]([%w_]+)$")
  if obj and meth then
    local tname = EmmyLua.resolveType(idx, src, lineNum, obj)
    local lt = tname and LoveAPI.types[tname] and LoveAPI.types[tname][meth]
    if lt then
      return { name = tname .. ":" .. meth, sig = lt.sig, ret = lt.ret, doc = lt.doc, activeParam = commas + 1 }
    end
    local cls = tname and findClass(idx, tname)
    local m = cls and cls.methods[meth]
    if m then
      return { name = tname .. ":" .. meth, sig = m.sig, ret = m.ret, doc = m.doc, activeParam = commas + 1 }
    end
  end
  return nil
end

-- Extract the symbol chain under 0-based byte column `col`.
local function symbolAtCol(lineText, col)
  if type(lineText) ~= "string" then return nil end
  local p = math.max(1, math.min(col + 1, #lineText))
  if not lineText:sub(p, p):match("[%w_%.%:]") and p > 1 and lineText:sub(p - 1, p - 1):match("[%w_%.%:]") then
    p = p - 1
  end
  local s = p
  while s > 1 and lineText:sub(s - 1, s - 1):match("[%w_%.%:]") do s = s - 1 end
  local e = p
  while e < #lineText and lineText:sub(e + 1, e + 1):match("[%w_]") do e = e + 1 end
  local word = lineText:sub(s, e)
  if word == "" then return nil end
  return word
end

function EmmyLua.hoverAt(idx, src, lineText, lineNum, col)
  local symName = symbolAtCol(lineText, col)
  if not symName then return nil end

  local lfn = LoveAPI.funcs[symName]
  if lfn then
    return { title = symName .. lfn.sig, ret = lfn.ret, doc = lfn.doc }
  end

  local sym = findSymbol(idx, symName) or (src and EmmyLua.parse("(live)", src).symbols[symName])
  if sym then
    return { title = sym.name .. (sym.sig or "()"), ret = sym.ret, doc = sym.doc, file = sym.file, line = sym.line }
  end

  local obj, meth = symName:match("^([%w_]+)[:.]([%w_]+)$")
  if obj and meth then
    local tname = EmmyLua.resolveType(idx, src, lineNum, obj)
    if tname then
      local lt = LoveAPI.types[tname] and LoveAPI.types[tname][meth]
      if lt then return { title = tname .. ":" .. meth .. lt.sig, ret = lt.ret, doc = lt.doc } end
      local cls = findClass(idx, tname)
      local m = cls and cls.methods[meth]
      if m then return { title = tname .. ":" .. meth .. (m.sig or "()"), ret = m.ret, doc = m.doc, file = cls.file, line = m.line } end
      local f = cls and cls.fields[meth]
      if f then return { title = tname .. "." .. meth .. ": " .. f.type, doc = f.doc, file = cls.file, line = cls.line } end
    end
  end

  local cls = findClass(idx, symName)
  if cls then
    return { title = "class " .. cls.name .. (cls.parent and (" : " .. cls.parent) or ""), doc = cls.doc, file = cls.file, line = cls.line }
  end

  local varType = EmmyLua.resolveType(idx, src, lineNum, symName)
  if varType then
    return { title = symName .. ": " .. varType }
  end
  return nil
end

function EmmyLua.definitionAt(idx, src, lineText, lineNum, col)
  local symName = symbolAtCol(lineText, col)
  if not symName then return nil end

  local sym = findSymbol(idx, symName) or (src and EmmyLua.parse("(live)", src).symbols[symName])
  if sym and sym.file and sym.line then
    return { file = sym.file, line = sym.line, name = sym.name }
  end

  local cls = findClass(idx, symName)
  if cls and cls.file and cls.line then
    return { file = cls.file, line = cls.line, name = cls.name }
  end

  local obj, meth = symName:match("^([%w_]+)[:.]([%w_]+)$")
  if obj and meth then
    local tname = EmmyLua.resolveType(idx, src, lineNum, obj)
    local tcls = tname and findClass(idx, tname)
    if tcls then
      local m = tcls.methods[meth]
      if m and m.line then return { file = tcls.file, line = m.line, name = tname .. ":" .. meth } end
      return { file = tcls.file, line = tcls.line, name = tname }
    end
  end
  return nil
end

return EmmyLua

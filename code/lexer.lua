-- code/lexer.lua
-- Lua tokenizer for syntax highlighting. PURE LUA.
--
-- Works line by line and carries a small state across lines, so multi-line comments
-- (--[[ ]]), long strings ([[ ]]) and backslash-continued strings colour correctly.
--
--   local toks, endState = Lexer.lexLine(line, startState)
--     toks = { {s, e, type}, ... }   s/e are 1-based inclusive BYTE indices into `line`
--     type = "keyword" | "builtin" | "name" | "number" | "string" | "comment"
--          | "operator" | "bracket" | "space"
--
--   local cache = Lexer.newCache()          -- one per open file
--   buffer:listen(function(l) cache:invalidate(l) end)
--   local toks = cache:get(buffer.lines, lineNumber)   -- lexes lazily, only as far as asked

local Lexer = {}

local function set(list) local t = {} for _, v in ipairs(list) do t[v] = true end return t end

Lexer.KEYWORDS = set { "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
  "goto", "if", "in", "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while" }

-- Names worth colouring differently: Lua's standard library + LÖVE + LuaJIT.
Lexer.BUILTINS = set { "love", "self", "require", "print", "pairs", "ipairs", "type", "tostring",
  "tonumber", "table", "string", "math", "os", "io", "assert", "error", "pcall", "xpcall", "select",
  "unpack", "setmetatable", "getmetatable", "rawget", "rawset", "rawequal", "next", "jit", "bit", "ffi",
  "_G", "_VERSION", "coroutine", "package", "debug", "utf8", "loadstring", "load", "dofile", "collectgarbage" }

local KEYWORDS, BUILTINS = Lexer.KEYWORDS, Lexer.BUILTINS

-- Lex one line. state = nil | { long = <level>, comment = bool } | { quote = '"' or "'" }
function Lexer.lexLine(line, state)
  local toks, n = {}, 0
  local pos, len = 1, #line
  local function push(s, e, t) n = n + 1; toks[n] = { s, e, t } end
  local endState = nil

  -- continue something that started on an earlier line
  if state then
    if state.long then
      local close = "]" .. string.rep("=", state.long) .. "]"
      local s, e = line:find(close, 1, true)
      local t = state.comment and "comment" or "string"
      if s then push(1, e, t); pos = e + 1
      else
        if len > 0 then push(1, len, t) end
        return toks, state
      end
    elseif state.quote then
      -- a string continued with a trailing backslash
      local q = state.quote
      local pat = "[\\" .. q .. "]"
      local i = 1
      while true do
        local j = line:find(pat, i)
        if not j then if len > 0 then push(1, len, "string") end; return toks, nil end
        if line:sub(j, j) == "\\" then
          if j >= len then if len > 0 then push(1, len, "string") end; return toks, state end
          i = j + 2
        else push(1, j, "string"); pos = j + 1; break end
      end
    end
  end

  while pos <= len do
    local c = line:sub(pos, pos)
    local b = c:byte()
    if c == " " or c == "\t" then
      local _, e = line:find("^[ \t]+", pos)
      push(pos, e, "space"); pos = e + 1

    elseif c == "-" and line:sub(pos + 1, pos + 1) == "-" then
      local eq = line:match("^%-%-%[(=*)%[", pos)
      if eq then
        local close = "]" .. eq .. "]"
        local s, e = line:find(close, pos + 4 + #eq, true)
        if s then push(pos, e, "comment"); pos = e + 1
        else push(pos, len, "comment"); endState = { long = #eq, comment = true }; pos = len + 1 end
      else
        push(pos, len, "comment"); pos = len + 1
      end

    elseif c == "[" and line:match("^%[=*%[", pos) then
      local eq = line:match("^%[(=*)%[", pos)
      local close = "]" .. eq .. "]"
      local s, e = line:find(close, pos + 2 + #eq, true)
      if s then push(pos, e, "string"); pos = e + 1
      else push(pos, len, "string"); endState = { long = #eq }; pos = len + 1 end

    elseif c == '"' or c == "'" then
      local pat = "[\\" .. c .. "]"
      local i, done = pos + 1, false
      while not done do
        local j = line:find(pat, i)
        if not j then push(pos, len, "string"); pos = len + 1; done = true   -- unterminated
        elseif line:sub(j, j) == "\\" then
          if j >= len then push(pos, len, "string"); endState = { quote = c }; pos = len + 1; done = true
          else i = j + 2 end
        else push(pos, j, "string"); pos = j + 1; done = true end
      end

    elseif (b >= 48 and b <= 57) or (c == "." and line:match("^%.%d", pos)) then
      local _, e                                  -- Patch-4: `_` was a stray global here
      if line:match("^0[xX]", pos) then
        _, e = line:find("^0[xX]%x*%.?%x*", pos)
        local _, pe = line:find("^[pP][+-]?%d+", e + 1)
        if pe then e = pe end
      else
        _, e = line:find("^%d*%.?%d*", pos)
        local _, ee = line:find("^[eE][+-]?%d+", e + 1)
        if ee then e = ee end
      end
      local _, se = line:find("^[uUlLiI]+", e + 1)   -- LuaJIT suffixes: 10LL, 1i
      if se then e = se end
      push(pos, e, "number"); pos = e + 1

    elseif c:match("[%a_]") or b >= 128 then
      local _, e = line:find("^[%w_\128-\255]+", pos)
      local word = line:sub(pos, e)
      push(pos, e, KEYWORDS[word] and "keyword" or (BUILTINS[word] and "builtin" or "name"))
      pos = e + 1

    elseif c == "(" or c == ")" or c == "{" or c == "}" or c == "[" or c == "]" then
      push(pos, pos, "bracket"); pos = pos + 1

    else
      local _, e = line:find("^%.%.%.", pos)
      if not e then _, e = line:find("^%.%.", pos) end
      if not e then _, e = line:find("^[=~<>]=", pos) end
      if not e then _, e = line:find("^::", pos) end
      e = e or pos
      push(pos, e, "operator"); pos = e + 1
    end
  end
  return toks, endState
end

--------------------------------------------------------------------- cache --

local Cache = {}
Cache.__index = Cache

function Lexer.newCache()
  return setmetatable({ toks = {}, endState = {}, valid = 0 }, Cache)
end

-- line `l` (and everything below) changed
function Cache:invalidate(l)
  if l <= self.valid then self.valid = l - 1 end
end

-- tokens of line i, lexing forward from the last valid line if needed
function Cache:get(lines, i)
  if i > #lines then return {} end
  if i > self.valid then
    for j = self.valid + 1, i do
      local toks, es = Lexer.lexLine(lines[j], self.endState[j - 1])
      self.toks[j] = toks
      self.endState[j] = es or false
    end
    self.valid = i
  end
  return self.toks[i]
end

return Lexer

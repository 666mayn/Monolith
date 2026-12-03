-- suite/build.lua
-- The project builder behind the Build tool (Alt+4): turns the open project into a clean `<name>.love`.
--
-- ALLOWLIST, NOT BLOCKLIST. A file is packed only when it is something a running LÖVE game can use:
--   * main.lua (required) and conf.lua, at the project root
--   * code:    .lua files                                      (game code, maps/levels/*.lua, ultimate_ui/ui/*.lua ...)
--   * assets:  images, sounds, music, video, fonts, shaders, and plain data (.json .csv .txt ...) INSIDE a folder
--   * licences (LICENSE, COPYING ... any extension): fonts and libraries you ship usually require them
-- Everything else is simply never looked at: editor notes, README.md, .git, logs, backups, zips, psd/blend files,
-- caches... nothing has to be listed to be kept out. A short list of dev-only places is refused outright even though
-- their .lua files pass the extension test: the UI template's sandbox/ and exports/ folders, tests/, build/ output
-- and Monolith's own my_projects/. A folder that IS Monolith (it has suite/shell.lua) is refused entirely.
--
--   Build.classify(rel) -> true | false, reason       the one rule (also what the Build tool shows as "why excluded")
--   Build.collect(fs)   -> scan
--   Build.run(opts)     -> result | nil, err
--
-- fs  = { list(rel) -> dirs, files (names)   size(rel) -> bytes|nil   read(rel) -> bytes|nil, err }   (rel = project-relative, "" = root)
-- scan = { files = { {path,size,kind}... } sorted (main.lua first), excluded = { {path,reason}... }, excludedCount,
--          bytes, counts = { code=, asset=, data=, license= }, errors = { ... }, warnings = { ... } }
--
-- Pure Lua apart from the injected fs / writer. Output is a stored ZIP (suite/zip.lua).

local Zip = require("suite.zip")

local Build = {}

Build.CODE = { lua = true }
Build.ASSET = {
  png = true, jpg = true, jpeg = true, bmp = true, tga = true, dds = true,          -- images
  ogg = true, wav = true, mp3 = true, flac = true, xm = true, mod = true, it = true, s3m = true, -- sound / music
  ogv = true,                                                                        -- video
  ttf = true, otf = true, fnt = true, ttc = true,                                    -- fonts
  glsl = true, frag = true, vert = true,                                             -- shaders
}
Build.DATA = { json = true, csv = true, tsv = true, txt = true, dat = true, xml = true }

-- dev-only places (path prefixes, project-relative) refused even though their files would pass the extension test
Build.DEV_PREFIXES = {
  { "ultimate_ui/sandbox/", "UI editor sandbox (dev tool)" },
  { "ultimate_ui/exports/", "UI editor backup copies" },
  { "exports/",             "UI editor exports (already installed in the project)" },
  { "tests/",               "tests" },
  { "test/",                "tests" },
  { "ai_tests/",            "AI Assistant test fixtures" },
  { "build/",               "build output" },
  { "builds/",              "build output" },
  { "dist/",                "build output" },
  { "my_projects/",         "Monolith projects folder" },
  { "node_modules/",        "dev dependencies" },
}

local MAX_DEPTH, MAX_FILES, MAX_EXCLUDED_SHOWN = 16, 20000, 300

local function ext(name) return (name:match("%.([%w_]+)$") or ""):lower() end

local function isLicense(name)
  local n = name:lower()
  return n:find("^licen[sc]e") or n:find("^copying") or n:find("licen[sc]e[%.%w_]*$") and not n:find("%.lua$")
end

-- true -> pack it as (kind); false, reason -> leave it out
function Build.classify(rel)
  local lower = rel:lower()
  for _, p in ipairs(Build.DEV_PREFIXES) do
    if lower:sub(1, #p[1]) == p[1] then return false, p[2] end
  end
  if lower:match("%-audit%.txt$") then return false, "AI Assistant audit report" end
  local name = rel:match("([^/]+)$")
  for seg in rel:gmatch("[^/]+") do
    if seg:sub(1, 1) == "." then return false, "hidden file / folder" end
  end
  local atRoot = not rel:find("/", 1, true)
  local e = ext(name)
  if isLicense(name) then return true, "license" end
  if Build.CODE[e] then return true, "code" end
  if atRoot then return false, "root-level " .. (e ~= "" and ("." .. e) or "non-code") .. " file (put it in a folder like assets/ to ship it)" end
  if Build.ASSET[e] then return true, "asset" end
  if Build.DATA[e] then return true, "data" end
  return false, "not a game file type (." .. (e ~= "" and e or "no extension") .. ")"
end

------------------------------------------------------------------------ scan --

local function lowerSort(a, b) return a:lower() < b:lower() end

function Build.collect(fs)
  local scan = { files = {}, excluded = {}, excludedCount = 0, bytes = 0,
                 counts = { code = 0, asset = 0, data = 0, license = 0 }, errors = {}, warnings = {} }
  local seenRoot = {}

  local function exclude(rel, reason)
    scan.excludedCount = scan.excludedCount + 1
    if #scan.excluded < MAX_EXCLUDED_SHOWN then scan.excluded[#scan.excluded + 1] = { path = rel, reason = reason } end
  end

  local function walk(rel, depth)
    local dirs, files = fs.list(rel)
    table.sort(dirs, lowerSort); table.sort(files, lowerSort)
    for _, name in ipairs(files) do
      local path = rel == "" and name or (rel .. "/" .. name)
      if rel == "" then seenRoot[name] = true end
      local ok, kind = Build.classify(path)
      if ok then
        if #scan.files >= MAX_FILES then
          scan.errors[#scan.errors + 1] = "more than " .. MAX_FILES .. " files; is this the right folder?"
          return false
        end
        local size = fs.size and fs.size(path) or 0
        scan.files[#scan.files + 1] = { path = path, size = size or 0, kind = kind }
        scan.counts[kind] = (scan.counts[kind] or 0) + 1
        scan.bytes = scan.bytes + (size or 0)
      else
        exclude(path, kind)
      end
    end
    for _, name in ipairs(dirs) do
      local path = rel == "" and name or (rel .. "/" .. name)
      if rel == "" then seenRoot[name] = true end
      local ok, reason = true, nil
      if name:sub(1, 1) == "." then ok, reason = false, "hidden file / folder"
      else
        for _, p in ipairs(Build.DEV_PREFIXES) do
          if (path:lower() .. "/") == p[1] then ok, reason = false, p[2] end
        end
      end
      if not ok then
        exclude(path .. "/", reason)
      elseif depth < MAX_DEPTH then
        if walk(path, depth + 1) == false then return false end
      else
        exclude(path .. "/", "folders nested deeper than " .. MAX_DEPTH)
      end
    end
  end

  walk("", 1)

  if seenRoot["suite"] and #scan.files > 0 then
    local d, f = fs.list("suite")
    for _, n in ipairs(f) do if n == "shell.lua" then
      scan.errors[#scan.errors + 1] = "this folder is Monolith itself (it has suite/shell.lua), not a game; build one of your projects"
    end end
  end

  -- main.lua first, then conf.lua, then the rest alphabetically
  table.sort(scan.files, function(a, b)
    local function rank(p) return p == "main.lua" and 0 or (p == "conf.lua" and 1 or 2) end
    local ra, rb = rank(a.path), rank(b.path)
    if ra ~= rb then return ra < rb end
    return a.path:lower() < b.path:lower()
  end)

  local hasMain, hasConf = scan.files[1] and scan.files[1].path == "main.lua", false
  for _, f in ipairs(scan.files) do if f.path == "conf.lua" then hasConf = true end end
  if not hasMain then scan.errors[#scan.errors + 1] = "no main.lua at the project root: a .love needs one" end
  if not hasConf then scan.warnings[#scan.warnings + 1] = "no conf.lua: LÖVE will use its defaults (800x600 window, title 'Untitled')" end
  return scan
end

---------------------------------------------------------------------- checks --

local function syntaxError(text, name)
  local chunk, err = (loadstring or load)(text, "=" .. name)
  if not chunk then return tostring(err) end
end

-- strings that mean "this game reaches into Monolith / the dev tools"
local function devReferences(text)
  local out = {}
  if text:find("require%s*%(?%s*[\"']suite[%.%w_]*[\"']") then out[#out + 1] = "requires Monolith's suite/ (not packed)" end
  if text:find("ultimate_ui[%./]sandbox") then out[#out + 1] = "mentions ultimate_ui/sandbox (not packed: guard it with UI.hasSandbox())" end
  return out
end

-------------------------------------------------------------------------- run --

local function sanitizeName(name)
  name = tostring(name or "game"):gsub("[^%w_%-%.]+", "_"):gsub("^_+", ""):gsub("_+$", "")
  return name ~= "" and name or "game"
end
Build.fileName = function(name) return sanitizeName(name) .. ".love" end

-- opts = { fs, outPath = "<abs>/<name>.love", write = fn(path, bytes) -> true | nil, err, time = os.time() (optional) }
-- Returns { path, files, bytes (archive size), packedBytes, scan, warnings } or nil + reason.
function Build.run(opts)
  local scan = Build.collect(opts.fs)
  if #scan.errors > 0 then return nil, scan.errors[1], scan end
  local entries, warnings = {}, {}
  for _, w in ipairs(scan.warnings) do warnings[#warnings + 1] = w end
  local packed = 0
  for _, f in ipairs(scan.files) do
    local data, err = opts.fs.read(f.path)
    if not data then return nil, "cannot read " .. f.path .. ": " .. tostring(err), scan end
    if f.path:lower():match("%.lua$") then
      local serr = syntaxError(data, f.path)
      if serr then
        if f.path == "main.lua" or f.path == "conf.lua" then return nil, "syntax error in " .. serr, scan end
        warnings[#warnings + 1] = "syntax error in " .. serr
      end
      if f.path == "main.lua" or f.path == "conf.lua" then
        for _, r in ipairs(devReferences(data)) do warnings[#warnings + 1] = f.path .. " " .. r end
      end
    end
    entries[#entries + 1] = { name = f.path, data = data }
    packed = packed + #data
  end
  local bytes, zerr = Zip.build(entries, { time = opts.time })
  if not bytes then return nil, zerr, scan end
  -- the archive is read back and checked before it is written: never leave a broken .love behind
  local list, rerr = Zip.read(bytes)
  if not list or #list ~= #entries then return nil, "verification failed: " .. tostring(rerr or "file count differs"), scan end
  if list[1].name ~= "main.lua" then return nil, "verification failed: main.lua is not at the archive root", scan end
  local ok, werr = opts.write(opts.outPath, bytes)
  if not ok then return nil, "cannot write " .. opts.outPath .. ": " .. tostring(werr), scan end
  return { path = opts.outPath, files = #entries, bytes = #bytes, packedBytes = packed, scan = scan, warnings = warnings }
end

-- human size: 1.2 MB
function Build.sizeText(n)
  n = n or 0
  if n < 1024 then return n .. " B" end
  if n < 1048576 then return string.format("%.1f KB", n / 1024) end
  return string.format("%.1f MB", n / 1048576)
end

return Build

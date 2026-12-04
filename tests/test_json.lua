package.path = "./?.lua;./?/init.lua;" .. package.path

local passed, failed = 0, 0
local function eq(name, got, want)
  if got == want then passed = passed + 1
  else
    failed = failed + 1
    print(("FAIL  %s\n   got:  %s\n   want: %s"):format(name, tostring(got), tostring(want)))
  end
end
local function ok(name, cond) eq(name, not not cond, true) end

local Json = require("ai.json")

-- sparse arrays are written, not dropped
eq("encode hole in array", Json.encode({ 1, nil, 3 }), "[1,null,3]")
eq("encode {[1],[3]}", Json.encode({ [1] = 1, [3] = 3 }), "[1,null,3]")
eq("encode too-sparse -> object", Json.encode({ [1] = 1, [1000000] = 2 }), '{"1":1,"1000000":2}')
eq("encode mixed keys -> object", Json.encode({ 1, x = 2 }), '{"1":1,"x":2}')
eq("encode empty table", Json.encode({}), "{}")
eq("encode plain array", Json.encode({ 1, 2, 3 }), "[1,2,3]")
ok("encode bad key type errors", not pcall(Json.encode, { [true] = 1 }))
ok("encode circular errors", not pcall(function() local t = {}; t.t = t; return Json.encode(t) end))
do
  local deep = {}
  local cur = deep
  for _ = 1, 400 do cur[1] = {}; cur = cur[1] end
  ok("encode too deep errors", not pcall(Json.encode, deep))
end

-- null keeps positions
do
  local t = Json.decode("[1,null,3]")
  eq("decode null keeps index 1", t[1], 1)
  eq("decode null leaves hole", t[2], nil)
  eq("decode null keeps index 3", t[3], 3)
  local o = Json.decode('{"a":null,"b":2}')
  eq("decode object null", o.a, nil)
  eq("decode object value after null", o.b, 2)
end

-- numbers follow the JSON grammar
for _, bad in ipairs({ "[01]", "[-01]", "[1.]", "[.5]", "[1e]", "[1.e5]", "[1e+]", "[--1]", "[+1]" }) do
  local v, err = Json.decode(bad)
  ok("decode rejects " .. bad, v == nil and err ~= nil)
end
for _, good in ipairs({ { "[0]", 0 }, { "[-0.5]", -0.5 }, { "[1e5]", 1e5 }, { "[2.5E-2]", 0.025 }, { "[10]", 10 }, { "[-12.75e+1]", -127.5 } }) do
  local t, err = Json.decode(good[1])
  eq("decode accepts " .. good[1], t and t[1], good[2])
  eq("decode accepts " .. good[1] .. " (no error)", err, nil)
end

-- nesting is capped with a normal (nil, err) return, not a Lua stack overflow
do
  local v, err = Json.decode(string.rep("[", 100000))
  eq("decode deep [ returns nil", v, nil)
  ok("decode deep [ returns error string", type(err) == "string")
  local v2, err2 = Json.decode(string.rep('{"a":', 100000))
  eq("decode deep { returns nil", v2, nil)
  ok("decode deep { returns error string", type(err2) == "string")
  local okDepth = Json.decode(string.rep("[", 150) .. string.rep("]", 150))
  ok("decode 150 levels still fine", type(okDepth) == "table")
end

-- escapes / surrogates
eq("decode \\u00e9", Json.decode('["\\u00e9"]')[1], "\195\169")
eq("decode surrogate pair", Json.decode('["\\ud83d\\ude00"]')[1], "\240\159\152\128")
eq("decode lone high surrogate -> U+FFFD", Json.decode('["\\ud83d"]')[1], "\239\191\189")
eq("decode lone low surrogate -> U+FFFD", Json.decode('["\\ude00"]')[1], "\239\191\189")

-- unchanged behaviour
eq("trailing garbage rejected", select(2, Json.decode('{"a":1}x')), "trailing characters")
eq("bad escape rejected", select(2, Json.decode('"\\x"')), "invalid escape \\x")
eq("roundtrip nested", Json.decode(Json.encode({ a = { 1, 2, { b = "x" } } })).a[3].b, "x")

print(("test_json: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

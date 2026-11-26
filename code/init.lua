-- code/init.lua
-- require("suite.code") -> { Buffer, Lexer, Errors, View, Workspace }
-- Pure Lua; the only things it needs from outside are the `host` and `draw` tables
-- described at the top of view.lua and the `fs` described at the top of workspace.lua.
local BASE = ((...) or "code") .. "."
return {
  Buffer = require(BASE .. "buffer"),
  Lexer = require(BASE .. "lexer"),
  Errors = require(BASE .. "errors"),
  View = require(BASE .. "view"),
  Workspace = require(BASE .. "workspace"),
}

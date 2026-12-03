-- code/init.lua
-- require("code") -> { Buffer, Lexer, Errors, View, Workspace, Console, Search, Complete }
-- Pure Lua; the only things it needs from outside are the `host` and `draw` tables
-- described at the top of view.lua and the `fs` described at the top of workspace.lua.
local BASE = ((...) or "code") .. "."
return {
  Buffer = require(BASE .. "buffer"),
  Lexer = require(BASE .. "lexer"),
  Errors = require(BASE .. "errors"),
  View = require(BASE .. "view"),
  Workspace = require(BASE .. "workspace"),
  Console = require(BASE .. "console"),
  Search = require(BASE .. "search"),
  Complete = require(BASE .. "complete"),
  EmmyLua = require(BASE .. "emmylua"),
}

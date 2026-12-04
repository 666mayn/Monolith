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

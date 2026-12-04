local PREFIX = ...
if PREFIX:sub(-5) == ".init" then PREFIX = PREFIX:sub(1, -6) end
PREFIX = PREFIX .. "."

local dock = require(PREFIX .. "dock")
local boot = require(PREFIX .. "boot")

return {
  _VERSION = "0.1.0",
  new = dock.new,
  conf = boot.conf,
  childInfo = boot.childInfo,
  display = require(PREFIX .. "display"),
  layout = require(PREFIX .. "layout"),
  sync = require(PREFIX .. "sync"),
  spawn = require(PREFIX .. "spawn"),
  serial = require(PREFIX .. "serial"),
}

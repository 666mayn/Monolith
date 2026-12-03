-- main.lua : Monolith entry point. Everything real lives in suite/.
--
--   love .                  start (Code tool)
--   love . --tool=map       start in another tool   (ids: code, map, ui, build)
--   love . --project=mygame            start with that project open
--
-- To add a tool: write suite/tools/<name>.lua (see the contract at the top of suite/shell.lua)
-- and add one Shell.register(...) line below.

local Shell = require("suite.shell")

-- The main loop is Monolith's own so the Frame Limit (Code > Options > VSync / Frame Limit) is enforced after
-- every frame. See suite/framerate.lua.
local FrameRate = require("suite.framerate")
love.run = FrameRate.run

Shell.register(require("suite.tools.code"))
Shell.register(require("suite.tools.map"))
Shell.register(require("suite.tools.ui"))
Shell.register(require("suite.tools.build"))   -- pack the open project into a clean .love
Shell.register(require("suite.tools.ai"))      -- local Ollama AI Assistant (one function at a time)
Shell.register(require("suite.tools.updater")) -- pop-out only (MONOLITH > Updates)
Shell.register(require("suite.tools.tool_installer")) -- curated & community tool installer tab
require("suite.tool_grabber").registerAll(Shell) -- auto-wire curated & manual tools

function love.load(args)          Shell.load(args) end
function love.update(dt)          Shell.update(dt) end
function love.draw()              Shell.draw() end
function love.resize(w, h)        Shell.resize(w, h) end
function love.keypressed(k, sc, rep)  Shell.keypressed(k, sc, rep) end
function love.keyreleased(k, sc)  Shell.keyreleased(k, sc) end
function love.textinput(t)        Shell.textinput(t) end
function love.mousepressed(x, y, b, touch, presses) Shell.mousepressed(x, y, b, presses) end
function love.mousereleased(x, y, b) Shell.mousereleased(x, y, b) end
function love.mousemoved(x, y, dx, dy) Shell.mousemoved(x, y, dx, dy) end
function love.wheelmoved(dx, dy)  Shell.wheelmoved(dx, dy) end
function love.gamepadpressed(j, b) Shell.gamepadpressed(j, b) end
function love.filedropped(file)   Shell.filedropped(file) end
function love.directorydropped(path) Shell.directorydropped(path) end   -- drop a game folder = open it as the project
function love.quit()              return Shell.quit() end   -- true = abort quit (unsaved changes)

-- the window freezes on a snapshot while it is being resized (suite/resizefreeze.lua)
require("suite.resizefreeze").install{ frozenUpdate = Shell.updateFrozen }

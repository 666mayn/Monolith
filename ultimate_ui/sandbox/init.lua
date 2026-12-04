local ROOT = (...):match("^(.*)%.[^.]+$")
local config = require(ROOT .. ".sandbox.config")

local sandbox = {}
local attached = false

function sandbox.requested(args)
    local env = os.getenv("UI_SANDBOX")
    if env and env ~= "" and env ~= "0" then return true end
    if type(args) == "table" then
        for _, v in pairs(args) do
            if v == "--sandbox" then return true end
        end
    end
    return false
end

function sandbox.attach(opts)
    if attached then return end
    attached = true
    opts = opts or {}
    local host = opts.host or love
    local embedded = opts.host ~= nil
    local alwaysSandbox = opts.alwaysSandbox == true

    local ui_state = require(ROOT .. ".src.ui_state")
    local menu_input = require(ROOT .. ".src.menu_input")
    local keybinds = require(ROOT .. ".src.keybinds")
    local controller = require(ROOT .. ".src.controller")
    local other_settings = require(ROOT .. ".src.other_settings")
    local texture_filter_manager = require(ROOT .. ".src.texture_filter_manager")
    local crt_manager = require(ROOT .. ".src.crt_manager")
    local intro_sequence = require(ROOT .. ".src.intro_sequence")
    local loading_screen = require(ROOT .. ".src.loading_screen")
    local ui_sounds = require(ROOT .. ".src.ui_sounds")
    local debuglog = require(ROOT .. ".src.debuglog")
    local screens = require(ROOT .. ".sandbox.screens")
    local overlay = require(ROOT .. ".sandbox.overlay")
    local session = require(ROOT .. ".sandbox.session")
    local watcher = require(ROOT .. ".sandbox.watcher")
    local editor = require(ROOT .. ".sandbox.editor")
    local tutorial = require(ROOT .. ".sandbox.tutorial")
    local widgets = require(ROOT .. ".ui.widgets")

    local clock = 0
    local panelOpen = false
    local showLog = false
    local hidden = false
    local padMode = false
    local autoReload = config.autoReload
    local pendingShot = nil          -- filename waiting for the next frame
    local wipeArmedUntil = 0
    local virtualDown = {}           -- gamepad buttons "held" by the fake pad
    local lines = {}                 -- event-log ring buffer
    local toast, toastAt = nil, 0
    local saveToast, saveToastAt = nil, 0   -- the big save toast: { text, kind }
    local presets = {}               -- config.presets that fit this desktop
    local orig = {}                  -- the game's own callbacks

    local hotkeyOf = {}
    for action, keys in pairs(config.keys) do
        for _, k in ipairs(keys) do hotkeyOf[k] = action end
    end

    local function push(msg)
        lines[#lines + 1] = msg
        if #lines > 200 then table.remove(lines, 1) end
    end

    local function log(fmt, ...)
        local ok, msg = pcall(string.format, tostring(fmt), ...)
        msg = ok and msg or tostring(fmt)
        print("[sandbox] " .. msg)
        push(msg)
        toast, toastAt = msg, clock
    end

    local function event(fmt, ...)
        local ok, msg = pcall(string.format, tostring(fmt), ...)
        push(ok and msg or tostring(fmt))
    end

    local origDebugLog = debuglog.log
    debuglog.log = function(fmt, ...)
        local ok, msg = pcall(string.format, tostring(fmt), ...)
        push("[game] " .. (ok and msg or tostring(fmt)))
        return origDebugLog(fmt, ...)
    end

    editor.setLogger(log)
    tutorial.configure{
        enabled = opts.hintsOn, state = opts.hintState, onDismiss = opts.onHintDismiss,
        hasEdits = editor.hasEdits,
    }
    editor.setExportTarget{ dir = opts.exportDir, mirror = opts.exportMirror }
    editor.setOnExported(function()
        if autoReload then watcher.start(config.watchIgnore, opts.watchRoot) end
        if opts.onExported then pcall(opts.onExported) end
    end)
    editor.setNotifier(function(text, kind) saveToast, saveToastAt = { text = text, kind = kind }, clock end)
    loading_screen.holdWhile(function() return editor.active() end)
    local origWidgetsDraw = widgets.draw
    widgets.draw = function(def, ...)
        editor.seen(def)
        return origWidgetsDraw(def, ...)
    end

    local function buildPresets()
        local dw, dh = love.window.getDesktopDimensions()
        presets = {}
        for _, p in ipairs(config.presets) do
            if p[1] <= dw and p[2] <= dh then presets[#presets + 1] = p end
        end
    end

    local function setWindowSize(w, h)
        if love.window.getFullscreen() then
            log("leave fullscreen first (Settings > Other > Fullscreen)")
            return false
        end
        love.window.updateMode(w, h, {})
        if love.resize then love.resize(love.graphics.getDimensions()) end
        return true
    end

    local function cycleWindowSize()
        if #presets == 0 then return log("no presets fit this desktop") end
        local cw, ch = love.graphics.getDimensions()
        local nextIndex = 1
        for i, p in ipairs(presets) do
            if p[1] == cw and p[2] == ch then nextIndex = i % #presets + 1 break end
        end
        local p = presets[nextIndex]
        if setWindowSize(p[1], p[2]) then log("window %dx%d", p[1], p[2]) end
    end

    local origIsDown = controller.isDown
    controller.isDown = function(id)
        if padMode then
            local button = controller.getButton(id)
            if button and virtualDown[button] then return true end
        end
        return origIsDown(id)
    end

    local function setPadMode(on)
        padMode = on
        virtualDown = {}
        log("virtual gamepad %s", on and "ON (arrows=D-pad Z=A X=B C=X V=Y Enter=Start)" or "off")
    end

    local function saveSession()
        local w, h = love.graphics.getDimensions()
        session.save({
            screen = screens.currentId(),
            base = screens.base(),
            window = w .. "x" .. h,
            panel = panelOpen, log = showLog, hidden = hidden,
            pad = padMode, reload = autoReload,
        })
    end

    local restarting = false
    local function restart(reason)
        if restarting then return end   -- quit is async; don't ask twice
        restarting = true
        log("restarting (%s)", reason)
        pcall(function()
            local old = love.filesystem.getInfo("ultimate_ui_export_log.txt") and love.filesystem.read("ultimate_ui_export_log.txt") or ""
            love.filesystem.write("ultimate_ui_export_log.txt", old .. os.date("%H:%M:%S ") .. "RESTART: " .. tostring(reason) .. "\n")
        end)
        saveSession()
        if opts.onRestart then restarting = false; return opts.onRestart(reason) end
        love.event.quit("restart")
    end

    local function restoreSession()
        local saved = config.restoreOnLaunch and session.load() or {}
        local function flag(v, default) if v == nil then return default end return v == "1" end

        panelOpen = flag(saved.panel, false)
        showLog = flag(saved.log, false)
        hidden = false   -- never restored: a saved "hidden" made the overlay vanish on every launch
        autoReload = flag(saved.reload, config.autoReload)
        if flag(saved.pad, false) then padMode = true end

        local w, h = (saved.window or ""):match("^(%d+)x(%d+)$")
        if w then
            local cw, ch = love.graphics.getDimensions()
            if tonumber(w) ~= cw or tonumber(h) ~= ch then setWindowSize(tonumber(w), tonumber(h)) end
        end

        if config.skipIntro then
            while intro_sequence.isActive() do intro_sequence.skip() end
        end

        if saved.screen and screens.isValid(saved.screen) then
            screens.jump(saved.screen, saved.base)
            log("restored screen: %s", saved.screen)
        else
            log("sandbox on -- press F1 for help")
        end
    end

    local function wipeSaves()
        if clock > wipeArmedUntil then
            wipeArmedUntil = clock + 3
            return log("RESET EVERYTHING? press %s again within 3s: wipes saved settings AND all F11 editor edits and restarts at the placeholder game. exports/ is NOT touched",
                string.upper(config.keys.wipe[1]))
        end
        wipeArmedUntil = 0
        for _, file in ipairs(config.saveFiles) do
            if love.filesystem.getInfo(file) then love.filesystem.remove(file) end
        end
        texture_filter_manager.init()
        crt_manager.init()
        keybinds.init()
        controller.init()
        other_settings.init()
        log("saved settings + editor edits wiped -- restarting at the placeholder defaults (exports/ untouched)")
        restart("reset everything")
    end

    local ACTIONS = {
        panel = function() if hidden then hidden = false panelOpen = true else panelOpen = not panelOpen end end,
        resize = cycleWindowSize,
        pad = function() setPadMode(not padMode) end,
        log = function() showLog = not showLog end,
        restart = function() restart("manual") end,
        reload = function()
            autoReload = not autoReload
            if autoReload then watcher.start(config.watchIgnore, opts.watchRoot) end
            log("auto-reload %s", autoReload and "ON" or "off")
        end,
        loading = function()
            local seconds = ui_sounds.loadingDuration(3)
            loading_screen.start("sandbox-preview", seconds, "LOADING...")
            log("loading screen preview (%.1fs)", seconds)
        end,
        wipe = wipeSaves,
        saveDir = function()
            local dir = love.filesystem.getSaveDirectory()
            log("save folder: %s", dir)
            love.system.openURL("file://" .. dir)
        end,
        hide = function()
            if alwaysSandbox then
                hidden = false
                log("sandbox status is always on in the UI editor")
            else
                hidden = not hidden
            end
        end,
        edit = function() editor.toggle() end,
        shot = function() pendingShot = os.date("sandbox_%Y%m%d_%H%M%S.png") end,
    }

    local function handleHotkey(key)
        local action = hotkeyOf[key]
        if action and ACTIONS[action] then
            local ok, err = pcall(ACTIONS[action])
            if not ok then log("sandbox error: %s", tostring(err)) end
            return true
        end
        local target = panelOpen and config.jump[key]
        if target then
            if screens.jump(target) then log("jumped to %s", target) end
            return true
        end
        return false
    end

    local function keyName(action)
        local k = config.keys[action] and config.keys[action][1] or "?"
        return string.upper(k)
    end

    local function buildInfo()
        local w, h = love.graphics.getDimensions()
        local id = screens.currentId()
        local info = {}

        local uiScale = math.max(0.5, math.min(2, h / 1080))
        local flags = {}
        if padMode then flags[#flags + 1] = "PAD" end
        if autoReload then flags[#flags + 1] = "AUTO-RELOAD" end
        if editor.active() then flags[#flags + 1] = "EDIT" end
        info.strip = string.format("SANDBOX | %s | %dx%d | %s%s",
            id, w, h, table.concat(flags, " "),
            (#flags > 0 and " | " or "") .. keyName("panel") .. " = help | " .. keyName("edit") .. " = edit")
        info.hints = editor.hints()

        if toast and clock - toastAt < 4 then
            info.toast = { text = toast, alpha = math.min(1, (4 - (clock - toastAt))) }
        end
        local SAVE_TOAST_SECONDS = 3.5
        if saveToast and clock - saveToastAt < SAVE_TOAST_SECONDS then
            local age = clock - saveToastAt
            info.saveToast = { text = saveToast.text, kind = saveToast.kind,
                alpha = math.min(1, (SAVE_TOAST_SECONDS - age) * 2), slide = math.min(1, age * 8) }
        end
        if showLog then info.log = lines end

        if panelOpen then
            local rows = {}
            local function heading(t) rows[#rows + 1] = { heading = t } end
            local function kv(k, v) rows[#rows + 1] = { key = k, value = tostring(v) } end

            heading("STATE")
            local base = (id ~= "game" and id ~= "main" and id ~= "pause") and (" (from " .. screens.base() .. ")") or ""
            kv("screen", id .. base)
            kv("cursor row", screens.cursor() or "-")
            local capK, capC = keybinds.getCapturingAction(), controller.getCapturingAction()
            kv("rebinding", capK and ("keyboard: " .. capK) or capC and ("pad: " .. capC) or "no")
            kv("window", string.format("%dx%d  (uiScale %.2f)", w, h, uiScale))
            kv("texture filter", texture_filter_manager.getActive().id)
            kv("crt filter", crt_manager.getActive().id)
            kv("gamepads", string.format("%d real, virtual %s", love.joystick.getJoystickCount(), padMode and "ON" or "off"))
            kv("mouse", string.format("%d, %d", love.mouse.getPosition()))
            kv("fps", love.timer.getFPS())
            kv("watching", autoReload and (watcher.count() .. " .lua files") or "off")

            heading("JUMP TO SCREEN")
            local keys = {}
            for k in pairs(config.jump) do keys[#keys + 1] = k end
            table.sort(keys)
            for _, k in ipairs(keys) do kv(k, config.jump[k]) end

            heading("HOTKEYS")
            kv(keyName("resize"), "window size")
            kv(keyName("pad"), "virtual gamepad")
            kv(keyName("log"), "event log")
            kv(keyName("restart"), "restart")
            kv(keyName("reload"), "auto-reload")
            kv(keyName("loading"), "loading preview")
            kv(keyName("wipe"), "RESET everything (twice)")
            kv(keyName("saveDir"), "save folder")
            kv(keyName("hide"), "hide overlay")
            kv(keyName("shot"), "screenshot")

            heading("EDITOR")
            kv(keyName("edit"), "edit mode")
            kv("B", "background")
            kv("[ ]", "blur")
            kv("Shift+F", "all fonts")
            kv("- =", "dim")
            kv("Ctrl+E", "export page")
            kv("Ctrl+Shift+E", "export all")
            info.rows = rows
        end
        return info
    end

    orig.load = host.load
    host.load = function(...)
        if orig.load then orig.load(...) end
        buildPresets()
        if not embedded then love.window.setTitle(love.window.getTitle() .. "  [SANDBOX]") end
        local ok, err = pcall(restoreSession)
        if not ok then log("could not restore session: %s", tostring(err)) end
        tutorial.start()
        watcher.start(config.watchIgnore, opts.watchRoot)
    end

    orig.update = host.update
    host.update = function(dt)
        clock = clock + dt
        if autoReload then
            local changed = (not editor.exporting()) and watcher.update(dt, config.watchInterval) or nil
            if changed then return restart(changed .. " changed") end
        end
        editor.update()
        if orig.update then orig.update(dt) end
    end

    orig.draw = host.draw
    host.draw = function()
        local outerCanvas = love.graphics.getCanvas and love.graphics.getCanvas() or nil
        if overlay.setTargetCanvas then overlay.setTargetCanvas(outerCanvas) end
        editor.seenAll()
        if orig.draw then orig.draw() end
        if pendingShot then
            love.graphics.captureScreenshot(pendingShot)
            log("screenshot: %s/%s", love.filesystem.getSaveDirectory(), pendingShot)
            pendingShot = nil
            return
        end
        local okE, errE = pcall(editor.draw)
        if not okE then push("[draw] editor: " .. tostring(errE)) print("[sandbox] editor.draw failed: " .. tostring(errE)) end
        if alwaysSandbox then hidden = false end
        if not hidden then
            local okO, errO = pcall(function() overlay.draw(buildInfo()) end)
            if not okO then
                push("[draw] overlay: " .. tostring(errO))
                print("[sandbox] overlay failed: " .. tostring(errO))
                pcall(function()
                    love.graphics.push("all")
                    if love.graphics.getCanvas and love.graphics.getCanvas() ~= outerCanvas then
                        pcall(love.graphics.setCanvas, outerCanvas)
                    end
                    pcall(love.graphics.setShader)
                    pcall(love.graphics.origin)
                    love.graphics.setColor(1, 0.3, 0.3, 1)
                    love.graphics.print("SANDBOX OVERLAY ERROR (see console): " .. tostring(errO):sub(1, 160), 8, 8)
                    love.graphics.pop()
                end)
            end
        end
        pcall(editor.drawCut)
        local okT, errT = pcall(tutorial.draw)
        if not okT then push("[draw] tutorial: " .. tostring(errT)) print("[sandbox] tutorial failed: " .. tostring(errT)) end
    end

    orig.keypressed = host.keypressed
    host.keypressed = function(key, scancode, isrepeat)
        if not keybinds.isCapturing() then
            if not isrepeat then event("key  %s", key) end
            if editor.keypressed(key) then return end
            if handleHotkey(key) then return end
            if editor.active() and not editor.passesKey(key) then return end
            local button = padMode and config.padMap[key]
            if button then
                virtualDown[button] = true
                if host.gamepadpressed then host.gamepadpressed(nil, button) end
                return
            end
        end
        if orig.keypressed then orig.keypressed(key, scancode, isrepeat) end
    end

    orig.keyreleased = host.keyreleased
    host.keyreleased = function(key, scancode)
        local button = padMode and config.padMap[key]
        if button then virtualDown[button] = nil end
        if orig.keyreleased then orig.keyreleased(key, scancode) end
    end

    orig.mousepressed = host.mousepressed
    host.mousepressed = function(x, y, button, ...)
        event("mouse %d  at %d,%d  (%s)", button, x, y, screens.currentId())
        if tutorial.mousepressed(x, y, button) then return end   -- the tutorial card is on top of everything
        if editor.mousepressed(x, y, button) then return end   -- edit mode: clicks select widgets
        if orig.mousepressed then orig.mousepressed(x, y, button, ...) end
    end

    orig.textinput = host.textinput
    host.textinput = function(text)
        if editor.textinput(text) then return end
        if orig.textinput then orig.textinput(text) end
    end

    orig.gamepadpressed = host.gamepadpressed
    host.gamepadpressed = function(joystick, button)
        event("pad  %s%s", button, joystick and "" or "  (virtual)")
        if orig.gamepadpressed then orig.gamepadpressed(joystick, button) end
    end

    orig.quit = host.quit
    host.quit = function(...)
        saveSession()
        if orig.quit then return orig.quit(...) end
    end
end

return sandbox

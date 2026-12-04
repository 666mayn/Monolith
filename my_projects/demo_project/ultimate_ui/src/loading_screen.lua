local loading_screen = {}

local DEFAULTS = {
    isLoading = false,
    loadTimer = 0,
    loadTimerMax = 2.0,
    loadTarget = nil,   -- caller-defined string, e.g. "game" | "level2"
    loadLabel = "LOADING...",
}

local state = {}
for k, v in pairs(DEFAULTS) do state[k] = v end

local onStart = nil
local isStillWaiting = nil
local onFinish = nil
local holdWhile = nil   -- optional dev hook: while it returns true the screen just stays up

function loading_screen.getState() return state end

function loading_screen.holdWhile(fn) holdWhile = fn end

function loading_screen.init()
    for k, v in pairs(DEFAULTS) do state[k] = v end
end

function loading_screen.configure(opts)
    onStart = opts.onStart
    isStillWaiting = opts.isStillWaiting
    onFinish = opts.onFinish
end

function loading_screen.start(target, duration, label)
    state.isLoading = true
    state.loadTimer = duration or 2.0
    state.loadTimerMax = state.loadTimer
    state.loadTarget = target
    state.loadLabel = label or "LOADING..."
    if onStart then onStart(target) end
end

function loading_screen.update(dt)
    if not state.isLoading then return false end
    if holdWhile and holdWhile() then return true end

    state.loadTimer = state.loadTimer - dt
    if state.loadTimer <= 0 then
        state.loadTimer = 0

        local target = state.loadTarget
        if isStillWaiting and isStillWaiting(target) then
            return true
        end

        state.isLoading = false
        state.loadTarget = nil
        if onFinish then onFinish(target) end
    end

    return true
end

return loading_screen

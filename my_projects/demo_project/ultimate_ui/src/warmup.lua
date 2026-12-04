local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")   -- the library folder (this file lives in src/)
local debuglog = require(ROOT .. ".src.debuglog")

local warmup = {}

local jobs = {}
local nextJob = 1
local frames = 0

local START_AFTER = 6    -- frames to leave the video alone first, so it starts smoothly
local EVERY = 4          -- then one job every this many frames

function warmup.add(name, fn)
    jobs[#jobs + 1] = { name = name, fn = fn }
end

function warmup.clear()
    jobs, nextJob, frames = {}, 1, 0
end

function warmup.isDone()
    return nextJob > #jobs
end

local function run(job)
    local t0 = love.timer.getTime()
    local ok, err = pcall(job.fn)
    local ms = (love.timer.getTime() - t0) * 1000
    if ok then
        debuglog.log("warmup: %s (%.0f ms)", job.name, ms)
    else
        debuglog.warn("warmup: %s failed: %s", job.name, tostring(err))
    end
end

function warmup.update()
    if warmup.isDone() then return end
    frames = frames + 1
    if frames < START_AFTER or (frames - START_AFTER) % EVERY ~= 0 then return end
    local job = jobs[nextJob]
    nextJob = nextJob + 1
    run(job)
end

function warmup.finish()
    while not warmup.isDone() do
        local job = jobs[nextJob]
        nextJob = nextJob + 1
        run(job)
    end
end

return warmup

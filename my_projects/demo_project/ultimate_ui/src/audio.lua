local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")   -- the library folder (this file lives in src/)
local debuglog = require(ROOT .. ".src.debuglog")

local audio = {
    globalSFXVolume = 0.3,
    globalMusicVolume = 0.4,
}

local sfxCache = {}   -- path -> Source or false (failed to load)
local music = nil     -- current music Source

local function clamp01(v)
    return math.max(0, math.min(1, v or 0))
end

function audio.setSFXVolume(v)
    audio.globalSFXVolume = clamp01(v)
end

function audio.setMusicVolume(v)
    audio.globalMusicVolume = clamp01(v)
    if music then music:setVolume(audio.globalMusicVolume) end
end

local function loadSFX(path)
    local src = sfxCache[path]
    if src == nil then
        local ok, loaded = pcall(love.audio.newSource, path, "static")
        if ok then
            src = loaded
        else
            debuglog.warn("audio: could not load sfx '%s' (missing file?)", path)
            src = false
        end
        sfxCache[path] = src
    end
    return src or nil
end

function audio.clearSFXCache()
    sfxCache = {}
end

function audio.getSFXDuration(path)
    local src = loadSFX(path)
    return src and src:getDuration() or nil
end

function audio.playSFX(path, volumeScale)
    local src = loadSFX(path)
    if not src then return nil end
    local instance = src:clone() -- clone so overlapping plays don't cut each other off
    instance:setVolume(audio.globalSFXVolume * (volumeScale or 1))
    instance:play()
    return instance
end

function audio.playMusic(path)
    audio.stopMusic()
    local ok, src = pcall(love.audio.newSource, path, "stream")
    if not ok then
        debuglog.warn("audio: could not load music '%s' (missing file?)", path)
        return
    end
    music = src
    music:setLooping(true)
    music:setVolume(audio.globalMusicVolume)
    music:play()
end

function audio.stopMusic()
    if music then
        music:stop()
        music = nil
    end
end

return audio

-- code/love_api.lua
-- Compact LÖVE 11.x API signatures, return types, object methods, and short docs.
-- Pure Lua, used by code/emmylua.lua for typed completion, signature hints, and hover docs.

local LoveAPI = {}

-- Function signatures: [fullName] = { sig = "(...)", ret = "Type", doc = "..." }
LoveAPI.funcs = {
  -- love.graphics
  ["love.graphics.draw"] = { sig = "(drawable, x?, y?, r?, sx?, sy?, ox?, oy?, kx?, ky?)", doc = "Draws a Drawable object (Image, Canvas, SpriteBatch, Text, etc.)." },
  ["love.graphics.drawInstanced"] = { sig = "(mesh, instancecount, x?, y?, r?, sx?, sy?, ox?, oy?)", doc = "Draws multiple instances of a Mesh." },
  ["love.graphics.drawLayer"] = { sig = "(texture, layerindex, x?, y?, r?, sx?, sy?, ox?, oy?)", doc = "Draws a layer of an ArrayImage." },
  ["love.graphics.print"] = { sig = "(text, x?, y?, r?, sx?, sy?, ox?, oy?, kx?, ky?)", doc = "Draws text on screen using the active Font." },
  ["love.graphics.printf"] = { sig = "(text, x, y, limit, align?, r?, sx?, sy?, ox?, oy?)", doc = "Draws formatted wrapped text with alignment." },
  ["love.graphics.rectangle"] = { sig = "(mode, x, y, width, height, rx?, ry?, segments?)", doc = "Draws a rectangle ('fill' or 'line')." },
  ["love.graphics.circle"] = { sig = "(mode, x, y, radius, segments?)", doc = "Draws a circle ('fill' or 'line')." },
  ["love.graphics.ellipse"] = { sig = "(mode, x, y, radiusx, radiusy, segments?)", doc = "Draws an ellipse." },
  ["love.graphics.line"] = { sig = "(x1, y1, x2, y2, ...)", doc = "Draws lines between points." },
  ["love.graphics.polygon"] = { sig = "(mode, ...)", doc = "Draws a polygon from vertex coordinates." },
  ["love.graphics.points"] = { sig = "(x, y, ...)", doc = "Draws one or more points." },
  ["love.graphics.arc"] = { sig = "(drawmode, x, y, radius, angle1, angle2, segments?)", doc = "Draws a filled or stroked arc." },
  ["love.graphics.clear"] = { sig = "(r?, g?, b?, a?, clearstencil?, cleardepth?)", doc = "Clears the screen or active Canvas." },
  ["love.graphics.setColor"] = { sig = "(red, green, blue, alpha?)", doc = "Sets the active drawing color (0..1)." },
  ["love.graphics.getColor"] = { sig = "()", ret = "number, number, number, number", doc = "Gets the current drawing color." },
  ["love.graphics.setBackgroundColor"] = { sig = "(red, green, blue, alpha?)", doc = "Sets the background clear color." },
  ["love.graphics.setFont"] = { sig = "(font)", doc = "Sets an already-loaded Font as current." },
  ["love.graphics.getFont"] = { sig = "()", ret = "love.Font", doc = "Gets the current Font object." },
  ["love.graphics.setNewFont"] = { sig = "(filename?, size?)", ret = "love.Font", doc = "Creates and sets a new Font." },
  ["love.graphics.newImage"] = { sig = "(filename, settings?)", ret = "love.Image", doc = "Creates a new Image from a file or ImageData." },
  ["love.graphics.newCanvas"] = { sig = "(width?, height?, settings?)", ret = "love.Canvas", doc = "Creates a new offscreen render target Canvas." },
  ["love.graphics.newFont"] = { sig = "(filename?, size?)", ret = "love.Font", doc = "Creates a new Font." },
  ["love.graphics.newImageFont"] = { sig = "(filename, glyphs, extraspacing?)", ret = "love.Font", doc = "Creates a bitmap Font from an image." },
  ["love.graphics.newQuad"] = { sig = "(x, y, width, height, sw, sh)", ret = "love.Quad", doc = "Creates a new Quad for texture atlases." },
  ["love.graphics.newShader"] = { sig = "(pixelcode, vertexcode?)", ret = "love.Shader", doc = "Creates a new GLSL Shader." },
  ["love.graphics.newSpriteBatch"] = { sig = "(texture, maxsprites?, usage?)", ret = "love.SpriteBatch", doc = "Creates a SpriteBatch for fast batched sprite rendering." },
  ["love.graphics.newParticleSystem"] = { sig = "(texture, buffer?)", ret = "love.ParticleSystem", doc = "Creates a new ParticleSystem." },
  ["love.graphics.newMesh"] = { sig = "(vertices, mode?, usage?)", ret = "love.Mesh", doc = "Creates a new textured or colored Mesh." },
  ["love.graphics.newText"] = { sig = "(font, textstring?)", ret = "love.Text", doc = "Creates a new drawable Text object." },
  ["love.graphics.setCanvas"] = { sig = "(canvas?, ...)", doc = "Captures drawing operations to a Canvas (nil to reset)." },
  ["love.graphics.setShader"] = { sig = "(shader?)", doc = "Sets or resets the active Shader." },
  ["love.graphics.setScissor"] = { sig = "(x?, y?, width?, height?)", doc = "Sets or resets the scissor clipping rectangle." },
  ["love.graphics.setBlendMode"] = { sig = "(mode, alphamode?)", doc = "Sets the blending mode ('alpha', 'add', 'multiply', etc.)." },
  ["love.graphics.setDefaultFilter"] = { sig = "(min, mag?, anisotropy?)", doc = "Sets default texture scaling filter ('nearest', 'linear')." },
  ["love.graphics.getDimensions"] = { sig = "()", ret = "number, number", doc = "Gets width and height of the window." },
  ["love.graphics.getWidth"] = { sig = "()", ret = "number", doc = "Gets the width of the window." },
  ["love.graphics.getHeight"] = { sig = "()", ret = "number", doc = "Gets the height of the window." },
  ["love.graphics.push"] = { sig = "(stack?)", doc = "Copies and pushes the current coordinate transform." },
  ["love.graphics.pop"] = { sig = "()", doc = "Pops the current coordinate transformation." },
  ["love.graphics.translate"] = { sig = "(dx, dy)", doc = "Translates the coordinate system." },
  ["love.graphics.rotate"] = { sig = "(angle)", doc = "Rotates the coordinate system in radians." },
  ["love.graphics.scale"] = { sig = "(sx, sy?)", doc = "Scales the coordinate system." },

  -- love.audio
  ["love.audio.newSource"] = { sig = "(filename, type)", ret = "love.Source", doc = "Creates a new audio Source ('static' or 'stream')." },
  ["love.audio.play"] = { sig = "(source)", doc = "Plays the specified Source." },
  ["love.audio.stop"] = { sig = "(source?)", doc = "Stops the specified Source or all sources." },
  ["love.audio.setVolume"] = { sig = "(volume)", doc = "Sets the master volume (0.0 to 1.0)." },

  -- love.filesystem
  ["love.filesystem.read"] = { sig = "(name, size?)", ret = "string, number", doc = "Reads the contents of a file." },
  ["love.filesystem.write"] = { sig = "(name, data, size?)", ret = "boolean, string", doc = "Writes data to a file in the save directory." },
  ["love.filesystem.getInfo"] = { sig = "(path, filtertype?)", ret = "table", doc = "Gets info (type, size, modtime) about a file or directory." },
  ["love.filesystem.getDirectoryItems"] = { sig = "(dir)", ret = "table", doc = "Returns a table with the names of files and subdirectories." },
  ["love.filesystem.load"] = { sig = "(name)", ret = "function, string", doc = "Loads a Lua file without running it." },
  ["love.filesystem.newFile"] = { sig = "(filename, mode?)", ret = "love.File", doc = "Creates a new File object." },

  -- love.keyboard / love.mouse
  ["love.keyboard.isDown"] = { sig = "(key, ...)", ret = "boolean", doc = "Checks whether one or more keys are currently pressed." },
  ["love.mouse.getPosition"] = { sig = "()", ret = "number, number", doc = "Returns the current x and y position of the mouse." },
  ["love.mouse.isDown"] = { sig = "(button, ...)", ret = "boolean", doc = "Checks whether a mouse button is down." },

  -- love.math / love.timer / love.window / love.event / love.physics
  ["love.math.random"] = { sig = "(min?, max?)", ret = "number", doc = "Generates a pseudo-random number." },
  ["love.math.noise"] = { sig = "(x, y?, z?, w?)", ret = "number", doc = "Generates Simplex or Perlin noise in [0, 1]." },
  ["love.timer.getDelta"] = { sig = "()", ret = "number", doc = "Returns the time between the last two frames." },
  ["love.timer.getTime"] = { sig = "()", ret = "number", doc = "Returns high-precision elapsed time in seconds." },
  ["love.timer.getFPS"] = { sig = "()", ret = "number", doc = "Returns the current frames per second." },
  ["love.window.getMode"] = { sig = "()", ret = "number, number, table", doc = "Gets display width, height, and window flags." },
  ["love.window.setMode"] = { sig = "(width, height, flags?)", ret = "boolean", doc = "Sets display mode and properties of the window." },
  ["love.event.quit"] = { sig = "(exitstatus?)", doc = "Adds a quit event to the queue." },
  ["love.physics.newWorld"] = { sig = "(xg?, yg?, sleep?)", ret = "love.World", doc = "Creates a new Box2D physics World." },
  ["love.physics.newBody"] = { sig = "(world, x?, y?, type?)", ret = "love.Body", doc = "Creates a new physics Body ('static', 'dynamic', 'kinematic')." },
  ["love.physics.newFixture"] = { sig = "(body, shape, density?)", ret = "love.Fixture", doc = "Creates and attaches a Fixture to a Body." },
}

-- LÖVE object types and their methods (for `obj:` / `obj.` completion & signatures)
LoveAPI.types = {
  ["love.Image"] = {
    getWidth = { sig = "()", ret = "number", doc = "Gets the width of the Image." },
    getHeight = { sig = "()", ret = "number", doc = "Gets the height of the Image." },
    getDimensions = { sig = "()", ret = "number, number", doc = "Gets width and height of the Image." },
    setFilter = { sig = "(min, mag?, anisotropy?)", doc = "Sets the filter mode for this Image." },
    setWrap = { sig = "(horiz, vert?)", doc = "Sets the wrap mode for this Image." },
    release = { sig = "()", ret = "boolean", doc = "Immediately frees the underlying GPU resource." },
  },
  ["love.Canvas"] = {
    getWidth = { sig = "()", ret = "number", doc = "Gets the width of the Canvas." },
    getHeight = { sig = "()", ret = "number", doc = "Gets the height of the Canvas." },
    getDimensions = { sig = "()", ret = "number, number", doc = "Gets width and height of the Canvas." },
    setFilter = { sig = "(min, mag?, anisotropy?)", doc = "Sets the filter mode for this Canvas." },
    renderTo = { sig = "(func)", doc = "Temporarily activates this Canvas and calls `func`." },
    newImageData = { sig = "(slice?, mipmap?, x?, y?, w?, h?)", ret = "love.ImageData", doc = "Generates ImageData from Canvas contents." },
    release = { sig = "()", ret = "boolean", doc = "Immediately frees the Canvas." },
  },
  ["love.Font"] = {
    getWidth = { sig = "(text)", ret = "number", doc = "Determines the horizontal width of a line of text." },
    getHeight = { sig = "()", ret = "number", doc = "Gets the height of the Font in pixels." },
    getWrap = { sig = "(text, wraplimit)", ret = "number, table", doc = "Computes wrapped width and wrapped lines." },
    setFilter = { sig = "(min, mag?, anisotropy?)", doc = "Sets the filter mode for the Font." },
    getLineHeight = { sig = "()", ret = "number", doc = "Gets the line height multiplier." },
    setLineHeight = { sig = "(height)", doc = "Sets the line height multiplier." },
  },
  ["love.Shader"] = {
    send = { sig = "(name, value, ...)", doc = "Sends a uniform value to the Shader." },
    sendColor = { sig = "(name, color, ...)", doc = "Sends one or more colors to the Shader." },
    hasUniform = { sig = "(name)", ret = "boolean", doc = "Checks whether a uniform exists in the Shader." },
    getWarnings = { sig = "()", ret = "string", doc = "Gets compiler warnings/errors for the Shader." },
  },
  ["love.Source"] = {
    play = { sig = "()", ret = "boolean", doc = "Starts playing the Source." },
    stop = { sig = "()", doc = "Stops playing the Source." },
    pause = { sig = "()", doc = "Pauses the Source." },
    isPlaying = { sig = "()", ret = "boolean", doc = "Returns whether the Source is currently playing." },
    setLooping = { sig = "(loop)", doc = "Sets whether the Source should loop." },
    setVolume = { sig = "(volume)", doc = "Sets the current volume (0..1)." },
    setPitch = { sig = "(pitch)", doc = "Sets the pitch multiplier." },
    clone = { sig = "()", ret = "love.Source", doc = "Creates an independent clone sharing the same audio data." },
  },
  ["love.Quad"] = {
    getViewport = { sig = "()", ret = "number, number, number, number", doc = "Gets x, y, w, h of the Quad." },
    setViewport = { sig = "(x, y, w, h, sw?, sh?)", doc = "Sets the Quad viewport." },
  },
  ["love.SpriteBatch"] = {
    add = { sig = "(quad?, x?, y?, r?, sx?, sy?, ox?, oy?)", ret = "number", doc = "Adds a sprite to the batch." },
    set = { sig = "(spriteindex, quad?, x?, y?, r?, sx?, sy?)", doc = "Changes a sprite in the batch." },
    clear = { sig = "()", doc = "Removes all sprites from the batch." },
    flush = { sig = "()", doc = "Immediately uploads batch changes to the GPU." },
    getCount = { sig = "()", ret = "number", doc = "Gets the number of sprites currently in the batch." },
  },
  ["love.ParticleSystem"] = {
    emit = { sig = "(numparticles)", doc = "Emits a burst of particles." },
    update = { sig = "(dt)", doc = "Updates the particle simulation." },
    start = { sig = "()", doc = "Starts emitting particles." },
    stop = { sig = "()", doc = "Stops emitting particles." },
    setPosition = { sig = "(x, y)", doc = "Sets the emitter position." },
    setParticleLifetime = { sig = "(min, max?)", doc = "Sets min/max lifetime of particles in seconds." },
    getCount = { sig = "()", ret = "number", doc = "Gets the number of active particles." },
  },
  ["love.Text"] = {
    set = { sig = "(textstring)", doc = "Replaces the contents of the Text object." },
    setf = { sig = "(textstring, wraplimit, alignmode)", doc = "Replaces contents with wrapped/aligned text." },
    getWidth = { sig = "(index?)", ret = "number", doc = "Gets the width of the Text." },
    getHeight = { sig = "(index?)", ret = "number", doc = "Gets the height of the Text." },
    getDimensions = { sig = "(index?)", ret = "number, number", doc = "Gets width and height of the Text." },
  },
  ["love.World"] = {
    update = { sig = "(dt, velocityiterations?, positioniterations?)", doc = "Advances the Box2D physics simulation." },
    setCallbacks = { sig = "(beginContact?, endContact?, preSolve?, postSolve?)", doc = "Sets collision callbacks." },
    getBodies = { sig = "()", ret = "table", doc = "Returns a table with all Bodies in the World." },
    destroy = { sig = "()", doc = "Destroys the World and all objects in it." },
  },
  ["love.Body"] = {
    getPosition = { sig = "()", ret = "number, number", doc = "Returns the position of the Body." },
    setPosition = { sig = "(x, y)", doc = "Sets the position of the Body." },
    getLinearVelocity = { sig = "()", ret = "number, number", doc = "Gets linear velocity (vx, vy)." },
    setLinearVelocity = { sig = "(x, y)", doc = "Sets linear velocity (vx, vy)." },
    applyForce = { sig = "(fx, fy, x?, y?)", doc = "Applies a continuous force to the Body." },
    applyLinearImpulse = { sig = "(ix, iy, x?, y?)", doc = "Applies an instantaneous impulse." },
    destroy = { sig = "()", doc = "Destroys the Body." },
  },
  ["love.File"] = {
    open = { sig = "(mode)", ret = "boolean, string", doc = "Opens the File ('r', 'w', or 'a')." },
    close = { sig = "()", ret = "boolean", doc = "Closes the File." },
    read = { sig = "(bytes?)", ret = "string, number", doc = "Reads data from the File." },
    write = { sig = "(data, size?)", ret = "boolean, string", doc = "Writes data to the File." },
  },
}

return LoveAPI

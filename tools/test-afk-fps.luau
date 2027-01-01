local fs = require("@lune/fs")
local src = fs.readFile("src/gameplay.lua"):match("%-%- FPS Limit.-\n%-%- Modifier cards")
assert(src)
require("@lune/luau").load([[
local now, cap, worker = 0, nil, nil
local os = { clock = function() return now end }
local cfg = {auto_fps = true}
local Hub = {connections = {}, Match = {}}
local env = {ZenoHub = Hub}
local task = {spawn = function(f) worker = coroutine.create(f) end, wait = coroutine.yield}
local function setfpscap(v) cap = v end
local function connect(_, f) return f end
local UIS = {InputBegan = {Connect = connect}, InputChanged = {Connect = connect}}
local Enum = {UserInputType = {MouseButton2 = 2, MouseMovement = 3}}
]] .. src .. [[

local function tickAt(t)
    now = t
    assert(coroutine.resume(worker))
end
tickAt(0)
tickAt(59)
assert(cap == 0)
tickAt(60)
assert(cap == 10)
Hub.Match.afkClick = now
Hub.connections[1]({UserInputType = 2})
assert(cap == 10)
tickAt(62)
Hub.connections[2]({UserInputType = 3})
assert(cap == 0)
cfg.fps_cap, cfg.afk_seconds, cfg.afk_fps = 120, 5, 15
tickAt(67)
assert(cap == 15)
Hub.connections[1]({UserInputType = 1})
assert(cap == 120)
tickAt(72)
Hub.connections[3].Disconnect()
assert(cap == 120)
cfg.auto_fps = false
applyFPS()
tickAt(150)
assert(cap == 120)
]])()
print("AFK FPS passed")

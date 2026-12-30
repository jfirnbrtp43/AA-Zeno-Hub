-- Megumi's Ritual and the Holy Warlord rule, cut out of src/abilities.lua: lune run tools/regression/ritual_test
local fs, luau = require("@lune/fs"), require("@lune/luau")
local src = fs.readFile("src/abilities.lua"):gsub("\r\n", "\n")
local a = assert(src:find('local RITUAL, WARLORD', 1, true))
local code = src:sub(a, assert(src:find("-- One pass over our units.", a, true)) - 1)

local now, near, units, casts, picks = 100, false, {}, {}, {}
local cfg = { warlord_mode = "Auto" }
local function unit(id, attrs)
    return { _stats = { id = { Value = id } }, attrs = attrs or {}, GetAttribute = function(s, k) return s.attrs[k] end }
end
local NEXT = { [2] = 1, [1] = 3, [3] = 2 } -- the order seen live
local reach, served
local lag = 0 -- seconds the next answer takes
local env = setmetatable({
    cfg = cfg, os = { clock = function() return now end }, allMine = function() return units end, ready = function() return true end,
    Core = { log = function() end }, enemyNear = function(_, r) reach = r return near end,
    cast = function(u, why) table.insert(casts, why) if u.attrs._mahoragamode then now += lag assert(now - (served or -99) >= 1, "pressed inside the server cooldown") served = now lag = 0 end if u.attrs._mahoragamode then u.attrs._mahoragamode = NEXT[u.attrs._mahoragamode] end return true end,
    Game = { invoke = function(name, u, pick) assert(name == "use_custom_unit_control") table.insert(picks, pick) u.attrs[pick] = true return true end },
}, { __index = getfenv and getfenv() or _G })
local runRitual, runWarlord = luau.load(code .. "\nreturn runRitual, runWarlord", { environment = env, injectGlobals = true })()

local meg = unit("megumi2_evolved")
units = { meg }
runRitual(units) runRitual(units)
assert(#casts == 1, "one cast, then the 6 s summon is waited for")
local w = unit("mahoraga", { _mahoragamode = 2, _mahoraga_baserange = 30, _mahoraga_takedowns = 0, _mahoraga_completed = false })
units = { meg, w }
now += 100
runRitual(units)
assert(#casts == 1, "never a second sacrifice while the Warlord is out")

local function run(s) for _ = 1, s * 4 do now += 0.25 runWarlord() end end
near = true run(5)
assert(w.attrs._mahoragamode == 1 and reach == 15, "an enemy in reach: Boss")
local n = #casts run(5) assert(#casts == n, "no presses once the mode is right")
near = false run(2) assert(w.attrs._mahoragamode == 1, "a short gap does not switch")
run(5) assert(w.attrs._mahoragamode == 3, "nobody in reach: Attack")
near, lag = true, 0.8 run(6) assert(w.attrs._mahoragamode == 1, "Attack to Boss is two presses, also when the first answer is slow")
cfg.warlord_mode = "Defend" run(5) assert(w.attrs._mahoragamode == 2, "a picked mode is kept")

assert(#picks == 0, "no adaptation before 50 takedowns")
w.attrs._mahoraga_takedowns = 50 run(4)
assert(picks[1] == "_mahoraga_adaptation_third", "Adapted Slash first")
w.attrs._mahoraga_completed = true n = #picks run(10) assert(#picks == n, "stops when complete")
units = { meg } now += 100 runRitual(units)
assert(casts[#casts] == "ritual", "casts again once no Warlord is out")
print("ritual_test ok")

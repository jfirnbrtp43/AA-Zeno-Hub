-- Offline check of the prices (src/game.lua) and the Idol placement order (src/autoplay.lua): lune run tools/autoplay-sim/cost_test
local fs, luau = require("@lune/fs"), require("@lune/luau")
local function cut(path, from, to)
    local src = fs.readFile(path):gsub("\r\n", "\n")
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end

local W = { scale = 1, idol = 0 } -- the fake match
local function val(v) return { Value = v } end
local function folder(kids) return { FindFirstChild = function(_, n) return kids()[n] end } end
local mods = folder(function() return { player_cost_scale = val(W.scale) } end)
local env = {
    workspace = folder(function() return { _DATA = folder(function() return { GameModifiers = mods } end) } end),
    LP = { GetAttribute = function() return W.idol end },
}
local Game = luau.load("local workspace, LP = ...\nlocal Game = {}\n" .. cut("src/game.lua", "local function value(", "-- Match-only values")
    .. cut("src/game.lua", "-- Prices and ranges", "\nreturn Game") .. "\nreturn Game")(env.workspace, env.LP)
local function unit(mul) return folder(function() return { _stats = folder(function() return { upgrade_cost_multiplier = val(mul) } end) } end) end
local function prices(scale, idol, mul)
    W.scale, W.idol = scale, idol
    return Game.spawnScale(), Game.upgradeScale(unit(mul)), Game.highCost()
end
local function same(a, b) return math.abs(a - b) < 1e-9 end
local sp, up, high = prices(1.75, 0, 1)
assert(sp == 1.75 and up == 1.75 and high, "High Cost II without Idol")
sp, up, high = prices(1.75, 1, 0.8)
assert(sp == 1 and up == 1 and not high, "Idol negates it")
sp, up, high = prices(1, 1, 0.8)
assert(sp == 1 and same(up, 0.8) and not high, "normal run: Idol only makes upgrades cheaper")
sp, up, high = prices(0.7, 0, 1)
assert(same(sp, 0.7) and same(up, 0.7) and not high, "a cheap run")

local cfg, ord = { opening = true }, { 1, 2, 3, 4, 5, 6 }
local sortPlace, choose = luau.load("local cfg, placeOrd, Game = ...\n" .. cut("src/autoplay.lua", "local function isIdol(", "-- Next slot to place:")
    .. cut("src/autoplay.lua", "local function choose(", "local function farmAt(") .. "\nreturn sortPlace, choose")(cfg, function(s) return ord[s] end, Game)
local function team() -- the user's Place Order: Idol first, then two farms, then units
    local t = {}
    for slot, id in { "hoshino_2_evolved", "bulma", "elyssia_evolved", "speedwagon", "erwin" } do
        table.insert(t, { slot = slot, farm = id == "bulma" or id == "speedwagon", cost = 1000, h = { id = id, def = { name = id } } })
    end
    return t
end
local function order(high) local t = team() sortPlace(t, high) local r = {} for _, e in t do table.insert(r, e.slot) end return table.concat(r, " "), t end
assert(order(true) == "1 2 3 4 5", "High Cost: Idol first")
assert(order(false) == "2 3 4 1 5", "normal: after the farms, the rest keeps its order")
cfg.focus_farm = true
assert(order(true) == "1 2 4 3 5" and order(false) == "2 4 1 3 5", "Focus Farm keeps Idol's rule")
cfg.focus_farm = false
ord = { 6, 1, 2, 3, 4 }
assert(order(true) == "1 2 3 4 5" and order(false) == "2 3 4 5 1", "Idol last in the list")
ord = { 1, 2, 3, 4, 5 }

W.scale, W.idol = 1.5, 0
local _, t = order(true)
t[1].cost, t[2].cost, t[3].cost = 1500, 900, 1300
assert(choose(t, 1400, 100, false) == nil, "High Cost: no farm bought while saving for Idol")
assert(choose(t, 1500, 100, false).slot == 1, "Idol as soon as she is affordable")
t[1].cost = 9000
assert(choose(t, 1400, 100, false) == nil and choose(t, 1400, 100, true).slot == 3, "far off: one attacker on an empty map only")
print("cost_test ok")

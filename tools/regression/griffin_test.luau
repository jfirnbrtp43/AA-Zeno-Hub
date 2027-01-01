-- Griffin's sacrifice: the Sacrifice rule (src/abilities.lua) and his part of Auto Play (src/autoplay.lua): lune run tools/regression/griffin_test
local fs, luau = require("@lune/fs"), require("@lune/luau")
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local function cut(path, from, to)
    local src = fs.readFile(path):gsub("\r\n", "\n")
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end
local ELFY = { name = "Elfy", cost = 1000, spawn_cap = 6, damage = 1, upgrade = {} }
for i, c in { 1800, 2600, 3600, 4600, 5400, 5500 } do ELFY.upgrade[i] = { cost = c } end -- maxed = 24,500 (four are just short)
local defs = { leafa_evolved = ELFY, femto_egg = { name = "Griffin", cost = 1000 }, a = { name = "A", cost = 1500, damage = 5 }, bulma = { name = "Bulby", cost = 500, farm_amount = 100 } }

local now, units, money, log, foes = 100, {}, 0, {}, nil
local delayed = {}
local function val(v) return { Value = v } end
local function unit(id, x, z, lvl, max, spent)
    local u = { Parent = true, attrs = {}, _stats = { id = val(id), upgrade = val(lvl or 0), max_upgrade = val(max or 6), total_spent = val(spent or 0), range = val(28), uuid = val(id) } }
    u.pos = Vector3.new(x, 0, z)
    u.GetPivot = function() return { Position = u.pos } end
    u.FindFirstChild = function(_, k) return u[k] end
    u._stats.FindFirstChild = function(_, k) return u._stats[k] end
    table.insert(units, u)
    return u
end
local castResult = true
local price, discount = 1, 1
local Game = {
    spawnScale = function() return price end, upgradeScale = function() return price * discount end, state = function() return foes or { hp = 100, max_hp = 100 } end,
    invoke = function(name, u)
        if name == "upgrade_unit_ingame" then
            local cost = math.ceil(ELFY.upgrade[u._stats.upgrade.Value + 1].cost * price * discount)
            if money < cost then return false end
            money -= cost u._stats.upgrade.Value += 1 u._stats.total_spent.Value += cost
            return true
        end
        assert(name == "use_active_attack")
        table.insert(log, "CAST")
        if castResult then
            local keep = {}
            for _, m in units do if m._stats.id.Value ~= "leafa_evolved" then table.insert(keep, m) end end
            units = keep
            u._stats.id.Value = "griffith_reincarnation"
        end
        return castResult
    end,
}
local Hub = { connections = {}, UI = { Library = { Notify = function(_, t) table.insert(log, t) end } } }
local Abilities = {}
Hub.Abilities = Abilities
local G = { Hub = Hub, Core = { log = function(...) table.insert(log, table.concat({ ... }, " ")) end }, Game = Game, defs = defs, Vector3 = Vector3,
    Abilities = Abilities, os = { clock = function() return now end }, task = { spawn = function() end, delay = function(_, f) table.insert(delayed, f) end },
    hotbarIds = { leafa_evolved = true, femto_egg = true, a = true, bulma = true }, smartOn = function() return true end, allMineSrc = nil }
setmetatable(G, { __index = _G })
local rule = cut("src/abilities.lua", "local GRIFFIN, SAC_YEN", "local function allMine()") .. "local allMine = MINE\n" .. cut("src/abilities.lua", "local sacPlan, sacAt", "-- Weapon form (Buddha)")
G.MINE = function() return units end
G.type, G.ipairs, G.pairs, G.pcall, G.tostring, G.table, G.math, G.workspace = type, ipairs, pairs, pcall, tostring, table, math, {}
local runSacrifice, sacReset = luau.load(rule .. "\nreturn runSacrifice, sacReset", { environment = G, injectGlobals = true })()

-- Auto Play's half
local cfg = { limit = { 0, 0, 0, 0, 0, 0 }, ulimit = { 0, 0, 0, 0, 0, 0 }, distance = 50 }
local hb = { { id = "a", uuid = "a", def = defs.a }, { id = "bulma", uuid = "bulma", def = defs.bulma }, { id = "femto_egg", uuid = "femto_egg", def = defs.femto_egg }, { id = "leafa_evolved", uuid = "leafa_evolved", def = ELFY } }
local ground = function() return true end
for k, v in { cfg = cfg, hb = hb, STEP = 2, stad = function() return false end, myUnits = function() return units end, placementCap = function(h) return h.def.spawn_cap or 3 end,
    isFarm = function(d) return (d.farm_amount or 0) > 0 end, paysBack = function() return true end, plannedRange = function() return 28 end, pickedSpot = function() return nil end, auraPoint = function() return nil end,
    AutoPlay = { center = function() end }, pathPoint = function() return Vector3.new(0, 0, 0) end, spotFree = function() return true end,
    slotOf = function(bar, u) for s, h in bar do if h.uuid == u._stats.uuid.Value and h.id == u._stats.id.Value then return s end end end,
    cell = function(ix, iz) return ground(ix * 2, iz * 2) and { pos = Vector3.new(ix * 2, 0, iz * 2), cls = "G" } or nil end } do G[k] = v end
local Sac, slotCap = luau.load(cut("src/autoplay.lua", "local Sac = { ID", "-- What rank() needs to know") .. cut("src/autoplay.lua", "function Sac.zone(placed)", "local copyNo = 0")
    .. cut("src/autoplay.lua", "function Sac.push(units)", "-- Upgrade candidates by Upgrade Limit") .. "\nreturn Sac, slotCap", { environment = G, injectGlobals = true })()
Hub.AutoPlay = { sacWait = function() return Sac.on() and not Sac.push(units) end }
local function sec(n) for _ = 1, n do now += 1 runSacrifice() end end

-- Spread: exactly on the dot, and it builds on the levels that stand
local function total(levels) local t = 0 for _, l in levels do t += ELFY.cost for i = 1, l do t += ELFY.upgrade[i].cost end end return t end
local best = Abilities.spread(ELFY, 1, 6, 1)
assert(total(best) >= 100000 and total(best) < 101000, "close to 100k")
local have = Abilities.spread(ELFY, 1, 6, 1, { { lvl = 6, spent = 24500 }, { lvl = 3, spent = 9000 }, { lvl = 3, spent = 9000 }, { lvl = 3, spent = 9000 } })
assert(#have >= 4 and have[4] >= 3 and total(have) >= 100000, "no copy is planned below its level")
local plain = Abilities.spread(ELFY, 1, 6, 1, { { lvl = 6, spent = 24500 }, { lvl = 6, spent = 24500 }, { lvl = 6, spent = 24500 }, { lvl = 6, spent = 24500 } })
assert(#plain >= 5, "four maxed Elfys are 98,000: extra copies are needed")

-- Zone: outside everyone's reach, between them ground for the buffers
local z = Sac.zone({})
local d = z.pos.Magnitude
assert(d >= 28 + 3 + 5 and d <= 28 + 3 + 18, "he stands just past the team: " .. d)
Sac.spot = nil
ground = function(x) return x < 0 end
assert(Sac.zone({}).pos.X < 0, "only where there is ground")
Sac.spot, ground = nil, function() return true end
z = Sac.zone({ { id = "a", pos = Vector3.new(-30, 0, 0) } })
assert((z.pos - Vector3.new(-30, 0, 0)).Magnitude >= 31, "a unit that already stands is never in his range")

Sac.spot = nil
-- the user's own layout of 2026-12-26: Megumi 3 studs from the Elfys
local elfys, placed = { Vector3.new(-95, 0, -203), Vector3.new(-96, 0, -203), Vector3.new(-95, 0, -202), Vector3.new(-96, 0, -202) }, { { id = "a", pos = Vector3.new(-99, 0, -202) }, { id = "a", pos = Vector3.new(-97, 0, -198) } }
for _, p in elfys do table.insert(placed, { id = "leafa_evolved", pos = p }) end
z = Sac.zone(placed)
for _, pl in placed do
    local dist = (pl.pos - z.pos).Magnitude
    if pl.id == "a" then assert(dist > 28, "a team unit is in his range") else assert(dist < 28, "an Elfy that stands is out of his range") end
end
Sac.spot = nil

-- One round
assert(slotCap(4, hb[4], Sac.plan(hb), false) == 4, "4 Elfys for the cycle first")
assert(slotCap(3, hb[3], Sac.plan(hb), false) == 1, "one Griffin")
local g = unit("femto_egg", 40, 0, 0, 0, 1000)
local dps = unit("a", 0, 0, 2, 8, 20000)
local farm = unit("bulma", 2, 0, 1, 3, 1000)
for i = 1, 4 do unit("leafa_evolved", 16, i, 0, 6, 1000) end
money = 1e6 sec(5)
assert(money == 1e6, "the team gets the money first")
farm._stats.upgrade.Value = 3 sec(3)
assert(money == 1e6, "the damage units are not worth 100k yet")
dps._stats.total_spent.Value = 120000 sec(1)
assert(Sac.push(units), "now the buffers are pushed")
assert(not Sac.over(units, units[4], 5000) and Sac.over(units, units[4], 97000) and not Sac.over(units, dps, 97000), "Auto Play stops the buffers before 100k, nobody else")
foes = { hp = 40, max_hp = 100 } assert(not Sac.push(units), "not while the base is in danger") foes = nil
local need = slotCap(4, hb[4], Sac.plan(hb), true)
assert(need > 4 and need <= 6, "the extra copies are due: " .. need)
for i = 5, need do unit("leafa_evolved", 16, i, 0, 6, 1000) end
sec(40)
assert(table.find(log, "CAST"), "he sacrifices")
local spent = 1e6 - money + need * 1000
assert(spent >= 100000 and spent < 101000, "on the dot: " .. spent)
assert(slotCap(3, hb[3], Sac.plan(hb), false) == 0 and Sac.plan(hb) == nil, "no second Griffin")
assert(slotCap(4, hb[4], nil, false) == 4 and Sac.zone({}) == nil, "4 Elfys go back to the team")

-- The soldiers a Commander spawns read 1 yen spent: they never hold him (live 2027-01-01, Takedown Farm stood still); Vegito, no spawn, does
for _, spawned in { true, false } do
    sacReset() units, log, Sac.spot = {}, {}, nil
    unit("femto_egg", 40, 0, 0, 0, 1000)
    for i = 1, 6 do unit("leafa_evolved", 30, i, 6, 6, 24500) end
    local soldier = unit("aot_generic", 35, 0, 0, 0, 1)
    soldier._stats.parent_unit = val(spawned and units[2] or nil)
    sec(3)
    assert((table.find(log, "CAST") ~= nil) == spawned, "a buff unit's own spawn does not hold him, another unit does")
end

-- A unit in his range holds him and says who; a refused cast is tried again
sacReset() units, log, Sac.spot = {}, {}, nil
Hub.AutoPlay = nil
g = unit("femto_egg", 40, 0, 0, 0, 1000)
for i = 1, 6 do unit("leafa_evolved", 30, i, 6, 6, 24500) end
local intruder = unit("a", 30, 0, 0, 8, 1500)
unit("mahoraga", 35, 0, 0, 0, 0)
sec(5)
assert(not table.find(log, "CAST") and table.concat(log, "|"):find("A is in his range", 1, true), "held, with the name")
intruder.pos = Vector3.new(0, 0, 0) castResult = false sec(1)
assert(table.find(log, "CAST"), "the Holy Warlord does not hold him")
delayed[#delayed]() assert(not Abilities.sacrificed, "refused: not counted as done")
castResult, log = true, {} sec(4)
assert(table.find(log, "CAST") and Abilities.sacrificed, "tried again")
-- seen live 2026-12-26: the old egg still read as one while his new form was already there, and a second egg went down
delayed[#delayed]() assert(Abilities.sacrificed, "the new form stands: done")
unit("femto_egg", 40, 0, 0, 0, 1000)
for i = 1, 6 do unit("leafa_evolved", 30, i, 6, 6, 24500) end
log = {} sec(5) assert(not table.find(log, "CAST"), "a second egg does not take the team's new Elfys")

-- Without Auto Play, a player who puts down 5: the plan for the ones that stand
sacReset() units, log, money = {}, {}, 1e6
unit("femto_egg", 40, 0, 0, 0, 1000)
for i = 1, 5 do unit("leafa_evolved", 30, i, 0, 6, 1000) end
sec(80)
assert(table.find(log, "CAST"), "5 copies are enough when they are upgraded further")
-- Prices: High Cost, a dungeon's cheaper upgrades, and a price that changes halfway. The real yen always lands just over 100k.
local function round(p, d, change)
    sacReset() units, log, money, price, discount = {}, {}, 1e6, p, d
    unit("femto_egg", 40, 0, 0, 0, 1000)
    local first = 1e6
    for i = 1, 6 do unit("leafa_evolved", 30, i, 0, 6, math.ceil(1000 * p)) end
    for t = 1, 60 do
        if t == 8 and change then price, discount = change[1], change[2] end
        sec(1)
        if table.find(log, "CAST") then return first - money + 6 * math.ceil(1000 * p) end
    end
    error("no cast at price " .. p .. " upgrades " .. d .. ": " .. table.concat(log, " | "))
end
for name, a in { normal = { 1, 1 }, ["High Cost"] = { 1.5, 1 }, ["High Cost III"] = { 3.5, 1 }, dungeon = { 1, 0.75 }, ["cheap match"] = { 0.9, 0.85 },
    ["Idol placed halfway"] = { 1.5, 1, { 1, 0.8 } }, ["price goes up"] = { 1, 0.8, { 1.5, 1 } } } do
    local yen = round(a[1], a[2], a[3])
    assert(yen >= 100000 and yen < 103000, name .. ": " .. yen)
    print(("  %-20s %d yen"):format(name, yen))
end
-- So cheap that six maxed copies stay under 100k: he waits and says so
local ok, why = pcall(round, 0.6, 1)
assert(not ok and tostring(why):find("needs more buff units", 1, true), "too cheap: told to the player")
units, price, discount = {}, 0.6, 1 sacReset()
assert(slotCap(3, hb[3], Sac.plan(hb), false) == 0, "and Auto Play does not place him")
price = 1
assert(slotCap(3, hb[3], Sac.plan(hb), false) == 1, "back to normal prices: placed")
print("griffin_test ok")

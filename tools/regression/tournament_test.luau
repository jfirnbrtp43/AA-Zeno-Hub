local fs, luau = require("@lune/fs"), require("@lune/luau")
local units, owned = {}, {}
local function add(id, damage, kind)
    units[id] = {
        name = id,
        rarity = "Mythic",
        cost = 1000,
        damage = damage,
        range = 18,
        spawn_cap = 1,
        attack_cooldown = 2,
        _base_damage_type = kind or "physical",
        upgrade = { { damage = damage * 2, cost = 1000 } },
    }
    owned[id] = { uuid = id, unit_id = id, traits = {} }
end
for i = 1, 8 do
    add("d" .. i, 100 + i)
end
add("mage", 120, "magic")
add("erwin", 0)
add("bulma", 0)
add("speedwagon", 0)
units.bulma.farm_amount = 250
units.speedwagon.farm_amount = 200
add("rare", 1000)
owned.rare = nil
owned.d1.traits = { { trait = "unique" } }
local h = {
    Core = { config = { joiner = { mansion = {} } } },
    Game = {
        data = function(k)
            if k == "Units" then
                return units
            end
            return {}
        end,
        loader = function()
            return {
                load_client_service = function()
                    return {}
                end,
                load_core_service = function(_, name)
                    if name == "TournamentServiceCore" then
                        return {
                            uses_tiebreak = function()
                                return true
                            end,
                        }
                    end
                    return {
                        calculate_static_stat_multiplier = function(o, _, stat)
                            if stat ~= "damage" then
                                return 1
                            end
                            return (o.traits[1] and 4 or 1) * (o._artifact and 2 or 1)
                        end,
                    }
                end,
            }
        end,
    },
}
local files = {}
local serde = require("@lune/serde")
local http = {
    JSONEncode = function(_, v)
        return serde.encode("json", v)
    end,
    JSONDecode = function(_, s)
        return serde.decode("json", s)
    end,
}
function h.require(name, ctx)
    return luau.load(fs.readFile("src/" .. name .. ".lua"), {
        environment = {
            script = {},
            isfile = function(path)
                return files[path] ~= nil
            end,
            isfolder = function()
                return true
            end,
            readfile = function(path)
                return files[path]
            end,
            writefile = function(path, text)
                files[path] = text
            end,
            getgenv = function()
                return { ZenoHub = h }
            end,
            task = {
                defer = function(f, ...)
                    f(...)
                end,
                spawn = function(f)
                    coroutine.wrap(f)()
                end,
                wait = function()
                    if coroutine.isyieldable() then
                        coroutine.yield()
                    end
                end,
            },
            game = {
                GetService = function(_, name)
                    return name == "HttpService" and http or {}
                end,
            },
        },
    })(ctx or h)
end
h.Gear = h.require("gear")
h.Mansion = h.require("mansion")
local t = h.require("tournament")
local rules = { slots = 6, owned = true, mods = {}, weather = "None", boost = "None", percent = 100, banned = {} }
local function compare()
    local r = t.plan(units, owned, rules)
    assert(#r > 0)
    for _, v in r do
        local seen = {}
        assert(#v.team == rules.slots)
        for _, o in v.team do
            assert(not rules.banned[o.unit_id] and not seen[o.unit_id])
            assert(not rules.owned or owned[o.unit_id])
            seen[o.unit_id] = true
            if rules.noTraits then
                assert(#o.traits == 0)
            end
            assert(h.Gear.curseInfo(o).bestCombo)
        end
        assert(h.Gear.planRelics(v.team, {}).assign)
    end
    return r
end
local a = compare()
assert(#a == 3 and a[1].status == "Trial")
rules.mods = { { id = "block_farms" }, { id = "boss_waves" }, { id = "burst_enemies" } }
rules.noBuffers = true
for _, v in compare() do
    for _, o in v.team do
        assert(not units[o.unit_id].farm_amount and o.unit_id ~= "erwin")
    end
end
rules.slots = 1
assert(compare()[1].team[1].unit_id == "d1")
rules.noTraits = true
assert(compare()[1].team[1].unit_id == "mage")
assert(owned.d1.traits[1].trait == "unique")
rules.weak = { { damage_type = "physical", amplification = 1 } }
assert(compare()[1].team[1].unit_id == "d8")
rules.owned = false
assert(compare()[1].team[1].preview)
rules.banned.rare = true
rules.weather = "mana"
assert(compare()[1].team[1].unit_id == "mage")
local function buffed(matching)
    for i = 1, 8 do
        units["d" .. i]._base_damage_type = matching and "physical" or "true_damage"
    end
    for _, v in t.plan(units, owned, { slots = 6, owned = true, mods = {}, banned = {} }) do
        for _, o in v.team do
            if o.unit_id == "erwin" then
                return true
            end
        end
    end
    return false
end
assert(buffed(true), "a buffer joins a team of its own damage type")
assert(not buffed(false), "no buffer for a team it cannot buff")
buffed(true)
print("Tournament scenarios passed")
h.mode = "lobby"
local service = {
    _TOURNAMENT = {
        tournament_id = "206",
        traitless = false,
        score_type = "kills",
        level_time_limit = 1200,
        levelmodifiers = { { id = "max_enemies", enemy_cap = 15 } },
        weak_against = { { damage_type = "dark_damage", amplification = 2 } },
        strong_against = { { damage_type = "physical", resistance = 100 } },
    },
}
local loader = h.Game.loader
h.Game.loader = function()
    local l = loader()
    l.load_client_service = function()
        return service
    end
    return l
end
local live, summary = t.lobbyRules(true)
assert(live.owned and live.strong[1].resistance == 100 and live.weak[1].amplification == 2)
assert(table.concat(summary, " "):find("max enemies 15"))
service._TOURNAMENT = { tournament_id = "207", traitless = true, levelmodifiers = { { id = "block_farms" } } }
local updated = t.lobbyRules(false)
assert(not updated.owned and updated.noTraits and updated.mods[1].id == "block_farms")
service._TOURNAMENT = nil
assert(t.lobbyRules(true) == nil)
print("Tournament lobby rules passed")

local attacks = {
    small = { aoe = { { aoe_type = { type = "target_aoe_circ", radius = 3 }, hit = { damage = 1 } } } },
    wide = { aoe_dot = { { time = 1.4, interval = 0.35, aoe = { aoe_type = { type = "full_aoe" }, hit = { damage = 0.25 } } } } },
    pin = { hit = { { damage = 1 } } },
}
local oldData = h.Game.data
h.Game.data = function(k)
    if k == "Attacks" then
        return attacks
    end
    if k == "LevelModifiers" then
        return { block_magic = { block_damage_type = "magic" } }
    end
    return oldData(k)
end
local function fighter(name, power, attack, kind)
    return {
        name = name,
        cost = 500,
        damage = power,
        attack_cooldown = 1,
        range = 30,
        spawn_cap = 1,
        rarity = "Secret",
        _base_damage_type = kind,
        primary_attack_no_upgrades = attack,
        upgrade = { { cost = 1000, damage = power } },
    }
end
local pair = { a = fighter("Strong", 200, "pin", "physical"), b = fighter("Wide", 100, "small", "magic") }
local r = { owned = false, slots = 1, boost = "None", mods = {}, banned = {}, targets = 5 }
local function winner()
    return t.plan(pair, {}, r)[1].team[1]
end
assert(winner().unit_id == "a")
pair.b.upgrade[1].primary_attack = "wide"
r.slots = 2
local wide = t.plan(pair, {}, r)[1].team[2]
r.slots = 1
assert(wide.unit_id == "b" and wide.coverage:find("U1 Full") and wide.coverage:find("3 targets"))
assert(pair.b.damage == 100 and pair.b.upgrade[1].damage == 100)
pair.b.upgrade[1].cost = 999999
assert(winner().unit_id == "a")
pair.b.upgrade[1].cost = 1000
r.mods = { { id = "max_enemies", enemy_cap = 1 } }
assert(winner().unit_id == "a")
r.mods = { { id = "block_magic" } }
assert(winner().unit_id == "a")
r.mods = {}
local function fraction(kind, size)
    return t.coverage({ range = 30, hits = { { kind = kind, size = size, weight = 1 } } }, 1)
end
assert(fraction("cone", 90):find("Cone 90") and fraction("target_aoe_circ", 15):find("Circle r15"))
assert(fraction("straight", 6):find("Line 6") and fraction("full_aoe", 15):find("Full 15"))
print("Tournament coverage and breakpoints passed")
h.mode = "match"
h.Core.save_config = function() end
h.Core.log = function(...)
    if tostring((...)):find("ERROR") then
        error(table.concat({ ... }, " "))
    end
end
h.Gear.equippedTeam = function()
    return { { unit_id = "b" } }
end
units.b = pair.b
local complete, lobbyUnits = pair.b, table.clone(units)
lobbyUnits.b = table.clone(complete)
lobbyUnits.b.upgrade = nil
local had, missing = t.Store.baseline(lobbyUnits)
assert(had == 0 and missing == 1, "the lobby has no upgrades of b")
-- b is another player's unit here: nobody of ours owns or equips it
h.Gear.equippedTeam = function()
    return {}
end
h.require("tournament")
assert(files["Zeno Hub/Data/unitdata/b.json"] and not files["Zeno Hub/Data/unitdata/d1.json"], "only what the lobby lacks is saved")
t.Store.cache = {}
assert(t.Store.get("b")[2].hits[1].kind == "full_aoe")
assert(t.Store.baseline(lobbyUnits) == 1)
-- Shared list: a failed send is kept for later, a find goes out once, and junk from the list is never used.
local posts, up = 0, false
local function post()
    posts += 1
    return up
end
local mine = { b = t.Store.get("b") }
assert(t.Store.upload(mine, post) == 0)
up = true
assert(t.Store.upload(mine, post) == 1 and t.Store.upload(mine, post) == 0 and posts == 2)
t.Store.download(function()
    return serde.encode("json", { far = mine.b, junk = { { damage = "9", hits = {} } }, junk2 = 5 })
end)
assert(t.Store.get("far") and not t.Store.get("junk") and not t.Store.get("junk2"))
pair.b.upgrade = nil
pair.b.primary_attack_no_upgrades = nil
r.slots = 2
assert(t.plan(pair, {}, r)[1].team[2].coverage:find("U1 Full"))
print("Tournament match-to-lobby coverage passed")

local week = { tournament_id = "206", score_type = "kills" }
local function record(id, kills, dmg, tie)
    t.record(week, { owned[id] }, { kills = kills, damage_dealt = dmg }, tie)
end
record("d2", 15, 100000, true)
record("d3", 16, 100, true)
record("d4", 16, 150, true)
record("d4", 15, 999999, true)
local function bestRun()
    local results = t.plan(units, owned, live)
    return results[1].team[1].unit_id, results[1].status
end
local id, status = bestRun()
assert(id == "d4" and status == "16 kills")
owned.d4._artifact = { i = "test", r = { damage = 1 } }
assert(bestRun() == "d3", "never attribute a score to a changed build")
owned.d4._artifact = nil
week.tournament_id = "207"
week.score_type = "damage"
record("d2", 1, 900, false)
record("d3", 100, 800, false)
assert(h.Core.config.tournamentResults.teams[1].ids[1] == "d2")
local _, old = bestRun()
assert(old == "Trial")
assert(
    t.plan(units, owned, { owned = true, slots = 1, mods = {}, banned = {}, objective = "damage", week = "207" })[1].status == "900 damage"
)
print("Tournament objective, ties and build identity passed")

-- Placement: the saved score replaces an old board row, ties go above, and the list around the player has his neighbours.
local rows = { { key = "1", value = 900 }, { key = "2", value = 786 }, { key = "9", value = 100 }, { key = "3", value = 777 }, { key = "4", value = 700 } }
local list, rank = t.place(rows, 9, 777)
assert(rank == 3 and #list == 5 and list[2].value == 786 and list[4].value == 777)
local none, noRank = t.place(rows, 8, nil)
assert(noRank == nil and #none == 5)
local near = t.around(list, 3, 1, 1)
assert(#near == 4 and near[1].rank == 1 and near[4].rank == 4)
print("Tournament placement passed")

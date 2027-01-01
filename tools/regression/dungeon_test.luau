-- Dungeon Run after the rework: lune run tools/regression/dungeon_test
-- The whole src/dungeon.lua in a fake lobby or match with a small fake dungeon server.
local fs, luau, serde, process = require("@lune/fs"), require("@lune/luau"), require("@lune/serde"), require("@lune/process")
local src = fs.readFile("src/dungeon.lua"):gsub("\r\n", "\n")
local function noop() end
local Data = {
    DungeonRunItems = {
        sword1 = { name = "Kunai", rarity = "Rare" }, boots = { name = "Boots", rarity = "Legendary" }, sword3 = { name = "Mist", rarity = "Legendary" },
        hook = { name = "Omamori", rarity = "Epic" }, genie_lamp = { name = "Jackpot", rarity = "Mythic" }, deathcap = { name = "Hat", rarity = "Mythic" },
        golden_key = { name = "Key of Babylon", rarity = "Secret" }, philospher_stone = { name = "Stone", rarity = "Mythic", no_copies = true },
        misty_haze = { name = "Three-Sword Set", rarity = "Mythic" },
    },
    Units = {
        bulma = {}, speedwagon = {}, erwin = {}, idol = {},
        elfy = { _base_damage_type = "magic", _secondary_damage_types = { air_damage = true } },
        wmag = { _base_damage_type = "magic", _secondary_damage_types = { water_damage = true } },
        wmag2 = { _base_damage_type = "magic", _secondary_damage_types = { water_damage = true } },
        lphy = { _secondary_damage_types = { light_damage = true } }, lmag = { _base_damage_type = "magic", _secondary_damage_types = { light_damage = true } },
        fphy = { _secondary_damage_types = { fire_damage = true } }, fphy_evolved = { _secondary_damage_types = { fire_damage = true } },
        dtrue = { _base_damage_type = "true_damage", _secondary_damage_types = { dark_damage = true } },
    },
    DungeonRunCurses = { _curse_speed = { name = "Curse of Wind" }, _curse_super_banishment = { name = "Curse of Banishment" } },
}
-- o: view, config, keys, server (remote -> fn(view, ...) that changes the view), room (match)
local function world(o)
    local x = { calls = {}, logs = {}, records = {}, view = o.view, depths = o.depths }
    local env, handlers, clock = {}, {}, 1000
    local s2c = { WaitForChild = function(_, n) return { OnClientEvent = { Connect = function(_, fn)
        handlers[n] = handlers[n] or {}
        table.insert(handlers[n], fn)
        return { Disconnect = noop }
    end } } end }
    function x.fire(n, ...) for _, fn in handlers[n] or {} do fn(...) end end
    local endpoints = { WaitForChild = function() return s2c end }
    local config = serde.decode("json", serde.encode("json", { joiner = { dungeon = o.config or {} } }))
    local Hub = {
        mode = o.room and "match" or "lobby", connections = {},
        Core = {
            config = config, save_config = noop, paths = { data = "Data" }, emit = function(_, rec) table.insert(x.records, rec) end,
            log = function(...) local t = table.pack(...) for i = 1, t.n do t[i] = tostring(t[i]) end table.insert(x.logs, table.concat(t, " ")) end,
        },
        Game = {
            data = function(n) return Data[n] end, profile = function()
                return { inventory = { normal_items = { dungeon_key = o.keys or 1 } }, collection = { owned_units = o.owned or {}, equipped_units = o.equipped or {} } }
            end,
            loader = function() return { LevelData = { _dungeon_run = o.room }, load_core_service = function() return { run_item = function(id) return Data.DungeonRunItems[id] end } end } end,
            invoke = function(n, ...)
                if n == "dungeon_run_get" then return x.view and table.clone(x.view) or nil, nil, nil, nil, x.depths end
                local t = { n, ... }
                for i, v in t do t[i] = tostring(v) end
                table.insert(x.calls, table.concat(t, " "))
                if n == "dungeon_run_enter" and o.refuse and o.refuse() then return nil end
                if n == "dungeon_run_enter" and o.restart then
                    x.finished.Value, o.room.room = false, (...)
                end
                local fn = (o.server or {})[n]
                if fn then
                    x.view = fn(x.view and table.clone(x.view), ...)
                    x.fire("dungeon_run_changed", x.view, nil, nil, nil, x.depths)
                end
                return true
            end,
        },
    }
    Hub.Skins = { score = function(u) return u.xp or 0 end, fits = function(sk, id) return sk.for_unit .. "_evolved" == id end }
    Hub.Summer = { apply = function(t, _, owner) x.applied = { t = t, owner = owner } return not o.noEquip end }
    Hub.Game.collection = function() return Hub.Game.profile().collection end
    local finished = { Value = true }
    Hub.reload = function() x.reloads = (x.reloads or 0) + 1 end
    env.ZenoHub, x.Hub = Hub, Hub
    x.M = luau.load(src, { environment = {
        workspace = { FindFirstChild = function() return { FindFirstChild = function() return finished end } end },
        getgenv = function() return env end, script = {}, isfile = function() return false end, writefile = noop, appendfile = noop,
        task = { wait = function(n) clock += n or 0.03 end, spawn = function(f, ...) f(...) end }, os = { clock = function() return clock end, date = os.date, time = os.time },
        game = { GetService = function(_, n)
            return n == "ReplicatedStorage" and { WaitForChild = function() return endpoints end } or n == "Players" and { LocalPlayer = { Name = "me" } }
                or { JSONEncode = function(_, v) return serde.encode("json", v) end }
        end },
    } })(Hub)
    x.cfg, x.finished = config.joiner.dungeon, finished
    function x.did() return table.concat(x.calls, " > ") end
    function x.next() local s = x.M.decide(x.view) return s.stop and "stop: " .. s.stop or s.enter and "enter " .. s.enter.id or (function() local t = {} for i, v in s.call do t[i] = tostring(v) end return table.concat(t, " ") end)() end
    return x
end
local function view(rooms, more)
    local v = { floor = 1, floors = 3, boss_cleared = false, coins = 0, keys = 0, items = {}, curses = {}, chests = { treasure = 0, rare = 0 }, luck = 1, depths = false, rooms = rooms }
    for k, x in more or {} do v[k] = x end
    return v
end
local function room(id, type, more)
    local r = { id = id, type = type, cleared = false, loot = {}, doors = {} }
    for k, x in more or {} do r[k] = x end
    return r
end
local function fight(id, type, more)
    local r = room(id, type, more)
    r.difficulty = r.difficulty or 1
    return r
end
local START = room(1, "start", { cleared = true })
-- the first floor of the live run on 2026-12-31, after the Crossroads and the Shrine were opened
local function live()
    return {
        START, room(2, "shrine", { pick = { "misty_haze" }, curses = { "_curse_super_banishment" }, loot = { items = 1, treasure = 1 } }),
        room(18, "empty", { cleared = true }), room(20, "crossroads", { cleared = true }),
        fight(21, "chest_room", { crossroads = 20, side = 21, path = "open", keys = 1, loot = { treasure = 1 }, difficulty = 0.99 }),
        fight(22, "coin_room", { crossroads = 20, side = 22, path = "open", keys = 1, loot = { coins = 300 }, difficulty = 0.66 }),
        room(23, "shop", { loot = { items = 3 } }), room("unknown_-1_-1", "unknown", { main_path = true }),
    }
end

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end
local function eq(a, b) if a ~= b then error(tostring(a) .. " instead of " .. tostring(b), 2) end end

case("live floor: the chest path, then the bad shrine deal is turned down, the shop waits for the rooms behind it", function()
    local x = world({ view = view(live()) })
    eq(x.next(), "enter 21")
    x.view.rooms[5].cleared, x.view.rooms[6].path, x.view.rooms[6].locked = true, "locked", true
    eq(x.next(), "dungeon_run_skip 2")
    x.cfg.avoid = {}
    eq(x.next(), "dungeon_run_pick 2 1")
    x.cfg.skip.shrine = true
    eq(x.next(), "dungeon_run_skip 2")
    x.view.rooms[2].cleared = true
    table.insert(x.view.rooms, fight(3, "fight"))
    eq(x.next(), "enter 3")
    x.view.rooms[9] = fight(3, "boss")
    eq(x.next(), "dungeon_run_enter 23")
end)
case("a Room Key opens the other path", function()
    local r = live()
    r[2].cleared, r[5].cleared, r[6].path, r[6].locked, r[7].cleared = true, true, "locked", true, true
    eq(world({ view = view(r, { keys = 1 }) }).next(), "dungeon_run_unlock 22")
end)
case("the boss is last, a cursed room just before it, an avoided curse never", function()
    local r = { START, fight(2, "boss"), fight(3, "cursed", { curses = { "_curse_speed" } }), fight(4, "treasure", { loot = { item = "boots" } }), fight(5, "fight") }
    local x = world({ view = view(r) })
    eq(x.next(), "enter 4") r[4].cleared = true
    eq(x.next(), "enter 5") r[5].cleared = true
    eq(x.next(), "enter 3")
    x.cfg.avoid._curse_speed = true
    eq(x.next(), "enter 2")
end)
case("skipped and locked rooms without keys are left out, a maxed Forge too", function()
    local r = { START, fight(2, "vault", { locked = true, keys = 2 }), fight(3, "forge", { loot = { upgrades = 0 } }), fight(4, "lotus"), fight(5, "boss") }
    local x = world({ view = view(r, { keys = 1 }), config = { skip = { lotus = true } } })
    eq(x.next(), "enter 5")
    x.view.keys = 2
    eq(x.next(), "dungeon_run_unlock 2")
    x.view.keys, r[2].free = 0, true
    eq(x.next(), "dungeon_run_unlock 2")
end)
case("losses: an optional room is dropped, the way on is retried, then the run waits", function()
    local r = { START, fight(2, "treasure"), fight(3, "fight") }
    local x = world({ view = view(r) })
    x.cfg.losses["1:2"] = 3
    eq(x.next(), "enter 3")
    x.cfg.losses["1:3"] = 3
    eq(x.next(), "enter 2")
    x.cfg.losses["1:2"], x.cfg.losses["1:3"] = 10, 10
    eq(x.next(), "stop: lost too often")
end)
case("shop: luck first, a key only while a locked room needs one, then it is left", function()
    local s = room(9, "shop", { shop = { items = { { id = "sword3", price = 200 }, { id = "hook", price = 150 }, { id = "genie_lamp", price = 900 } }, keys = { { price = 100 } } } })
    local x = world({ view = view({ START, s }, { coins = 400 }) })
    eq(x.next(), "dungeon_run_buy 9 2")
    s.shop.items[2].bought, x.view.coins = true, 250
    eq(x.next(), "dungeon_run_buy 9 1")
    table.insert(x.view.rooms, fight(4, "vault", { locked = true, keys = 1 }))
    eq(x.next(), "dungeon_run_buy 9 4")
    x.view.coins = 50
    eq(x.next(), "dungeon_run_leave_shop")
end)
case("shop: two good treasures beat one dear one; the last floor's shop also sells what is hardly useful", function()
    local function shop(items, floor, coins)
        local s = room(9, "shop", { shop = { items = items, keys = {} } })
        return world({ view = view({ START, s }, { coins = coins, floor = floor }) }).next()
    end
    Data.DungeonRunItems.big = { id = "big", rarity = "Mythic" }
    Data.DungeonRunItems.leg = { id = "leg", rarity = "Legendary" }
    Data.DungeonRunItems.axe = Data.DungeonRunItems.axe or { id = "axe", rarity = "Epic" }
    local two = { { id = "big", price = 1000 }, { id = "leg", price = 500 }, { id = "leg", price = 500 } }
    eq(shop(two, 1, 1000), "dungeon_run_buy 9 2")
    eq(shop(two, 1, 1500), "dungeon_run_buy 9 1")
    eq(shop({ { id = "axe", price = 300 } }, 1, 1400), "dungeon_run_leave_shop")
    eq(shop({ { id = "axe", price = 300 } }, 3, 1400), "dungeon_run_buy 9 1")
end)
case("treasure picks follow the style; an owned single copy treasure is worth nothing", function()
    local r = { START, room(4, "vault", { cleared = true, pick = { "deathcap", "philospher_stone" } }) }
    local x = world({ view = view(r) })
    eq(x.next(), "dungeon_run_pick 4 2")
    x.cfg.style = "Power First"
    eq(x.next(), "dungeon_run_pick 4 1")
    x.cfg.style, x.view.items = "Luck First", { "philospher_stone" }
    eq(x.next(), "dungeon_run_pick 4 1")
end)
case("Key of Babylon: used, then the best Mythic is taken", function()
    local x = world({ view = view({ START, fight(2, "boss") }, { items = { "golden_key" } }) })
    eq(x.next(), "dungeon_run_use golden_key")
    x.view = view({ room(1, "treasury", { loot = { item = "deathcap" } }), room(2, "treasury", { loot = { item = "genie_lamp" } }) }, { treasury = true })
    eq(x.next(), "dungeon_run_choose genie_lamp")
end)
case("chests stay closed until floor 3 is won; then all are opened, the run ends and is reported", function()
    local x = world({ view = view({ START }, { boss_cleared = true, chests = { treasure = 1, rare = 2 } }) })
    eq(x.next(), "dungeon_run_next_floor")
    x = world({
        view = view({ START }, { floor = 3, boss_cleared = true, luck = 1.6, chests = { treasure = 1, rare = 2 } }),
        server = {
            dungeon_run_open_chest = function(v, rare)
                v.chests = table.clone(v.chests)
                local k = rare and "rare" or "treasure"
                v.chests[k] -= 1
                x.fire("show_unit_and_item_rewards", { { item_id = "star_remnant_limited", amount = 5 } }, {}, nil, nil, nil, { new_resources = { { resource = "gems", amount = 100 } } })
                return v
            end,
            dungeon_run_leave = function() return nil end,
        },
    })
    local id, why = x.M.next_room(true)
    eq(id, nil) eq(why, "run finished")
    eq(x.did(), "dungeon_run_open_chest true > dungeon_run_open_chest true > dungeon_run_open_chest > dungeon_run_leave")
    local rec = x.records[1]
    assert(#x.records == 1 and rec.kind == "opened" and rec.rare == 2 and rec.luck == 1.6)
    eq(table.concat(rec.rewards, ","), "gems x300,star_remnant_limited x15")
end)
case("a new run: only with Auto Start and a key; nothing in the Depths", function()
    local server = { dungeon_run_start = function() return view({ START, fight(2, "fight") }) end }
    local _, why = world({}).M.next_room()
    eq(why, "not started")
    _, why = world({ config = { start = true }, keys = 0 }).M.next_room()
    eq(why, "no key")
    local x = world({ config = { start = true }, server = server })
    eq(x.M.next_room(), 2) eq(x.did(), "dungeon_run_start")
    _, why = world({ view = view({ START }, { depths = true }) }).M.next_room()
    eq(why, "in the depths")
end)
local function deep(more)
    local function boss(id, element) return fight(id, "boss", { weak_against = { { damage_type = element .. "_damage", amplification = 2 } } }) end
    local v = view({ START, boss(2, "dark"), boss(3, "water"), boss(4, "air") }, { depths = true, floor = 4, lives = 3 })
    for k, x in more or {} do v[k] = x end
    return v
end
case("Depths: opened before the normal run, the next floor after a boss, closed again when switched off", function()
    local normal = view({ START, fight(9, "fight") })
    local server = {
        dungeon_run_depths = function(_, what) return what == "enter" and deep() or normal end,
        dungeon_run_next_floor = function() return deep({ floor = 5 }) end,
    }
    local x = world({ view = normal, depths = { step = 1, lives = 3 }, server = server })
    eq(x.M.next_room(), 9) eq(x.did(), "") -- switched off: the saved run is left alone
    x.cfg.depths = true
    assert(x.M.next_room() ~= 9) eq(x.did(), "dungeon_run_depths enter")
    x.view.boss_cleared = true
    eq(x.next(), "dungeon_run_next_floor")
    x.cfg.depths = false
    eq(x.M.next_room(), 9)
    -- no lives or no saved run: the normal run
    for _, d in { { step = 1, lives = 0 }, { best = 0 } } do
        x = world({ view = normal, depths = d, server = server, config = { depths = true } })
        eq(x.M.next_room(), 9) eq(x.did(), "")
    end
    -- refused: the normal run goes on
    x = world({ view = normal, depths = { step = 1, lives = 3 }, server = { dungeon_run_depths = function(v) return v end }, config = { depths = true } })
    eq(x.M.next_room(), 9)
end)
case("Depths off: the choice between two saved runs is answered, it blocks a new run; the Depths stay closed", function()
    local run = { items = {}, curses = {}, lives = 3, depth = 1 }
    local x
    x = world({
        depths = { step = 2, lives = 3, old_run = run, new_run = run },
        config = { depths = false, start = true, need_key = false },
        server = {
            dungeon_run_depths = function() x.depths = { step = 2, lives = 3 } end,
            dungeon_run_start = function() return not x.depths.new_run and view({ START, { id = 2, type = "fight", difficulty = 1, x = 1, y = 0 } }) or nil end,
        },
    })
    x.M.next_room()
    assert(x.did():find("dungeon_run_depths keep", 1, true) and x.did():find("dungeon_run_start", 1, true), x.did())
    assert(not x.did():find("enter", 1, true), x.did())
end)
case("Depths Run treasures: damage before luck, only curses that are not felt in a fight", function()
    local I, C = Data.DungeonRunItems, Data.DungeonRunCurses
    C._curse_shop = { name = "Curse of Shopping", kind = "meta" }
    local s = room(2, "shrine", { pick = { "genie_lamp", "sword1", "deathcap" }, curses = { "_curse_shop", "_curse_shop", "_curse_speed" } })
    local x = world({ view = view({ START, s }), config = { style = "Depths Run", avoid = {} } })
    eq(x.next(), "dungeon_run_pick 2 2")
    x.cfg.style = "Luck First"
    eq(x.next(), "dungeon_run_pick 2 1")
    C._curse_shop = nil
    assert(I.deathcap)
end)
case("a refused step is not repeated for ever", function()
    local x = world({ view = view({ START, room(2, "star"), fight(3, "fight") }) })
    eq(x.M.next_room(), 3) eq(x.did(), "dungeon_run_enter 2")
end)
case("match: a loss is counted and the room retried, a win goes on; switched off it stays out of it", function()
    local x = world({ view = view({ START, fight(2, "fight"), fight(3, "boss") }), room = { floor = 1, room = 2 }, config = { enable = true } })
    assert(x.M.owns_finish())
    x.fire("game_finished", { victory = false })
    eq(x.cfg.losses["1:2"], 1)
    assert(x.did():find("^dungeon_run_enter 2 true"), x.did())
    x.calls, x.view.rooms[2].cleared = {}, true
    x.fire("game_finished", { victory = true })
    eq(x.cfg.losses["1:2"], nil)
    assert(x.did():find("^dungeon_run_enter 3"), x.did())
    eq(x.M.info().room, "Battle Room")
    x = world({ view = view({ START }), room = { floor = 1, room = 2 } })
    x.fire("game_finished", { victory = true })
    eq(x.did(), "")
end)

-- Room Teams: uuid = unit id here
local OWNED = {}
for id in Data.Units do OWNED[id] = { unit_id = id, xp = 1 } end
local PICKS = {
    water = { "wmag", "wmag2", "" }, light = { "lphy", "lmag", "" }, fire = { "fphy", "", "" }, dark = { "dtrue", "", "" }, any = { "fphy", "", "" },
    support = { "idol", "", "" }, physical = { "erwin", "", "" }, magic = { "elfy", "", "" },
}
local function boost(list, banned, amps)
    local w = {}
    for i, e in list do w[i] = { damage_type = e .. "_damage", amplification = amps and amps[i] or 1.5 } end
    return { weak_against = w, banned = banned }
end
local function team(r, picks, owned)
    local x = world({ config = { picks = picks or PICKS } })
    local t, kind = x.M.team(r, owned or OWNED)
    if not t then return "none" end
    local out = {}
    for i = 1, 6 do out[i] = t[i] or "-" end
    return table.concat(out, " ") .. " " .. tostring(kind)
end
case("team: one unit per boosted element, the buffer follows their attack type", function()
    eq(team(boost({ "water", "light" })), "bulma speedwagon wmag lphy idol elfy magic")
    eq(team(boost({ "light", "fire" })), "bulma speedwagon lphy fphy idol erwin physical")
    eq(team(boost({ "dark", "light" })), "bulma speedwagon dtrue lphy idol erwin physical")
    eq(team(boost({ "water", "light", "fire" }, nil, { 1.5, 1.5, 1.7 })), "bulma speedwagon fphy wmag idol erwin physical")
end)
case("team: mixed attack types, the stronger unit gets its buffer", function()
    local owned = table.clone(OWNED)
    owned.lphy = { unit_id = "lphy", xp = 9 }
    eq(team(boost({ "water", "light" }), nil, owned), "bulma speedwagon wmag lphy idol erwin physical")
end)
case("team: a banned unit is always replaced by the next choice, the farms stay", function()
    -- light banned: the second water choice before an unboosted unit
    eq(team(boost({ "water", "light" }, { "light" })), "bulma speedwagon wmag wmag2 idol elfy magic")
    -- water and light banned: Any Element, then what is left
    eq(team(boost({ "water", "light" }, { "water_damage", "light_damage" })), "bulma speedwagon fphy dtrue idol erwin physical")
    -- the magic buffer is air: a mixed pair falls back to the other buffer, a magic pair to another damage unit
    eq(team(boost({ "water", "light" }, { "air" })), "bulma speedwagon wmag lphy idol erwin magic")
    eq(team(boost({ "water" }, { "air" })), "bulma speedwagon wmag wmag2 idol fphy magic")
    eq(team(boost({ "fire" }, { "physical" })), "bulma speedwagon wmag wmag2 lmag elfy magic")
    eq(team(boost({ "water" }, { "fire", "water", "light", "dark" })), "none")
end)
case("team: sold units are skipped, evolved ones still count, nothing chosen changes nothing", function()
    local owned = table.clone(OWNED)
    owned.wmag, owned.fphy = nil, nil
    eq(team(boost({ "water", "fire" }), nil, owned), "bulma speedwagon wmag2 fphy_evolved idol elfy magic")
    eq(team(boost({ "water" }), {}), "none")
end)
-- Auto Team: the real src/roompower.lua over a fake stat formula (multiplier = o.mult)
local function autoTeam(o)
    local x = world({ view = o.view or view({ START }), owned = o.owned, room = o.live, config = { enable = o.live ~= nil, picks = PICKS, losses = o.losses, avoid = {} } })
    local loader = x.Hub.Game.loader
    x.Hub.Game.loader = function()
        local l = loader()
        l.load_core_service = function() return { run_item = function(id) return Data.DungeonRunItems[id] end, calculate_static_stat_multiplier = function(u, _, stat) return stat == "damage" and (#(u.traits or {}) > 0 and 5 or 1) * (u.mult or 1) or 1 end } end
        return l
    end
    x.Hub.Dungeon = x.M
    x.Hub.RoomPower = luau.load(fs.readFile("src/roompower.lua"), { environment = { script = {}, game = {} } })(x.Hub)
    if o.view then x.M.refresh() end
    return x
end
local STRONG = { bulma = { unit_id = "bulma" }, speedwagon = { unit_id = "speedwagon" }, erwin = { unit_id = "erwin" }, elfy = { unit_id = "elfy" }, idol = { unit_id = "idol" } }
for id, d in { wmag = 10, wmag2 = 9, lphy = 10, lmag = 8, fphy = 7, dtrue = 6 } do
    Data.Units[id].damage, Data.Units[id].attack_cooldown = d, 1
    STRONG[id] = { unit_id = id }
end
Data.Units.elfy.damage = 1000 -- a buffer never counts as a damage unit
local function auto(r, o)
    o = o or {}
    o.owned = o.owned or STRONG
    local x = autoTeam(o)
    local t, kind = x.M.team(r, o.owned)
    local out = {}
    for i = 1, 6 do out[i] = t and t[i] or "-" end
    return table.concat(out, " ") .. " " .. tostring(kind)
end
local function with(more) local t = table.clone(STRONG) for k, u in more do t[k] = u end return t end
for id in Data.Units do -- one upgrade each: every fake unit costs the same
    if STRONG[id] and Data.Units[id].damage then Data.Units[id].cost, Data.Units[id].upgrade = 1000, { { cost = 10000, damage = Data.Units[id].damage * 10 } } end
end
case("auto team: the boost decides between equal units, a much stronger unit wins without it", function()
    eq(auto(boost({ "water" })), "bulma speedwagon wmag wmag2 idol elfy magic")
    eq(auto(boost({ "water" }), { owned = with({ lphy = { unit_id = "lphy", mult = 9 } }) }):match("speedwagon (%S+)"), "lphy")
end)
case("auto team: the money of a room, one Unique copy against three dear ones", function()
    local mult = { calculate_static_stat_multiplier = function(o, _, stat) return stat == "damage" and o.mult or 1 end }
    local Units = {
        uni = { damage = 100, attack_cooldown = 1, cost = 1000, upgrade = { { cost = 70000, damage = 1000 } } },
        dear = { damage = 100, attack_cooldown = 1, cost = 1000, upgrade = { { cost = 70000, damage = 1000 } } },
    }
    local Hub = { Core = { config = { autoplay = { unit = { capped = { ulimit = 1 } } } }, log = noop }, Dungeon = { cfg = {} },
        Game = { data = function() return Units end, loader = function() return { load_core_service = function() return mult end } end } }
    local P = luau.load(fs.readFile("src/roompower.lua"), { environment = { script = {} } })(Hub)
    local function alone(id, m, unique)
        local c = P.unit(id, { unit_id = id, mult = m, traits = unique and { { trait = "unique" } } or {} }, {}, {})
        P.teams({ c }, 1, {}, {}, {}, {})
        return c.alone
    end
    -- three copies would do 3 x 1 at full upgrade, but the money is gone after two
    assert(alone("uni", 2.5, true) > alone("dear", 1))
    -- the user's Upgrade Cap counts
    Units.capped = { damage = 100, attack_cooldown = 1, cost = 1000, upgrade = { { cost = 1000, damage = 200 }, { cost = 1000, damage = 5000 } } }
    local capped = alone("capped", 1)
    Hub.Core.config.autoplay.unit.capped.ulimit = nil
    assert(alone("capped", 1) > capped * 10)
    -- Vegito: the pair is worth more than its two halves once it can fuse
    Units.goku_ssj3_evolved = { damage = 945, attack_cooldown = 7, cost = 1300, _secondary_damage_types = { lightning_damage = true } }
    Units.vegeta_majin_evolved = { damage = 1330, attack_cooldown = 7, cost = 1350, _secondary_damage_types = { light_damage = true } }
    Units.vegito = { damage = 30000, attack_cooldown = 5.5, _secondary_damage_types = { light_damage = true, lightning_damage = true } }
    local function pair(room)
        local list = {}
        for _, id in { "goku_ssj3_evolved", "vegeta_majin_evolved" } do
            table.insert(list, P.unit(id, { unit_id = id, mult = 60, traits = { { trait = "unique" } } }, room, {}))
        end
        return P.teams(list, 2, {}, {}, room, {})[1].score
    end
    local light = { weak_against = { { damage_type = "light_damage", amplification = 2 } } }
    local on = pair(light)
    Hub.Core.config.autoplay.fuse = false
    assert(on > pair(light))
end)
case("auto team: a true damage unit wins a near tie, not a clear gap", function()
    local x = autoTeam({ owned = STRONG })
    local function best(list) return x.Hub.RoomPower.teams(list, 1, {}, {}, {}, {})[1].units[1] end
    local function unit(uuid, kind, gain) return { uuid = uuid, id = uuid, kind = kind, elements = {}, buys = { { cost = 1000, gain = gain, rate = gain / 1000 } } } end
    eq(best({ unit("a", "physical", 100), unit("b", "true", 97) }), "b")
    eq(best({ unit("a", "physical", 100), unit("b", "true", 90) }), "a")
end)
case("auto team: Zombie supports a team of summoners, the user's support the others", function()
    local zombie = { unit_id = "giselle_evolved" }
    Data.Units.giselle_evolved = { damage = 0 }
    local owned = with({ giselle_evolved = zombie })
    eq(auto(boost({ "water" }), { owned = owned }), "bulma speedwagon wmag wmag2 idol elfy magic")
    Data.Units.wmag.attributes, Data.Units.wmag2.attributes = { Summon = true }, { Summon = true }
    eq(auto(boost({ "water" }), { owned = owned }), "bulma speedwagon wmag wmag2 giselle_evolved elfy magic")
    assert(not auto(boost({ "water" }), { owned = owned, view = view({ START }, { curses = { "_curse_summoner" } }) }):find("giselle"))
    assert(not auto(boost({ "water" }), { owned = owned, view = view({ START }, { curses = { "_curse_isolation" } }) }):find("giselle"))
    Data.Units.wmag.attributes, Data.Units.wmag2.attributes, Data.Units.giselle_evolved = nil, nil, nil
end)
case("auto team: curses and bans", function()
    local function cursed(...) return { view = view({ START }, { curses = { ... } }) } end
    eq(auto(boost({}), cursed("_curse_mage")), "bulma speedwagon lphy fphy idol erwin physical")
    eq(auto(boost({ "water" }), cursed("_curse_super_banishment")), "bulma wmag wmag2 - - - nil")
    assert(not auto(boost({ "water" }), cursed("_curse_isolation")):find("elfy"))
    assert(not auto(boost({ "water" }), cursed("_curse_resolve")):find("idol"))
    eq(auto(boost({ "water" }, { "magic" })), "bulma speedwagon lphy fphy idol erwin physical")
    assert(not auto(boost({ "water" }), { view = view({ START }, { resting = { "wmag" } }) }):find("wmag "))
    local r = boost({ "water" }) r.immune = "magic"
    eq(auto(r), "bulma speedwagon lphy fphy idol erwin physical")
    -- a Cursed Room brings its own curse
    r = boost({}) r.type, r.curses = "cursed", { "_curse_mage" }
    eq(auto(r), "bulma speedwagon lphy fphy idol erwin physical")
end)
case("Curse of Exhaustion: resting farms are replaced by another farm, else by damage units", function()
    local tired = { view = view({ START }, { resting = { "bulma", "speedwagon", "wmag" } }) }
    local got = auto(boost({ "water" }), tired)
    assert(not got:find("bulma") and not got:find("speedwagon") and not got:find("wmag ") and not got:find("%-"), got)
    Data.Units.nami = { farm_amount = 100 }
    tired.owned = with({ nami = { unit_id = "nami" } })
    eq(auto(boost({ "water" }), tired):match("^%S+"), "nami")
    Data.Units.nami = nil
end)
case("auto team: other damage units after every 2 losses in the room", function()
    local r = boost({ "water" }) r.id = 2
    local function lost(n) return auto(r, { view = view({ START }), losses = { ["1:2"] = n } }) end
    eq(lost(1), lost(0))
    assert(lost(2) ~= lost(0) and lost(4) ~= lost(2) and lost(4) ~= lost(0))
end)
case("auto team: measured damage moves a unit's strength a little; rooms with spawns are only logged", function()
    local x = autoTeam({ owned = STRONG })
    local learn, fix = x.Hub.RoomPower.learn, nil
    learn({ { id = "wmag", o = STRONG.wmag, damage = 100 }, { id = "lphy", o = STRONG.lphy, damage = 900 } }, boost({}), {})
    fix = x.cfg.learn.fix
    assert(fix.wmag < 1 and fix.wmag > 0.5 and fix.lphy > 1)
    local before = fix.wmag
    learn({ { id = "wmag", o = STRONG.wmag, damage = 100 }, { id = "eel", damage = 900 } }, boost({}), {})
    eq(fix.wmag, before) eq(x.cfg.learn.curve.wmag[1], 10000)
end)
-- Treasures and buying order: src/roompower.lua over its own fake game
local function power(items)
    local mult = { calculate_static_stat_multiplier = function(o, _, stat) return stat == "damage" and o.mult or 1 end }
    local Units = {
        phy = { damage = 100, attack_cooldown = 1, cost = 1000, _base_damage_type = "physical", _secondary_damage_types = { fire_damage = true }, upgrade = { { cost = 1000, damage = 200 } } },
        mag = { damage = 100, attack_cooldown = 1, cost = 1000, _base_damage_type = "magic", _secondary_damage_types = { water_damage = true }, upgrade = { { cost = 1000, damage = 200 } } },
        dear = { damage = 100, attack_cooldown = 1, cost = 1000, upgrade = { { cost = 5000, damage = 1000 }, { cost = 35000, damage = 1100 }, { cost = 70000, damage = 9000 } } },
    }
    local dungeon = { run_item = function(id) return items[id] end }
    local Hub = { Core = { config = { autoplay = {} }, log = noop }, Dungeon = { cfg = {} },
        Game = { data = function() return Units end, loader = function() return { load_core_service = function(_, name) return name == "DungeonServiceCore" and dungeon or mult end } end } }
    return luau.load(fs.readFile("src/roompower.lua"), { environment = { script = {} } })(Hub), Units
end
case("auto team: treasures count for the units they help", function()
    local P = power({
        axe = { effects = { { type = "stat_attr_add", stat = "_dmg_core_mul_physical", amount = 0.75 } } },
        claws = { effects = { { type = "stat_add", stat = "magic_crit_chance", amount = 2 }, { type = "stat_add", stat = "magic_crit_damage", amount = 0.5 } } },
        cheap = { effects = { { type = "unit_cost", amount = -0.2 } } },
        boots = { effects = { { type = "stat_mul", stat = "attack_cooldown", amount = -0.2 } } },
        warlord_wheel = { amount = 1.2 },
    })
    local function alone(id, items, curses)
        P.carry(items, curses or {})
        local c = P.unit(id, { unit_id = id, mult = 1 }, {}, {})
        P.teams({ c }, 1, {}, {}, {}, {})
        return math.round(c.alone * 100) / 100
    end
    local base = alone("phy", {})
    eq(alone("phy", { "axe" }), base * 1.75)
    eq(alone("phy", { "axe", "axe" }), base * 2.5)
    eq(alone("mag", { "axe", "boots" }), base)
    eq(alone("mag", { "claws" }), base * 2)
    eq(alone("mag", { "claws" }, { _curse_misfortune = true }), base)
    eq(alone("phy", { "warlord_wheel" }), base * 2.2)
    P.carry({ "cheap" }, {})
    local a = P.unit("dear", { unit_id = "dear", mult = 1 }, {}, {})
    P.teams({ a }, 1, {}, {}, {}, {})
    assert(a.alone > alone("dear", {}))
end)
case("treasure value: what it does for the user's own units, nothing past the game's limits", function()
    local I = Data.DungeonRunItems
    local function put(id, rarity, ...) I[id] = { id = id, rarity = rarity, effects = { ... } } end
    put("phy150", "Mythic", { type = "stat_attr_add", stat = "_dmg_core_mul_physical", amount = 1.5 })
    put("mag75", "Legendary", { type = "stat_attr_add", stat = "_dmg_core_mul_magic", amount = 0.75 })
    put("cd30", "Mythic", { type = "stat_mul", stat = "attack_cooldown", amount = -0.3 })
    put("atk8", "Rare", { type = "stat_mul", stat = "damage", amount = 0.08 })
    put("burn", "Epic", { type = "stat_attr_add", stat = "_dmg_core_mul_burning", amount = 0.8 })
    local mage = with({ wmag = { unit_id = "wmag", mult = 50 } })
    local x = autoTeam({ owned = mage, view = view({ START, boost({ "water" }) }) })
    local value = function(id, owned) return x.M.value(id, owned or {}) end
    assert(value("mag75") > value("phy150"), value("mag75") .. " " .. value("phy150"))
    assert(value("mag75", { "mag75" }) < value("mag75"))
    assert(value("cd30", { "cd30" }) > value("cd30")) -- -60% is worth more than twice -30%
    eq(value("cd30", { "cd30", "cd30" }), 0)
    assert(math.abs(value("atk8") - 1.08) < 0.01)
    eq(value("burn"), 2)
    eq(#x.view.items, 0)
    for _, id in { "phy150", "mag75", "cd30", "atk8", "burn" } do I[id] = nil end
end)
case("Depths: the boss our team is strongest in, another one after losses, the stronger of two saved runs", function()
    local mage = with({ wmag = { unit_id = "wmag", mult = 50 } })
    local x = autoTeam({ owned = mage, view = deep() })
    x.cfg.depths = true
    eq(x.next(), "enter 3")
    x.cfg.losses["4:3"] = 9
    assert(x.next() ~= "enter 3")
    Data.DungeonRunItems.atk = { id = "atk", rarity = "Rare", effects = { { type = "stat_mul", stat = "damage", amount = 1 } } }
    local weak, strong = { items = {}, curses = {}, lives = 3 }, { items = { "atk" }, curses = {}, lives = 3 }
    for want, pair in { new = { weak, strong }, keep = { strong, weak } } do
        x = autoTeam({ owned = mage, view = deep() })
        x.cfg.depths, x.depths = true, { step = 1, lives = 3, old_run = pair[1], new_run = pair[2] }
        x.M.next_room()
        assert(x.did():find("^dungeon_run_depths " .. want), x.did())
    end
    Data.DungeonRunItems.atk = nil
end)
case("a trap unit counts half", function()
    local P, Units = power({})
    P.carry({}, {})
    Units.usopp_ts_evolved = Units.phy
    local function rate(id) return P.rate(id, 0, 1, 1e5, { { id = id, owned = { mult = 1 } } }, {}, {}) end
    eq(rate("usopp_ts_evolved"), rate("phy") / 2)
end)
case("buying order: a dear step only when the one it leads to can be paid, the cap and the fusion count", function()
    local P, Units = power({})
    P.carry({}, {})
    local bar = { { id = "dear", owned = { unit_id = "dear", mult = 1 } } }
    local function rate(lvl, goal, yen) return P.rate("dear", lvl, goal, yen, bar, {}, {}) end
    eq(rate(0, 3, 150000), 900 / 5000)
    eq(rate(1, 3, 150000), 8000 / 105000)
    eq(rate(1, 3, 100000), 100 / 35000)
    eq(rate(1, 2, 150000), 100 / 35000)
    eq(rate(3, 3, 150000), nil)
    eq(P.rate("spawn", 0, 3, 150000, bar, {}, {}), nil)
    Units.goku_ssj3_evolved = { damage = 100, attack_cooldown = 1 }
    Units.vegeta_majin_evolved = { damage = 100, attack_cooldown = 1 }
    Units.vegito = { damage = 100000, attack_cooldown = 1 }
    local goku = { id = "goku_ssj3_evolved", owned = { mult = 1 } }
    local one = P.rate(goku.id, 5, 8, 150000, { goku }, {}, {})
    local vego = { id = "vegeta_majin_evolved", owned = { mult = 1 } }
    assert(P.rate(goku.id, 5, 8, 150000, { goku, vego }, {}, {}) > one)
    local single = P.rate("vegito", 0, 6, 150000, { goku, vego }, {}, {})
    assert(single > 0)
    goku.owned.traits, vego.owned.traits = { { trait = "unique" } }, { { trait = "unique" } }
    assert(P.rate("vegito", 0, 6, 150000, { goku, vego }, {}, {}) > single * 2) -- double Unique
    eq(P.rate("vegito", 0, 6, 150000, { goku, vego }, {}, { _curse_super_purity = true }), single)
end)
case("Mage and Warrior are never taken together", function()
    local r = fight(3, "cursed", { curses = { "_curse_warrior" } })
    local x = world({ view = view({ START, r }, { curses = { "_curse_mage" } }), config = { avoid = {} } })
    eq(x.next(), "stop: no room to enter")
    x = world({ view = view({ START, r }), config = { avoid = {} } })
    eq(x.next(), "enter 3")
end)
case("match: the next room starts in place, it is entered once and its own number is counted", function()
    local x = world({ view = view({ START, fight(2, "fight", { cleared = true }), fight(3, "fight") }), room = { floor = 1, room = 2 }, config = { enable = true }, restart = true })
    x.fire("game_finished", { victory = true })
    eq(x.did(), "dungeon_run_enter 3") eq(x.reloads, 1)
    x.finished.Value = true
    x.fire("game_finished", { victory = false })
    eq(x.cfg.losses["1:3"], 1) eq(x.cfg.losses["1:2"], nil)
    eq(x.did(), "dungeon_run_enter 3 > dungeon_run_enter 3 true")
end)
case("team: equipped in the lobby and on the end screen; refused there, the lobby does it", function()
    local r = fight(3, "fight", boost({ "water", "light" }))
    local x = world({ view = view({ START, r }), owned = OWNED, config = { enable = true, swap = true, picks = PICKS } })
    x.M.equip(x.M.next_room())
    eq(x.applied.owner, "dungeon") eq(x.applied.t[3], "wmag") assert(x.M.swapped and x.M.keepsHotbar())
    local function after(equipped, swap, noEquip)
        local w = world({ view = view({ START, fight(2, "fight", { cleared = true }), r }), owned = OWNED, equipped = equipped, room = { floor = 1, room = 2 },
            config = { enable = true, swap = swap, picks = PICKS }, noEquip = noEquip })
        w.fire("game_finished", { victory = true })
        return w.calls[1] .. (w.applied and " swapped" or "")
    end
    eq(after({ "bulma" }, true), "dungeon_run_enter 3 swapped")
    eq(after({ "bulma" }, true, true), "teleport_back_to_lobby swapped")
    eq(after({ "bulma" }, false), "dungeon_run_enter 3")
    eq(after({ ["1"] = "bulma", ["2"] = "speedwagon", ["3"] = "wmag", ["4"] = "lphy", ["5"] = "idol", ["6"] = "elfy" }, true), "dungeon_run_enter 3")
end)

case("picks: no gaps, a unit already in the list swaps places, taking one off closes up", function()
    local x = world({ config = { picks = {} } })
    local function list() return table.concat(x.cfg.picks.fire, ",") end
    x.M.setPick("fire", 3, "a") eq(list(), "a,,")
    x.M.setPick("fire", 2, "b") x.M.setPick("fire", 3, "c") eq(list(), "a,b,c")
    x.M.setPick("fire", 1, "c") eq(list(), "c,b,a")
    x.M.setPick("fire", 2, "d") eq(list(), "c,d,a")
    x.M.setPick("fire", 1, nil) eq(list(), "d,a,")
    x.M.setPick("fire", 3, "d") eq(list(), "a,d,")
end)
case("auto fill: leveled units of the element only, the user's picks stay", function()
    local owned = {}
    for id in Data.Units do owned[id] = { unit_id = id, xp = 400000 } end
    owned.wmag.xp, owned.fphy.xp = 500000, 10
    local x = world({ config = { picks = { light = { "lmag", "", "" } } } })
    x.M.autofill(owned)
    eq(table.concat(x.cfg.picks.water, ","), "wmag,wmag2,")
    eq(table.concat(x.cfg.picks.light, ","), "lmag,lphy,")
    eq(table.concat(x.cfg.picks.fire, ","), "fphy_evolved,,")
    eq(x.cfg.picks.any[1], "wmag") eq(x.cfg.picks.ice, nil) eq(x.cfg.picks.support, nil)
end)
case("preview: the room being fought, else the next fight, nothing without a run", function()
    local r = fight(3, "fight", boost({ "water", "light" }))
    local x = world({ view = view({ START, r }), owned = OWNED, config = { picks = PICKS } })
    eq(x.M.preview(), nil)
    x.M.refresh()
    local p = x.M.preview()
    assert(not p.now and p.name == "Battle Room" and p.boosts[1].element == "water" and p.team[4] == "lphy")
    x = world({ view = view({ START, r }), owned = OWNED, config = { picks = PICKS }, room = { floor = 1, room = 3 } })
    x.M.refresh()
    eq(x.M.preview().now, true)
end)
case("room log: newest first with team, boosts and result, 30 at most", function()
    local x = world({ view = view({ START, fight(2, "fight", boost({ "water" })) }), owned = OWNED, equipped = { ["1"] = "bulma", ["3"] = "wmag" }, room = { floor = 1, room = 2 } })
    x.M.refresh()
    for _ = 1, 31 do x.fire("game_finished", { victory = false }) end
    x.fire("game_finished", { victory = true, stats = { time_taken = 377 } })
    local e = x.cfg.log[1]
    eq(#x.cfg.log, 30) eq(table.concat(e.team, ","), "bulma,,wmag,,,") eq(e.boosts[1], "water") eq(e.time, 377)
    assert(e.won and not x.cfg.log[2].won and e.name == "Battle Room")
end)
case("match: a refused enter is tried again after 3 s, not 20", function()
    local n = 0
    local x = world({ view = view({ START, fight(2, "fight", { cleared = true }), fight(3, "fight") }), room = { floor = 1, room = 2 }, config = { enable = true }, restart = true,
        refuse = function() n += 1 return n < 3 end })
    x.fire("game_finished", { victory = true })
    eq(x.did(), "dungeon_run_enter 3 > dungeon_run_enter 3 > dungeon_run_enter 3") eq(x.reloads, 1)
end)

local failed = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then failed += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n        " .. tostring(err)))
end
print(("%d cases, %d failed"):format(#cases, failed))
process.exit(failed > 0 and 1 or 0)

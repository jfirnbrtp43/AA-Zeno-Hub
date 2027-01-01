-- Summer, Takedown Farm, Dungeon Run and skins: lune run tools/regression/pilots_test
-- Runs the whole modules in a fake lobby or match.
local fs, luau, serde, process = require("@lune/fs"), require("@lune/luau"), require("@lune/serde"), require("@lune/process")
local function noop() end
local function folder(kids)
    return { FindFirstChild = function(_, n) return kids[n] end, GetChildren = function() local t = {} for _, k in kids do table.insert(t, k) end return t end }
end
local Units = {
    enel = { name = "Enel", evolve = { normal = { _takedown_requirement = 100 } } }, enel_evolved = { name = "Enel (Evolved)", evolved = { from = "enel" } },
    ace = { name = "Ace" }, law = { name = "Law" }, bulma = { name = "Bulby", farm_amount = 1 },
}

-- o: mode, config, owned (uuid -> unit), hotbar (slot -> uuid), step (Cycle's mode key), level, placed, ui = false
local function world(o)
    local clock, calls, logs, notes, spawned, handlers, toggles = { t = 1000 }, {}, {}, {}, {}, {}, {}
    local env, uiOff = {}, o.ui == false
    local pd = { collection = { owned_units = o.owned or {}, equipped_units = {} }, inventory = { unique_items = o.items or {}, normal_items = {} } }
    local eq, owned = pd.collection.equipped_units, pd.collection.owned_units
    local function put(slot, uuid) eq[tostring(slot)] = uuid owned[uuid].equipped_slot = tostring(slot) end
    for slot, uuid in o.hotbar or {} do put(slot, uuid) end
    local config = serde.decode("json", serde.encode("json", o.config or {})) -- as read back after a teleport
    local remotes = {}
    function remotes.unequip_unit(uuid) local s = owned[uuid].equipped_slot if s then eq[s] = nil owned[uuid].equipped_slot = nil end end
    function remotes.equip_unit(uuid, slot) if not eq[slot] then put(slot, uuid) end end
    local budget = math.huge
    local session = { profile_data = pd, collection = { collection_profile_data = pd.collection } }
    local gui = { session = session, notification_windows_ui = { show_matchmaking_popup = noop } }
    local LevelData = o.level
    local loader = {
        LevelData = LevelData,
        load_client_service = function(_, n) return n == "GUIService" and gui or { session = session } end,
        load_core_service = function() return { TYPES = {}, NUM_ROOMS = 20 } end,
    }
    local LP = { Name = "me", UserId = 1, FindFirstChild = noop, GetAttribute = noop }
    local signal = { Connect = function(_, fn) handlers.remote_finished = fn return { Disconnect = noop } end }
    local s2c = { WaitForChild = function() return { OnClientEvent = signal } end, game_finished = { OnClientEvent = signal } }
    local endpoints = { WaitForChild = function() return s2c end, server_to_client = s2c }
    local RS = { WaitForChild = function() return endpoints end, endpoints = endpoints }
    local weather = { Value = "clear" }
    local Hub = {
        mode = o.mode, booted = true, connections = {},
        Core = {
            config = config, save_config = noop, keys = function(t) local k = {} for n in t do table.insert(k, n) end return k end, paths = { data = "Data" },
            log = function(...) local t = table.pack(...) for i = 1, t.n do t[i] = tostring(t[i]) end table.insert(logs, table.concat(t, " ")) end,
            on = function(n, fn) handlers[n] = fn return noop end, emit = noop,
        },
        Game = {
            data = function(n) return n == "Units" and Units or n == "Worlds" and { aot = { infinite = { id = "aot_infinite" } } } or n == "Skins" and { s = { id = "s", for_unit = "ace", _skin_set = "summer2", _skin_rarity = "Rare" } }
                or n == "Items" and { skin_s = { usage = { type = "apply_skin", skin_id = "s" } } } or {} end,
            profile = function() return pd end, collection = function() return pd.collection end, loader = function() return loader end, modifier = function() return 1 end,
            invoke = function(n, ...)
                table.insert(calls, n)
                if remotes[n] then return remotes[n](...) end
                return true
            end,
        },
        Joiner = { unlocked = function() return true end, folder = function() return "pads" end, matchmake = function() return true end },
        Cycle = { active = function() return o.step end, want_lobby = function() return false end },
        UI = not uiOff and { Library = { Notify = function(_, m) table.insert(notes, m) end, Toggles = toggles } } or nil,
    }
    env.ZenoHub = Hub
    local function sleep(n)
        clock.t += n or 0.03
        budget -= 1
        if budget <= 0 then error("stopped", 0) end
    end
    local globals = {
        getgenv = function() return env end, script = {}, isfile = function() return false end, writefile = noop, readfile = noop, appendfile = noop,
        task = { wait = sleep, spawn = function(f, ...) if o.now then f(...) else table.insert(spawned, { f, ... }) end end, delay = noop },
        os = { clock = function() return clock.t end, time = os.time, date = os.date },
        workspace = {
            FindFirstChild = function(_, n) return n == "_EVENT_CHALLENGES" and o.mode == "lobby" and {} or nil end,
            _EVENT_CHALLENGES = { Lobbies = { FindFirstChild = function() return { FindFirstChild = function() return weather end } end } },
            _UNITS = folder(o.placed or {}), GetServerTimeNow = function() return 0 end,
        },
        game = { ReplicatedStorage = RS, GetService = function(_, n) return n == "ReplicatedStorage" and RS or n == "Players" and { LocalPlayer = LP } or { JSONEncode = function(_, v) return serde.encode("json", v) end } end },
    }
    local x = { Hub = Hub, config = config, calls = calls, logs = logs, notes = notes, clock = clock, handlers = handlers, toggles = toggles, spawned = spawned, eq = eq, put = put, owned = owned }
    function x.load(name) local m = luau.load((fs.readFile("src/" .. name .. ".lua"):gsub("\r\n", "\n")), { environment = globals })(Hub) return m end
    function x.count(n) local c = 0 for _, v in calls do if v == n then c += 1 end end return c end
    function x.bar() local t = {} for s = 1, 6 do t[s] = eq[tostring(s)] or "-" end return table.concat(t, ",") end
    function x.clearBar() for s, u in table.clone(eq) do eq[s] = nil owned[u].equipped_slot = nil end end
    function x.run(i, waits) budget = waits local ok, err = pcall(table.unpack(spawned[i])) budget = math.huge assert(ok or err == "stopped", err) end
    function x.logged(s) return table.concat(logs, "\n"):find(s, 1, true) ~= nil end
    function x.remotes(t) for k, v in t do remotes[k] = v end end
    return x
end
local function bag() -- H* = the user's own team, T* = what the modes bring
    return { h1 = { unit_id = "law" }, h2 = { unit_id = "ace" }, t1 = { unit_id = "enel_evolved", uuid = "t1" }, t2 = { unit_id = "ace", xp = 5 }, b = { unit_id = "bulma" } }
end
local function lobby(o)
    o.mode, o.owned, o.hotbar = "lobby", o.owned or bag(), o.hotbar or { "h1", "h2" }
    local x = world(o)
    x.Hub.Skins = x.load("skins")
    x.Hub.Summer = x.load("summer")
    return x, x.Hub.Summer
end
local HUNT = { summer = { enable = true, manual = true, teams = { default = { "enel", "ace" } } } }

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end

case("a saved team follows a unit that has evolved", function()
    local x, S = lobby({ config = HUNT })
    assert(S.apply({ "enel", "ace" }, "t") and x.bar() == "t1,t2,-,-,-,-", x.bar())
    assert(#x.notes == 0)
end)
case("the evolved fallback leaves a copy another slot names", function()
    local x, S = lobby({ config = HUNT })
    assert(S.apply({ "enel", "enel_evolved" }, "t"))
    assert(x.eq["2"] == "t1" and x.eq["1"] == "h1", x.bar())
end)
case("a unit that is gone: one notice per visit, the Hunt goes on", function()
    local owned = bag()
    owned.t1 = nil
    local x, S = lobby({ config = HUNT, owned = owned })
    assert(S.apply({ "enel", "ace" }, "t") and S.apply({ "enel", "ace" }, "t"))
    assert(#x.notes == 1 and x.notes[1]:find("Enel"), #x.notes .. " notices")
end)
case("the own hotbar comes back after a Hunt, over a teleport", function()
    local x, S = lobby({ config = HUNT })
    assert(S.join() and x.bar() == "t1,t2,-,-,-,-", x.bar())
    local config = x.config
    config.summer.enable = false
    local y, S2 = lobby({ config = config, hotbar = { "t1", "t2" } })
    assert(S2.busy() == "the hotbar", "the joiners wait")
    y.run(1, 200)
    assert(y.bar() == "h1,h2,-,-,-,-", y.bar())
    assert(not S2.busy() and y.config.summer.hotbar == nil)
end)
case("the Hunt keeps its team while it is on; another mode gets the own hotbar", function()
    local x, S = lobby({ config = HUNT })
    S.join()
    assert(not S.busy())
    S.hotbarBack("summer")
    assert(x.bar() == "t1,t2,-,-,-,-", x.bar())
    S.hotbarBack("relics")
    assert(x.bar() == "h1,h2,-,-,-,-", x.bar())
end)
case("a hotbar changed by hand or by a Team Loadout stays, and is the one kept by the next swap", function()
    local x, S = lobby({ config = HUNT })
    S.join()
    x.clearBar() x.put(1, "b")
    S.hotbarBack("relics")
    assert(x.bar() == "b,-,-,-,-,-", x.bar())
    S.apply({ "enel", "ace" }, "t", "summer")
    S.hotbarBack("relics")
    assert(x.bar() == "b,-,-,-,-,-", x.bar())
end)
case("two Hunts in a row and an unfinished swap keep the first hotbar", function()
    local x, S = lobby({ config = HUNT })
    S.join()
    S.apply({ "ace", "enel" }, "t", "summer")
    assert(x.config.summer.hotbar.slots["1"] == "h1")
    x.remotes({ equip_unit = function() end }) -- every equip is refused
    assert(not S.apply({ "bulma" }, "t", "summer"))
    assert(x.config.summer.hotbar.slots["1"] == "h1" and x.config.summer.hotbar.left == nil)
    assert(not S.apply({ "bulma", "ace" }, "t", "summer"))
    assert(x.config.summer.hotbar.slots["1"] == "h1", "half a farm team is not the user's hotbar")
end)
case("matchmaking is left when a queue times out and before the pad", function()
    local config = serde.decode("json", serde.encode("json", HUNT))
    config.summer.matchmaking = true
    local x, S = lobby({ config = config })
    assert(S.join() and x.count("leave_matchmaking") == 0)
    x.clock.t += 60
    assert(S.join() and x.count("leave_matchmaking") == 0, "still queued")
    x.clock.t += 61
    S.join()
    assert(x.count("leave_matchmaking") == 1, "timed out")
    x.clock.t += 121
    S.join()
    local pad, left = table.find(x.calls, "request_join_lobby"), 0
    for i, c in x.calls do if c == "leave_matchmaking" and i < (pad or 0) then left = i end end
    assert(pad and left > 0 and x.logged("pad join true start true"))
end)
case("Follow Teammates is applied once in a Hunt", function()
    local x = world({ mode = "match", config = HUNT, level = { id = "summer2_event" } })
    local S = x.load("summer")
    local p = S.pilot({ follow = { enable = true, units = 3, wave = 7 }, distance = 50 }, { "a", "b" })
    assert(p and p.follow.enable == false)
end)

local FARM = { joiner = { takedown = { enable = true, units = { enel = true } } } }
local function farm(o)
    o.owned = bag()
    o.owned.e = { unit_id = "enel", uuid = "e", total_takedowns = o.done and 100 or 20 }
    local x = lobby(o)
    return x, x.load("takedown")
end
local function farmMatch(config, placed)
    local x = world({ mode = "match", config = config, level = { id = "aot_infinite" }, placed = placed })
    return x, x.load("takedown")
end
case("Takedown Farm as a Cycle step runs its match with the own switch off, and only that match", function()
    local config = serde.decode("json", serde.encode("json", FARM))
    config.joiner.takedown.enable = false
    local x, TD = farm({ config = config, step = "takedown" })
    TD.plan().on_join()
    local _, M = farmMatch(x.config)
    assert(M.piloting(), "Cycle step")
    local y, TD2 = farm({ config = x.config })
    local _, M2 = farmMatch(y.config)
    assert(not M2.piloting(), "after the next lobby")
    TD2.plan().on_join()
    assert(not y.config.joiner.takedown.cycle, "joined without the cycle")
end)
case("a finished farm switches the toggle off and gives the hotbar back", function()
    local x, TD = farm({ config = FARM })
    TD.plan()
    assert(x.eq["1"] == "e", x.bar())
    x.owned.e.total_takedowns = 100
    local shown
    x.toggles.TDEnable = { SetValue = function(_, v) shown = v end }
    assert(TD.plan() == nil and shown == false)
    assert(x.bar() == "h1,h2,-,-,-,-", x.bar())
end)
case("goal met: the way back is tried until it works; rounds are counted against the profile", function()
    local x, TD = farm({ config = FARM })
    TD.plan().on_join()
    local td = { Value = 50 }
    local m = { _stats = folder({ uuid = { Value = "e" }, takedown_count = td }) }
    m.FindFirstChild = function(_, n) return m[n] end
    local y, M = farmMatch(x.config, { m })
    y.run(1, 2)
    y.handlers.remote_finished()
    td.Value = 60 -- kills after the round's end
    assert(not M.goalMet())
    y.handlers.match_restarted()
    assert(y.logged("highest read in the last one 60"))
    td.Value = 30
    y.run(1, 4)
    for _, s in y.spawned do if s[1] == pcall then s[1](table.unpack(s, 2)) end end
    assert(y.count("teleport_back_to_lobby") >= 2, y.count("teleport_back_to_lobby") .. " tries")
    local z = lobby({ config = y.config, owned = { e = { unit_id = "enel", uuid = "e", total_takedowns = 110 } }, hotbar = {} })
    local before = #z.spawned
    z.load("takedown")
    z.run(before + 1, 100)
    assert(z.logged("counted 80 in rounds of 50 + 30 | profile gained 90"), table.concat(z.logs, "\n"))
end)

case("Takedown Farm: after the sacrifice only a buffer that helps the unit goes down, never upgraded (user, 2027-01-01)", function()
    local src = fs.readFile("src/takedown.lua"):gsub("\r\n", "\n")
    local from = src:find("local function rule(slot)", 1, true)
    local body = src:sub(from, src:find("function TD.pilot(", from, true) - 1)
    local function holds(kind, buffer, pending)
        local slots = { "unit", "bulma", "femto_egg", nil, nil, buffer }
        local function no() return false end
        local rule = luau.load(body .. "return rule", { environment = {
            slotId = function(s) return slots[s] end, Units = { unit = { _base_damage_type = kind } }, table = table, select = select, math = math,
            BULBY = "bulma", GRIFFIN = "femto_egg", BUFFER = { magic = { "leafa_evolved", "leafa" }, physical = { "erwin" } },
            farmsMaxed = function() return true end, griffinPending = function() return pending end, isFarm = no, isIdol = no, mine = function() return { 1 } end,
            isBuffer = function(id) return id == buffer end, placedAll = function() return true end, lvlOf = function() return 9 end, maxed = function() return true end,
        } })()
        local _, up, hold = rule(6)
        assert(up == -2, "Auto Play never upgrades a buffer")
        return hold
    end
    assert(not holds("physical", "erwin", false) and not holds("magic", "leafa_evolved", false), "the buffer of the unit's type")
    assert(holds("true_damage", "erwin", false) and holds("magic", "erwin", false) and holds("physical", "leafa", false), "no other one")
    assert(not holds("true_damage", "erwin", true), "the sacrifice still gets its Erwins")
end)

case("Dungeon Run as a Cycle step owns its match with the own switch off, and only then", function()
    local VIEW = { floor = 1, floors = 3, rooms = { { id = 2, type = "fight", difficulty = 1, cleared = false, loot = {} } } }
    local function dungeon(o)
        local x = world(o)
        x.remotes({ dungeon_run_get = function() return VIEW end })
        return x, x.load("dungeon")
    end
    local x, D = dungeon({ mode = "lobby", config = { joiner = { dungeon = { enable = false } } }, step = "dungeon" })
    assert(D.next_room() == 2)
    local function match(config) return dungeon({ mode = "match", config = config, level = { id = "d", _dungeon_run = { floor = 1, room = 2 } } }) end
    local y, M = match(x.config)
    assert(M.owns_finish(), "Cycle step")
    y.handlers.remote_finished({ victory = false })
    assert(y.config.joiner.dungeon.losses["1:2"] == 1 and y.count("dungeon_run_enter") > 0, "next room from the match")
    local z, L = dungeon({ mode = "lobby", config = y.config })
    assert(L.next_room() == 2)
    local _, N = match(z.config)
    assert(not N.owns_finish(), "after the next lobby")
end)

case("skins without a window: no error; one copy always stays", function()
    local x = world({ mode = "lobby", ui = false, owned = { a = { unit_id = "ace" } }, items = { { item_id = "skin_s", uuid = "i1" }, { item_id = "skin_s", uuid = "i2" } } })
    x.remotes({ use_unique_item = function() x.owned.a.skin = { _skin_id = "s" } end })
    local K = x.load("skins")
    K.run()
    assert(x.logged("skins: put s on Ace") and not x.logged("ERROR"), table.concat(x.logs, "\n"))
    assert(table.concat(K.toSell("summer2", { Rare = true }), ",") == "i2")
end)

local failed = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then failed += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n        " .. tostring(err)))
end
if failed > 0 then print(failed .. " failed") process.exit(1) end
print("pilots_test ok")

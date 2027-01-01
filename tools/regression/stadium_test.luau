-- Heaven's Stadium (review 2026-12-30): lune run tools/regression/stadium_test
-- Runs the whole src/stadium.lua (and parts of stadium_play, halloween, misty) in a fake game on a fake clock.
local fs, luau, process, roblox = require("@lune/fs"), require("@lune/luau"), require("@lune/process"), require("@lune/roblox")
local Vector3, CFrame = roblox.Vector3, roblox.CFrame
local function read(path) return (fs.readFile(path):gsub("\r\n", "\n")) end
local function cut(path, from, to)
    local src = read(path)
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end
local function run(code, globals, ...) return luau.load(code, { environment = globals })(...) end
local function noop() end
local function val(v) return { Value = v } end
local function typeOf(v) return pcall(function() return v.Magnitude end) and type(v) == "userdata" and "Vector3" or type(v) end
local function inst(kids, attrs) -- a fake Instance
    local o = table.clone(kids)
    function o.FindFirstChild(_, n) return kids[n] end
    function o.GetChildren() local t = {} for _, k in kids do table.insert(t, k) end return t end
    function o.GetAttribute(_, n) return attrs and attrs[n] end
    return o
end
local function world() -- threads on a fake clock
    local w = { now = 1000, threads = {} }
    local function step(t, ...) local ok, d = coroutine.resume(t.co, ...) assert(ok, d) if coroutine.status(t.co) ~= "dead" then t.at = w.now + (d or 0) table.insert(w.threads, t) end end
    w.task = {
        spawn = function(f, ...) step({ co = coroutine.create(f) }, ...) end,
        wait = function(s) return coroutine.yield(math.max(s or 0, 0.03)) end, defer = noop,
    }
    function w.go(sec)
        local stop = w.now + sec
        while true do
            local bi
            for i, t in w.threads do if t.at <= stop and (not bi or t.at < w.threads[bi].at) then bi = i end end
            if not bi then break end
            local t = table.remove(w.threads, bi)
            w.now = math.max(w.now, t.at)
            step(t)
        end
        w.now = stop
    end
    w.os = { clock = function() return w.now end, time = function() return math.floor(w.now) + 1e9 end }
    return w
end

-- o: mode ("lobby" / "match"), cfg, invoke(name, ...), defs, survival, lobby (arena lobby), keys, names, attrs
local function stadium(o)
    local w = world()
    local me = inst({ Name = "Me", UserId = 1 })
    local handlers, calls, logs = {}, {}, {}
    local data = o.data or { GameStarted = val(false), GameFinished = val(false) }
    local attrs = { _base_centre = Vector3.new(0, 0, 0), _floor_y = 0, _open_doors = "0,50", _walls = "", _cover = "" }
    for k, v in o.attrs or {} do attrs[k] = v end
    local session = { defense_units = o.defs or {} }
    local core = {
        read = function() return 5, o.hp or 440, nil, 440 end, band_heal = function() return 110 end, cleared_top = function() return true end, fight_top = function() return 4 end,
        survival_keys_left = function() return o.keys or 0 end,
    }
    local placement = { arena_wall_spot_ok = function() return true end, arena_wall_snap = function(_, along) return along, 1, 1 end, arena_wall_repair_target = noop }
    local gui = { session = session, party_ui = { incoming_invites = {} } }
    local Hub = {
        mode = o.mode, connections = {},
        Core = {
            config = { stadium = o.cfg }, saves = 0, log = function(...) local t = { ... } for i, v in t do t[i] = tostring(v) end table.insert(logs, table.concat(t, " ")) end,
            save_config = noop, on = function(n, f) handlers[n] = f return noop end,
        },
        Game = {
            loader = function() return {
                LevelData = { _heavens_arena_mode = o.survival and "survival" or "climb" }, IsArenaLobby = o.lobby,
                load_client_service = function(_, n) return n == "GUIService" and gui or {} end,
                load_core_service = function(_, n) return n == "PlacementCore" and placement or core end,
            } end,
            profile = function() return { _heavens_arena = {} } end, data = function() return {} end,
            invoke = function(n, ...) table.insert(calls, { n, ... }) if o.invoke then return o.invoke(n, ...) end end,
        },
        AutoPlay = { entryPaths = function() return { { pos = Vector3.new(30, 0, 0), dir = Vector3.new(-1, 0, 0) } } end },
        require = function() return o.funnel or run(read("src/funnel.lua"), { bit32 = bit32, table = table, math = math }) end,
    }
    if o.party then Hub.Party = { owner = noop, accept = noop, invite = noop, id = noop } end
    local people = { me }
    for _, n in o.here or {} do table.insert(people, inst({ Name = n, UserId = #people + 1 })) end
    local env = { ZenoHub = Hub }
    local ws = inst({ _DATA = inst(data), _arena = o.mode == "match" and inst({}, attrs) or nil, _UNITS = inst({}), _PORTALS = o.pad and inst({ Lobbies = inst({ inst({ Name = "pad1", Owner = val(me) }) }) }) or nil })
    ws.GetServerTimeNow = function() return w.now end
    Hub.Stadium = run(read("src/stadium.lua"), {
        getgenv = function() return env end, script = {}, task = w.task, os = w.os, workspace = ws, Vector3 = Vector3, CFrame = CFrame, typeof = typeOf,
        game = { GetService = function(_, n)
            if n == "Players" then return { LocalPlayer = me, GetPlayers = function() return people end } end
            return { endpoints = { server_to_client = { show_message = { OnClientEvent = { Connect = function(_, f) handlers.message = f return {} end } } } } }
        end },
    }, Hub)
    local function count(name) local n = 0 for _, c in calls do if c[1] == name then n += 1 end end return n end
    return Hub.Stadium, { w = w, fire = handlers, data = data, calls = calls, logs = logs, count = count, session = session, attrs = attrs, cfg = o.cfg, gui = gui, people = people, hub = Hub, o = o }
end
local function finish(x) x.data.GameFinished.Value = true x.w.go(4) end
local function restart(x) x.data.GameStarted.Value, x.data.GameFinished.Value = false, false x.fire.match_restarted() end

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end

case("replay: the start waits for the Defenses again, right after the restart", function()
    local mine = { item_id = "arena_mine", unit_uuid = "m", item_cap = 1, item_used = 0 }
    local S, x = stadium({ mode = "match", cfg = { on = true }, defs = { mine }, invoke = function(n) if n == "spawn_unit" then mine.item_used = 1 return true end end })
    x.w.go(3)
    assert(x.count("spawn_unit") == 1 and not S.preStartBusy(), "first run")
    x.data.GameStarted.Value = true
    x.w.go(60)
    finish(x)
    mine.item_used = 0
    restart(x)
    assert(S.preStartBusy(), "the vote went out before the Defenses")
    x.w.go(4)
    assert(x.count("spawn_unit") == 2 and not S.preStartBusy())
end)
case("replay: a funnel plan of the last run stops and writes nothing back", function()
    local plans, placed = 0, 0
    local funnel = {
        rects = function() return {} end, map = function() return {} end, add = noop, wallRect = function() return { 0, 0, 0, 0 } end, evaluate = function() return { unreachable = 0 } end,
        plan = function(_, _, _, yield) plans += 1 for _ = 1, 300 do yield() end return { { along = "x", gx = plans, gz = 1 } }, { entries = 2, length = 1 }, { entries = 1, length = 2 } end,
    }
    local S, x = stadium({ mode = "match", survival = true, funnel = funnel, cfg = { on = true, wallReserve = 0 }, defs = { arena_wall = { count = 3 } },
        invoke = function(n, _, gx) if n == "request_place_arena_wall" then placed += 1 assert(gx == 2, "a wall of the old plan") return true, 2 end end })
    x.w.go(3)
    assert(plans == 1)
    restart(x)
    assert(S.preStartBusy(), "waits for the new plan")
    x.w.go(20)
    assert(plans == 2 and placed == 1, plans .. " plans, " .. placed .. " walls")
    for _, l in x.logs do assert(not l:find("ERROR"), l) end
end)
case("defenses: refused cells are not asked twice in a run, a wall change or a replay asks again", function()
    local seen, twice, ask = {}, 0, 0
    local S, x
    S, x = stadium({ mode = "match", cfg = { on = true }, defs = { { item_id = "arena_mine", unit_uuid = "m", item_cap = 1 } }, invoke = function(n, _, cf)
        if n ~= "spawn_unit" then return end
        ask += 1
        local k = tostring(cf.Position)
        if seen[k] then twice += 1 end
        seen[k] = true
        x.fire.message("Cannot place unit here!")
        return false
    end })
    x.data.GameStarted.Value = true
    x.w.go(60)
    assert(ask >= 18 and twice == 0, ask .. " asked, " .. twice .. " twice")
    x.attrs._walls = "100,100,102,102"
    x.w.go(20)
    assert(twice > 0, "walls changed")
    twice = 0
    finish(x) restart(x)
    x.w.go(3)
    assert(twice > 0, "new run")
end)
case("defenses: another server message does not rule a cell out", function()
    local first, again
    local S, x
    S, x = stadium({ mode = "match", cfg = { on = true }, defs = { { item_id = "arena_mine", unit_uuid = "m", item_cap = 1 } }, invoke = function(n, _, cf)
        if n ~= "spawn_unit" then return end
        if not first then first = cf.Position elseif cf.Position == first then again = true end
        x.fire.message("Wave Completed!")
        return false
    end })
    x.w.go(40)
    assert(again, "the best cell was given up")
end)
case("a missing value in _DATA does not end the match loop", function()
    local _, x = stadium({ mode = "match", data = { GameStarted = val(false) }, cfg = { on = true }, defs = { { item_id = "arena_mine", unit_uuid = "m", item_cap = 1 } }, invoke = function() return true end })
    x.w.go(3)
    assert(x.count("spawn_unit") >= 1)
end)
case("heal: a gum only when it fits whole", function()
    for hp, want in { [434] = 0, [331] = 0, [330] = 1, [20] = 1 } do
        local S, x = stadium({ mode = "lobby", lobby = true, hp = hp, cfg = { on = true, heal = true, mode = "Fight" } })
        x.session.inventory = { get_number_of_owned_item = function() return 5 end }
        x.w.task.spawn(S.join)
        assert(x.count("use_arena_heal") == want, hp .. ": " .. x.count("use_arena_heal"))
    end
end)

-- The joiner asks every 3 s; blocked = the modes below play.
local function visit(S, x, sec)
    local t = x.w.now
    while x.w.now - t < sec do
        local why = S.blocked()
        if why then return why, x.w.now - t end
        x.w.task.spawn(S.join)
        x.w.go(3)
    end
end
case("a portal that never opens gives the lobby to the modes below, and leaves no pad", function()
    local cfg = { on = true, mode = "Climb" }
    local S, x = stadium({ mode = "lobby", lobby = true, pad = true, cfg = cfg, invoke = function(n) if n == "open_arena_portal" then return "nope" end end })
    local why = visit(S, x, 200)
    assert(why and x.count("open_arena_portal") == 3, tostring(why) .. x.count("open_arena_portal"))
    assert(x.count("request_leave_lobby") == 1, "our pad stays behind")
    assert(table.concat(x.logs, "\n"):find("open_arena_portal Climb try 1 true nope", 1, true), "the answer is logged")
    local again = stadium({ mode = "lobby", lobby = true, cfg = cfg })
    assert(again.blocked(), "also after the reload")
    x.w.go(301)
    assert(not S.blocked(), "for a few minutes only")
end)
case("Join Survival: two empty servers, then the modes below for 15 minutes", function()
    local cfg = { on = true, mode = "Join Survival" }
    local function server() return stadium({ mode = "lobby", lobby = true, cfg = cfg, invoke = function(n) if n == "get_survival_lobbies" then return {} end end }) end
    local S, x = server()
    assert(not visit(S, x, 140) and x.count("arena_lobby_switch") == 1, "one server change")
    S, x = server()
    assert(visit(S, x, 200) and x.count("arena_lobby_switch") == 0, "the second empty server ends it")
    x.w.go(840)
    assert(S.blocked(), "still resting")
    x.w.go(100)
    assert(not S.blocked(), "looks again")
end)
case("Group Survival: nobody with Host Keys for 10 minutes gives the lobby away, an invite or a key takes it back", function()
    local cfg = { on = true, mode = "Group Survival", group = "Me, Friend" }
    local S, x = stadium({ mode = "lobby", lobby = true, party = true, here = { "Friend" }, cfg = cfg })
    local why, after = visit(S, x, 900)
    assert(why and after >= 590, tostring(why) .. " " .. tostring(after))
    x.gui.party_ui.incoming_invites[x.people[2]] = true
    assert(not S.blocked(), "a member invites")
    x.gui.party_ui.incoming_invites = {}
    assert(S.blocked())
    x.o.keys = 1
    assert(not S.blocked(), "own keys")
end)
case("Group Survival: a member with keys never counts as nobody", function()
    local S, x = stadium({ mode = "lobby", lobby = true, party = true, here = { "Friend" }, keys = 2, cfg = { on = true, mode = "Group Survival", group = "Me, Friend" } })
    assert(not visit(S, x, 900))
end)

-- Stadium shop ------------------------------------------------------------------------------------------
local function shop(o) -- returns the ids sent to the server
    local sent, have = {}, { arena_ticket = o.tickets, arena_stretchy_band = o.gum or 0 }
    local lv = o.level or 0
    local core = {
        max_health_level = function() return lv end, max_health_cap = function() return o.cap or 9 end, read = function() return 5 end, max_health_price = function(l) return 500 + 150 * l end,
        is_arena_upgrade = function(id) return id == "arena_mine" end, defense_level = function() return 2 end, defense_unlocked = function() return true end,
        defense_upgrade_cap = function() return 2 end, best_cleared = function() return 4 end, defense_upgrade_price = function() return 100 end,
    }
    local buy = run(cut("src/halloween.lua", "local function tickets()", "-- NPC challenges") .. "return buyShop", {
        owned = function(id) return have[id] or 0 end, alive = function() return true end, log = noop, script = {}, task = { wait = noop }, wait = function(f) return f() end,
        cfg = { shop = { enable = true, keep = o.keep or 0, items = { arena_max_health = true, arena_mine = true, arena_stretchy_band = true }, prio = {} } },
        call = function(_, id) table.insert(sent, id) if id == "arena_max_health" then have.arena_ticket -= 500 + 150 * lv lv += 1 end end,
        Game = {
            invoke = function() local t = {} for i, id in o.list do t[id] = { item_cost = { item_id = "arena_ticket", amount = 1000 }, LayoutOrder = i } end return t end,
            loader = function() return { load_core_service = function() return core end } end, profile = function() return { _heavens_arena = {} } end,
            data = function() return { ITEM_CAPS = { arena_stretchy_band = 15 } } end,
        },
    })
    buy()
    return sent, have.arena_ticket
end
case("stadium shop: the real price decides, not the list price", function()
    local sent, left = shop({ list = { "arena_max_health" }, tickets = 700 })
    assert(#sent == 1 and left == 200, "500 was affordable")
    sent, left = shop({ list = { "arena_max_health" }, tickets = 2500, level = 6, keep = 1200 })
    assert(#sent == 0 and left == 2500, "1,400 goes under Keep")
end)
case("stadium shop: maxed items are skipped without a call", function()
    local sent = shop({ list = { "arena_max_health", "arena_mine", "arena_stretchy_band" }, tickets = 90000, level = 9, gum = 15 })
    assert(#sent == 0, table.concat(sent, " "))
end)

-- NPC challenges ----------------------------------------------------------------------------------------
case("challenge: a win on the last try is still claimed, a refused claim stops", function()
    local sent, complete = {}, true
    local quests = { get_first_unique_quest_by_id = function() return { uuid = "q" } end }
    local run1 = run(cut("src/halloween.lua", "local lastTry = {}", "-- Lobby jobs") .. "return runChallenge, nextChallenge", {
        cfg = { challenge = { enable = true, ids = { c = true }, tries = { day = "d", c = 5 } } }, os = { date = function() return "d" end, clock = os.clock }, CHALLENGES = { { level = "c", quest = "q", gate = 0, npc = "n" } },
        bestCleared = function() return 9 end, questDone = function() return false end, session = function() return { quest_handler = quests } end, Core = { save_config = noop }, Halloween = {}, LOBBY = true,
        ready = function() return true end, log = noop, task = { wait = noop }, script = {}, call = function(n) table.insert(sent, n) end,
        Game = { loader = function() return { load_core_service = function() return { is_quest_complete = function() return complete end } end } end },
    })
    for _ = 1, 6 do run1() end
    assert(table.concat(sent, " ") == "redeem_quest redeem_quest redeem_quest", table.concat(sent, " "))
    complete, sent = false, {}
    run1()
    assert(#sent == 0, "no sixth try")
end)

-- Misty Village -----------------------------------------------------------------------------------------
case("misty: the ground is found when the map loads after the hub", function()
    local ws, rp = { map = nil }, nil
    ws.FindFirstChild = function() return ws.map end
    ws.Raycast = function(_, _, _, p) return p.FilterDescendantsInstances[1] and { Position = "ground" } or nil end
    local ground = run(cut("src/misty.lua", "local terrain = workspace", "local function ownPositions()") .. "return ground", {
        workspace = ws, log = noop, Vector3 = Vector3, Enum = { RaycastFilterType = {} }, RaycastParams = { new = function() rp = {} return rp end },
    })
    assert(ground(Vector3.new(0, 0, 0)) == nil)
    ws.map = {}
    assert(ground(Vector3.new(0, 0, 0)) == "ground")
end)
case("misty: an unknown Defense and a missing value do not stop the placing", function()
    local placed, data = {}, inst({ GameStarted = val(true) })
    local pass = run(cut("src/misty.lua", "local function placePass()", "task.spawn(function()\n    local lastErr") .. "return placePass", {
        session = function() return { defense_units = { { item_id = "new_kind", unit_uuid = "a" }, { item_id = "spikes", unit_uuid = "b" } } } end, workspace = { FindFirstChild = function() return data end },
        cfg = { place = true, placeDay = true, placeTraps = true }, LD = { id = "x" }, lanes = { 1 }, DEFENSES = { spikes = {} }, TRAPS = { spikes = true }, RANK = {}, never = {}, nextTry = {},
        stageAllows = function() return true end, stageKeyOf = noop, os = os, task = { wait = noop }, debug = debug, log = noop, placeOne = function(d) table.insert(placed, d.item_id) return true end,
    })
    pass()
    assert(table.concat(placed, " ") == "spikes", table.concat(placed, " "))
end)

-- The shared route reader -------------------------------------------------------------------------------
case("routes: count defaults to 1, broken segments are skipped", function()
    local segs = run(cut("src/stadium_play.lua", "local function routeSegs(a)", "function StadiumPlay.arenaLanes()") .. "return routeSegs", {})(inst({}, { _routes = "1,2,3,4,5; -1.5,0,2,0;x,1;" }))
    assert(#segs == 2 and segs[1][5] == 5 and segs[2][1] == -1.5 and segs[2][5] == 1)
    assert(#run(cut("src/stadium_play.lua", "local function routeSegs(a)", "function StadiumPlay.arenaLanes()") .. "return routeSegs", {})(inst({})) == 0)
end)

-- Hill spots --------------------------------------------------------------------------------------------
case("hill units share the hill nearest the base that reaches a route, hybrid units do not go there", function()
    local function hill(x, z) return { pos = Vector3.new(x, 8, z), dx = x, dz = z, cls = "H", key = x * 1000 + z } end
    local S = { forceHill = {} }
    local arena = inst({}, { _layout_seed = 1, _routes = "r" })
    run(cut("src/stadium_play.lua", "local function arenaHills(R0)", "function StadiumPlay.isFuseVego"), {
        StadiumPlay = S, hillCache = {}, workspace = inst({ _arena = arena }), table = table, math = math, tostring = tostring,
        arenaRing = function() return Vector3.new(0, 0, 0), 10 end, flat = function(v) return Vector3.new(v.X, 0, v.Z) end,
        outerSegs = function() return { { 40, 0, 1 }, { -60, 0, 9 }, { -62, 0, 9 } } end, -- the busy route runs past the far hill
        allArenaHills = function() return { hill(-50, 0), hill(-52, 0), hill(30, 2), hill(30, 0), hill(0, -20) } end, -- the last one reaches no route
        ctx = { syncLayout = noop, fuseOn = noop, roleOf = function(d) return d.role end },
    })
    local got = S.rankHills({ id = "a", def = { hill_unit = true } }, 20, {})
    assert(#got == 4 and got[1].pos.X == 30 and got[1].pos.Z == 0 and got[2].pos.X == 30 and got[3].pos.X == -50)
    assert(S.rankHills({ id = "a", def = { hybrid_placement = true } }, 20, {}) == nil)
end)

local failed = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then failed += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n      " .. tostring(err)))
end
print(("%d cases, %d failed"):format(#cases, failed))
if failed > 0 then process.exit(1) end
print("stadium_test ok")

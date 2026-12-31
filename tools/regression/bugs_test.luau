-- Regression tests for the 2026-12-26 bug review: lune run tools/regression/bugs_test
-- Every case runs the real code cut out of src/ against a fake game and failed before its fix.
local fs, luau, serde, process = require("@lune/fs"), require("@lune/luau"), require("@lune/serde"), require("@lune/process")

local function read(path) return (fs.readFile(path):gsub("\r\n", "\n")) end
local function cut(path, from, to)
    local src = read(path)
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end
local function run(code, globals, ...) return luau.load(code, { environment = globals })(...) end
local function noop() end
local function val(v) return { Value = v } end
local function folder(kids) -- a fake Instance: children by name
    local o = table.clone(kids)
    o.FindFirstChild = function(_, n) return kids[n] end
    o.GetChildren = function() local t = {} for _, k in kids do table.insert(t, k) end return t end
    return o
end
local json = { JSONEncode = function(_, v) return serde.encode("json", v) end, JSONDecode = function(_, s) return serde.decode("json", s) end }
local function core(config) -- Core with a working event bus and an in-memory hub.json
    local handlers, c = {}, { config = config or {}, saves = 0, log = noop, short = tostring, commas = tostring, paths = { data = "Data" } }
    function c.on(name, fn) handlers[name] = handlers[name] or {} table.insert(handlers[name], fn) return noop end
    function c.emit(name, ...) for _, fn in handlers[name] or {} do fn(...) end end
    function c.save_config() c.saves += 1 end
    function c.keys(t) local k = {} for x in t do table.insert(k, x) end return k end
    return c
end
local function disk() -- the executor's file functions
    local files = {}
    return files, {
        isfile = function(p) return files[p] ~= nil end, readfile = function(p) return assert(files[p], "no file") end,
        writefile = function(p, s) files[p] = s end, appendfile = function(p, s) files[p] ..= s end,
    }
end

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end

-- Cycle Farmer ------------------------------------------------------------------------------------------
local function cycle(Core, mode, UI)
    local Hub = { Game = { endless = function(r) return r.stage == "Infinite" end }, Core = Core, mode = mode, connections = {}, UI = UI, Joiner = { mode_names = { "Story", "Summer Hunt", "Stadium" }, mode_keys = { Story = "story", ["Summer Hunt"] = "summer", Stadium = "stadium" } } }
    Hub.Cycle = run(read("src/cycle.lua"), { getgenv = function() return { ZenoHub = Hub } end, task = { spawn = noop, wait = noop } }, Hub)
    return Hub
end
for name, key in { ["Summer Hunt"] = "summer", Stadium = "stadium" } do
    case("cycle: a " .. name .. " win counts toward its step", function()
        local Core = core({ cycle = { enable = true, steps = { { mode = name, wins = 1 }, { mode = "Story", wins = 1 } } }, summer = { enable = true }, stadium = { on = true, mode = "Climb" } })
        local lobby = cycle(Core, "lobby")
        lobby.Summer, lobby.Stadium = { join = function() return true end }, { join = function() return true end, blocked = noop }
        local try = run(cut("src/joiner.lua", "local function try(mode)", "    local ok, plan, why = pcall(modes[mode])") .. "end\nreturn try",
            { Hub = lobby, Core = Core, cfg = { team = {} }, equipTeam = noop, Game = { loader = function() return {} end } })
        assert(try(key) == "joined", "the join went out")
        local saves = Core.saves
        try(key)
        assert(Core.saves == saves, "a retry every 3 s does not write hub.json again")
        cycle(Core, "match") -- the match loads the hub again on the same config
        Core.emit("run_finished", { victory = true })
        assert(Core.config.cycle.i == 2, "still on step " .. Core.config.cycle.i)
    end)
end
case("cycle: Step Wins set before Step Mode is kept", function()
    local w = {}
    local function add(_, id, o)
        local obj = { Value = o.Default }
        function obj:SetValue(v) self.Value = v o.Callback(v) end
        w[id] = obj
        return obj
    end
    local box = { AddToggle = add, AddDropdown = add, AddSlider = add, AddButton = noop, AddLabel = function() return { SetText = noop } end }
    local Core = core()
    cycle(Core, "lobby", { Tabs = { Joiner = { AddRightGroupbox = function() return box end } } })
    w.CycleWins:SetValue(30)
    w.CycleMode:SetValue("Story")
    assert(Core.config.cycle.steps[1].wins == 30, "slider says 30, saved " .. Core.config.cycle.steps[1].wins)
end)

-- Macro recorder ----------------------------------------------------------------------------------------
case("macro: two fast upgrade clicks record two steps", function()
    local unit, steps = { _stats = { upgrade = val(0) } }, {}
    local rec = run("local recorders = {}\n" .. cut("src/macro.lua", "function recorders.upgrade_unit_ingame", "function recorders.sell_unit_ingame") .. "return recorders", {
        mine = function() return true end, recording = { levels = {} }, task = { wait = coroutine.yield },
        unitStep = function(_, _, x) return x end, addStep = function(s, at) table.insert(steps, { s.Upgrade, at }) end })
    local a, b = coroutine.create(rec.upgrade_unit_ingame), coroutine.create(rec.upgrade_unit_ingame)
    coroutine.resume(a, 1, unit) coroutine.resume(b, 2, unit) -- both clicks before the server answered the first
    for tick = 1, 25 do
        if tick == 2 then unit._stats.upgrade.Value = 1 elseif tick == 4 then unit._stats.upgrade.Value = 2 end
        for _, co in { a, b } do if coroutine.status(co) == "suspended" then assert(coroutine.resume(co)) end end
    end
    assert(#steps == 2 and steps[1][1] == 1 and steps[2][1] == 2, #steps .. " of 2 upgrades recorded")
end)

-- Lobby summon ------------------------------------------------------------------------------------------
local function summon(during) -- one target, `during` runs inside the first pull; returns the config
    local cfg = { special = { enable = true, units = {} }, summon = { done = {}, empty = {} } }
    local state = { alive = true, cfg = cfg }
    run(cut("src/lobby.lua", "local function targetLoop(", "local function runTargets(") .. "targetLoop('special', { rukia = true }, 'rotation1')", {
        BANNER = { special = "EventClover" }, Core = core(), alive = function() return state.alive end, cfg = cfg, retryAt = {}, report = noop, deselect = noop,
        plans = { special = function() return "gems" end }, pull = function() return { { unit_id = during(state) or "other" } } end })
    return cfg
end
case("summon: switching it off mid-way does not mark the rotation as handled", function()
    assert(summon(function(s) s.cfg.special.enable = false end).summon.done.EventClover == nil)
end)
case("summon: a hub reload mid-way does not mark the rotation as handled", function()
    assert(summon(function(s) s.alive = false end).summon.done.EventClover == nil)
end)
case("summon: getting the target still marks it (guard)", function()
    assert(summon(function() return "rukia" end).summon.done.EventClover == "rotation1")
end)

-- Session tracker ---------------------------------------------------------------------------------------
case("session: matches longer than an hour stay in one session", function()
    local now, Core, _, io = 100000, core(), disk()
    local Hub = { Core = Core, Game = {}, connections = {}, mode = "match" }
    local g = table.clone(io)
    g.game = { GetService = function(_, n) return n == "HttpService" and json or { LocalPlayer = { Name = "tester" } } end }
    g.getgenv, g.task = function() return {} end, { spawn = noop, wait = noop, delay = noop }
    g.os = setmetatable({ time = function() return now end }, { __index = os })
    local Session = run(read("src/session.lua"), g, Hub)
    for _ = 1, 3 do now += 4000 Core.emit("run_finished", { victory = true, time = 3990, stage = "Infinite", gems = 100 }) end
    local text = Session.summary()
    assert(text:find("3 matches", 1, true), text)
    now += 3000 + 3601 -- a real gap of over an hour before a 50 min match
    Core.emit("run_finished", { victory = true, time = 3000, stage = "Infinite" })
    text = Session.summary()
    assert(text:find("1 matches", 1, true) and text:find("0h 50m", 1, true), "a new session starts with its first match: " .. text)
end)

-- Hold Joins until Here ---------------------------------------------------------------------------------
case("misc: Hold Joins until Here accepts the start of a name", function()
    local me = { Name = "Me", DisplayName = "Me" }
    local cfg, Misc = { wait_names = "fri" }, {}
    run(cut("src/misc.lua", "-- A name token matches", "players:AddInput(\"WaitNames\""), { Core = core({ party = { names = "fri" } }), Misc = Misc, cfg = cfg, LP = me,
        Players = { GetPlayers = function() return { me, { Name = "FriendOne", DisplayName = "Pal" } } end } })
    assert(Misc.missing_players() == nil, "still waiting for 'fri' with FriendOne in the server")
    cfg.wait_names = "fri, nobody"
    assert(Misc.missing_players() == "nobody", "a missing player still holds the joins")
end)

-- Summer team planner -----------------------------------------------------------------------------------
case("summer: the solo team gets the best Rukia and the best bleed unit", function()
    local function u(dmg, r, from) r.type = "physical" return { name = "", damage = dmg, attack_cooldown = 1, role = r, evolved = from and { from = from } } end
    local Units = { bulma = u(0, { farm = true }), rukia_bankai_evolved = u(50, { slow = true }, "rukia_bankai"), rukia_bankai = u(20, { slow = true }), bleed_best = u(300, { bleed = true }), bleed_weak = u(10, { bleed = true }),
        goku_ssj3_evolved = u(900, {}), vegeta_majin_evolved = u(900, {}), erwin = u(1, { buffer = true }) }
    local owned = {}
    for id in Units do owned[id .. "#1"] = { unit_id = id, xp = 1000 } end
    local Summer = { role = function(id) return Units[id].role end }
    run(cut("src/summer.lua", "local function weatherFactor(", "-- Multi farming (user"), { Summer = Summer, Units = Units, SLOW_FIRST = { "rukia_bankai_evolved", "rukia_bankai", "rukia" }, BULBY = "bulma",
        CARROT = "goku_ssj3_evolved", VEGO = "vegeta_majin_evolved", evolvesTo = { rukia_bankai = true }, weatherName = tostring, Hub = { Skins = { score = function(o) return o.xp end, pearlBoost = function() return 0 end } } })
    local team = Summer.plan("clear", owned, false)
    assert(team[2] == "rukia_bankai_evolved" and team[3] == "bleed_best", ("slot 2 %s, slot 3 %s"):format(team[2], team[3]))
end)

-- Stadium wall funnel -----------------------------------------------------------------------------------
local function funnel(accepts) -- returns the spots asked for, after a few passes of the 2 s loop
    local asked = {}
    local attrs = { _open_doors = "0,50", _base_centre = { X = 0, Z = 0 } }
    local g = { workspace = { FindFirstChild = function(_, n) return n == "_arena" and { GetAttribute = function(_, k) return attrs[k] end } or nil end },
        placementCore = function() return { arena_wall_spot_ok = function(along, gx, gz) return along == "x" and gx == 0 and gz >= 1 and gz <= 3 end } end,
        cfg = { wallReserve = 0 }, wallStock = function() return 1 end, Stadium = {}, funnelBusy = false, refused = false, refusedSpots = {}, funnelTurnAt = 0,
        alive = function() return true end, log = function(a, b) if a == "ERROR" then error(b) end end, task = { spawn = function(f) f() end, wait = noop },
        Funnel = { map = function() return {} end, add = noop, wallRect = function() return { 0, 0, 0, 0 } end, evaluate = function() return { unreachable = 0 } end,
            plan = function(_, spots) return { spots[1] }, { entries = 2, length = 1 }, { entries = 1, length = 2 } end },
        Game = { invoke = function(_, along, gx, gz) table.insert(asked, gz) return accepts(gz), 0 end } }
    local autoWalls = run(cut("src/stadium.lua", "local function autoWalls()", "-- True while initial defenses") .. "return autoWalls", g)
    for _ = 1, 10 do autoWalls() end
    return asked
end
case("stadium: a refused funnel wall is planned again on another spot", function()
    local asked = table.concat(funnel(function(gz) return gz == 2 end), " ")
    assert(asked == "1 2", "spots tried: " .. asked)
end)
case("stadium: a server that refuses every wall is asked once per spot (guard)", function()
    assert(#funnel(function() return false end) <= 3)
end)

-- Info tab ----------------------------------------------------------------------------------------------
case("takedowns: this unit only, and finished rounds stay counted over a seamless replay", function()
    local n, fire, now = val(10), nil, 0
    local fin = val(false) fin.Changed = { Connect = function(_, fn) fire = fn return {} end }
    local function unit(uuid, v) return folder({ _stats = folder({ uuid = val(uuid), takedown_count = v }) }) end
    local Core, Game = core(), {}
    local data = { WaitForChild = function() return fin end }
    run(cut("src/game.lua", "function Game.endless(r)", "function Game.remote(name)"), { Game = Game, Hub = { mode = "match", Core = Core, connections = {} }, task = { spawn = function(f) f() end }, os = { clock = function() now += 5 return now end },
        workspace = { WaitForChild = function() return data end, FindFirstChild = function() return { GetChildren = function() return { unit("a", n), unit("b", val(500)) } end } end } })
    assert(Game.takedowns("a") == 10 and Game.takedowns(nil) == 0)
    n.Value = 30 Core.emit("game_finished", {})
    assert(Game.takedowns("a") == 30, "the finished round's units still stand: counted once")
    n.Value = 4 fire(false)
    assert(Game.takedowns("a") == 34, "next round: " .. Game.takedowns("a"))
end)

-- Summer Hunt summary -----------------------------------------------------------------------------------
case("watchdog: the Hunt summary counts this account's rounds only", function()
    local files, io = disk()
    local function globals(user, extra)
        local g = table.clone(io)
        g.LP, g.HttpService, g.game = { Name = user, FindFirstChild = noop }, json, { GetService = function() return { LocalPlayer = { Name = user } } end }
        for k, v in extra or {} do g[k] = v end
        return g
    end
    local function round(user, pearls) -- the real run logger of src/summer.lua
        local Core = core()
        run(cut("src/summer.lua", "    table.insert(Hub.connections, { Disconnect = Core.on(\"game_finished\", function(result)", "\nend\n\nfunction Summer.pilot("), globals(user, {
            Core = Core, Hub = { connections = {} }, pilotOn = function() return true end, hotbarRecord = function() return {} end, run = { cards = {}, debuffs = 0 },
            Summer = { weather = function() return "clear" end }, Game = { loader = function() return { LevelData = { map = "m" } } end }, cfg = { tune = { L = 1 }, cardMode = "Easy" } }))
        Core.emit("game_finished", { victory = true, stats = { time_taken = 600 }, resource_reward = { SummerPearls = pearls } })
    end
    round("Alice", 100) round("Bob", 9000) round("Alice", 100)
    assert(files["Data/summer_runs.jsonl"], "the rounds were logged")
    local Watchdog = {}
    run(cut("src/watchdog.lua", "function Watchdog.summary(", "local function sendSummary("), globals("Alice", { Watchdog = Watchdog, Core = core() }))
    local text = Watchdog.summary(24)
    assert(text:find("2 rounds", 1, true) and text:find(" 200 Summer Pearls", 1, true), text)
end)

-- Seamless replay (the hub stays loaded, the round starts over) -----------------------------------------
case("game: after Auto Sell the next round sells again and Auto Play is not held", function()
    for _, order in { "wave first", "flag first" } do
        for _, rule in { { enable = true, wave = 15, last = false, types = {} }, { enable = true, wave = 0, last = true, types = {} } } do
            local wave, last, sold, Gameplay = val(0), val(false), 0, {}
            local off = { enable = false, wave = 0, types = {} }
            local check = run(cut("src/gameplay.lua", "local function applies(opt)", "-- Auto Modifier: show_roguelike_options") .. "return check", {
                Gameplay = Gameplay, Hub = {}, cfg = { sell = rule, sell_farm = off, leave = off }, waveVal = wave, lastVal = last, alive = function() return true end, stageNow = noop, defs = {}, LP = {}, Core = core(),
                workspace = { _UNITS = { GetChildren = function() if wave.Value > 5 then sold += 1 end return {} end } }, Game = {} })
            local function round() for w = 1, 15 do wave.Value = w check() end last.Value = true check() end
            round()
            assert(Gameplay.done.sell and sold == 1, "round 1 sells once")
            for _, step in order == "wave first" and { wave, last } or { last, wave } do step.Value = step == wave and 0 or false check() end
            assert(not Gameplay.done.sell, "round 2 starts with Auto Play held: units sold")
            sold = 0
            round()
            assert(sold == 1, "round 2 sold " .. sold .. " times")
        end
    end
end)
case("auto play: the stats line covers one match, not every round since the hub loaded", function()
    local files, io = disk()
    local now, fire, counts = 100, nil, { placed = 0, refused_pos = 0, refused_silent = 0, upgrades = 0, learned_cap = 0 }
    local ev = { OnClientEvent = { Connect = function(_, fn) fire = fn return {} end } }
    local chain = { WaitForChild = function(self, n) return n == "game_finished" and ev or self end }
    local g = table.clone(io)
    for k, v in { Hub = { connections = {} }, game = { ReplicatedStorage = chain }, cfg = { enable = true }, counts = counts, LP = { Name = "Someone" }, HttpService = json, stageKey = noop, mapKey = noop, workspace = { _wave_num = val(15) },
        t0 = 0, trailSeen = 5, trailOff = 1, trail = {}, Core = core(), os = setmetatable({ clock = function() return now end }, { __index = os }) } do g[k] = v end
    run(cut("src/autoplay.lua", "-- One stats line per match", "if cfg.enable then AutoPlay.start() end"), g)
    counts.placed = 10 fire({ victory = true })
    now = 160 counts.placed += 7 fire({ victory = true })
    local lines = files["Data/autoplay_runs_" .. os.date("%Y-%m") .. ".log"]:split("\n")
    local second = serde.decode("json", lines[2])
    assert(second.counts.placed == 7 and second.seconds == 60, ("round 2 logged %d placed, %d s"):format(second.counts.placed, second.seconds))
end)

-- Joiner ------------------------------------------------------------------------------------------------
case("joiner: Act = Infinite joins the selected world's Infinite, also with Join Highest on", function()
    local w = { world = "Shibuya District", act = "Infinite", highest = true, hard = true }
    local modes = {}
    run(cut("src/joiner.lua", "function modes.world()", "-- No pad: the game's own start button"), { modes = modes, cfg = { world = w }, Joiner = { folder = noop },
        Worlds = { shibuya = { infinite = { id = "shibuya_infinite" } } }, Levels = { shibuya_infinite = { infinite = true }, shibuya_level_6 = {}, shibuya_level_2 = {} },
        kinds = { story = { ["Shibuya District"] = "shibuya" } }, highest = function() return "shibuya_level_6" end, levelOf = function() return "shibuya_level_2" end,
        unlocked = function(id) return id ~= nil end, hardUnlocked = function() return true end })
    local p = modes.world()
    assert(p.level == "shibuya_infinite" and p.diff == "Hard", "joined " .. p.level)
    w.act = "Act 2"
    assert(modes.world().level == "shibuya_level_6", "Join Highest still replaces a numbered act")
    w.highest = false
    assert(modes.world().level == "shibuya_level_2", "the picked act")
end)

case("match: Lose at Wave votes once per round, on Infinite only and never in the hub's own farms", function()
    local function votes(stage, on, farm)
        local n, tick, wave = 0, 0, val(38)
        run(cut("src/match.lua", "task.spawn(function()\n    local data = workspace:WaitForChild(\"_DATA\", 30)\n    local started", "return Match"), {
            cfg = { lose_at = on, lose_at_wave = 40, vote_lose = false, lose_hp = 30, lose_wave = 1 }, Core = core(), stageNow = function() return stage end, baseHp = noop,
            forfeits = function() return farm end, call = function(name, yes) assert(name == "vote_lose_game" and yes == true and wave.Value >= 40, "vote at wave " .. wave.Value) n += 1 end,
            workspace = { _wave_num = wave, WaitForChild = function() return { WaitForChild = function(_, k) return val(k == "GameStarted") end } end },
            os = { clock = function() return tick end }, alive = function() return tick < 200 end,
            task = { spawn = function(fn) fn() end, wait = function() tick += 1 wave.Value = tick < 100 and (tick < 20 and 39 or tick < 25 and 40 or 1) or (tick < 150 and 39 or tick < 155 and 41 or 1) end } })
        return n
    end
    assert(votes("Infinite", true, false) == 2, "two rounds, votes: " .. votes("Infinite", true, false))
    assert(votes("Infinite", false, false) == 0, "off")
    assert(votes("Raid", true, false) == 0, "a stage that can be won")
    assert(votes("Infinite", true, true) == 0, "Takedown Farm")
end)

-- Review of 2026-12-29 --------------------------------------------------------------------------------------
case("joiner: a mode with something to join leaves the Stadium lobby, one without stays", function()
    local calls, now, plan, saved = {}, 1000, { level = "x" }, nil
    local modes = { raid = function() if plan then return plan end return nil, "no tries left" end }
    local arena, blocked, teams = true, nil, 0
    local Core = core()
    local cfg = { team = {}, raid = {} }
    function Core.save_config() saved = table.clone(cfg) end
    local try = run(cut("src/joiner.lua", "local function leaveArena(", "    if Hub.Cycle then pcall(Hub.Cycle.mark, mode) end -- Cycle Farmer: this match") .. "return 'main' end\nreturn try", {
        Core = Core, cfg = cfg, modes = modes, os = { time = function() return now end }, task = { wait = function() error("teleport") end }, workspace = { GetServerTimeNow = function() return now end },
        Hub = { Summer = { join = function() return true end }, Stadium = { blocked = function() return blocked end, join = function() return true end } },
        equipTeam = function() teams += 1 end, Game = { loader = function() return { IsArenaLobby = arena } end, invoke = function(n, a) table.insert(calls, n .. " " .. tostring(a)) end } })
    Core.config.summer, Core.config.stadium = { enable = true }, { on = true, mode = "Host Survival" }
    local function leaves(mode) -- the teleport ends the script in the wait: only what was saved before it is left
        local ok, err = pcall(try, mode)
        assert(not ok and tostring(err):find("teleport"), "no way out")
        table.clear(cfg)
        for k, v in saved do cfg[k] = v end
    end
    leaves("raid")
    assert(calls[1] == "arena_lobby_leave public", "leaves")
    assert(try("raid") == "skip" and #calls == 1, "not again within a minute")
    now += 100 plan = nil
    assert(try("raid") == "skip" and #calls == 1, "nothing to join: stays")
    leaves("summer")
    assert(#calls == 2, "the Hunt looks once")
    now += 100
    assert(try("summer") == "skip" and #calls == 2, "and not twice in an hour")
    blocked = "no Host Keys left"
    local result, why = try("stadium")
    assert(result == "skip" and why == blocked and teams == 0, "blocked Stadium lets the lower modes run and loads no team")
    arena, plan = false, { level = "x" }
    assert(try("raid") == "main" and #calls == 2, "main lobby: joins as before")
end)
case("stadium: blocked without Host Keys or a usable group, never while the profile loads", function()
    local cfg, keys, pd, names, Stadium = { mode = "Host Survival" }, 0, {}, {}, {}
    Stadium.group = function() return cfg.mode == "Group Survival" end
    run(cut("src/stadium.lua", "function Stadium.blocked()", "-- Entering is a mode of the Joiner tab"), { Stadium = Stadium, Hub = {}, cfg = cfg, groupNames = function() return names end,
        hostKeys = function() return keys end, Game = { profile = function() return pd end }, LP = { Name = "Alice" }, say = noop })
    assert(Stadium.blocked()) keys = 1 assert(not Stadium.blocked()) keys, pd = 0, nil assert(not Stadium.blocked())
    cfg.mode = "Climb" assert(not Stadium.blocked())
    cfg.mode = "Group Survival" assert(Stadium.blocked()) names = { "bob", "carl" } assert(Stadium.blocked()) names = { "alice", "bob" } assert(not Stadium.blocked())
end)
case("match: a won Daily Challenge goes to the lobby, a lost one is replayed", function()
    local id = "__DAILY_CHALLENGE"
    local chain = run(cut("src/match.lua", "local function build_chain(victory)", "function Match.finish_chain") .. "return build_chain", {
        Hub = {}, Core = core(), cfg = { replay = true }, can_replay = function() return true end, can_next = noop, next_tower_floor = noop, Game = { loader = function() return { LevelData = { id = id } } end } })
    assert(chain(true)[1][1] == "teleport_back_to_lobby")
    assert(chain(false)[1][2] == "replay")
    id = "x" assert(chain(true)[1][2] == "replay")
end)
case("auto play: farm upgrades stop when they cannot pay back, except on stages with no known end", function()
    local waves = { act = { waves = { a = 1, b = 1, c = 1 } }, copy = { template = "act" }, portal = { template = "act", infinite = true }, survival = { waves = {}, wave_generator = noop } }
    local wave = val(1)
    local wavesOf, set, pays = run(cut("src/autoplay.lua", "local function farmAt(def, level)", "-- Who gets the money: the team first") .. "return wavesOf, function(n) totalWaves = n end, paysBack", {
        Game = { data = function() return waves end, upgradeScale = function() return 1 end }, workspace = { _wave_num = wave } })
    assert(wavesOf({ waves = "act" }) == 3 and wavesOf({ waves = "copy" }) == 3 and wavesOf({ waves = 7 }) == 7, "counts")
    assert(not wavesOf({ waves = "portal" }) and not wavesOf({ waves = "survival" }) and not wavesOf({ waves = "gone" }) and not wavesOf(nil), "no known end")
    local def, stat = { farm_amount = 100, upgrade = { { cost = 500, farm_amount = 200 } } }, val(100)
    local u = { _stats = { FindFirstChild = function() return stat end } }
    set(15) wave.Value = 10 assert(pays(u, def, 0), "5 waves left, 5 needed")
    wave.Value = 11 assert(not pays(u, def, 0), "too late")
    stat.Value = 200 assert(pays(u, def, 0), "a trait that doubles the income pays sooner")
    stat.Value = 100 set(nil) assert(pays(u, def, 0), "infinite")
end)
case("auto play: a learned cap does not outlive its round", function()
    local caps, started, fire = { erwin = 0 }, val(true), nil
    started.Changed = { Connect = function(_, fn) fire = fn end }
    local names = { learnedCap = caps, started = started, START_HOLD = 2, level = {}, Game = { loader = function() return {} end } }
    for _, n in { "clearTerrainCache", "currentLayoutSeed", "wavesOf" } do names[n] = noop end
    names.Sac = {}
    run("local wasStarted = true\nlocal holdUntil = 0\n" .. cut("src/autoplay.lua", "        local function arm()", "        while live() do"), names)
    fire() assert(caps.erwin == 0, "same round")
    started.Value = false fire() started.Value = true fire()
    assert(caps.erwin == nil, "still capped after the replay")
end)

case("cycle: an Infinite run counts, a lost Story match does not, and nothing counts once the step is done", function()
    local Core = core({ cycle = { enable = true, joined = true, steps = { { mode = "Story", wins = 2 }, { mode = "Stadium", wins = 1 } } } })
    cycle(Core, "match")
    Core.emit("run_finished", { victory = false, stage = "Story" })
    assert(Core.config.cycle.wins == 0)
    Core.emit("run_finished", { victory = false, stage = "Infinite" }) Core.emit("run_finished", { victory = false, stage = "Infinite" })
    assert(Core.config.cycle.i == 2 and Core.config.cycle.leave, "step done")
    Core.emit("run_finished", { victory = true, stage = "Dungeon Run" })
    assert(Core.config.cycle.i == 2 and Core.config.cycle.wins == 0, "a further room is not the next step's win")
end)
case("game: Auto Leave stands back when Lose at Wave ends the match at that wave", function()
    for _, c in { { 40, 40, 0 }, { 40, 30, 1 }, { nil, 40, 1 } } do
        local calls, off, live = 0, { enable = false, wave = 0, types = {} }, true
        local check = run(cut("src/gameplay.lua", "local function applies(opt)", "-- Auto Modifier: show_roguelike_options") .. "return check", {
            Gameplay = {}, Hub = { Match = { losesAt = function() return c[1] end } }, cfg = { sell = off, sell_farm = off, leave = { enable = true, wave = c[2] } }, waveVal = val(40), lastVal = val(false), Core = core(),
            alive = function() return live end, stageNow = noop, defs = {}, LP = {}, workspace = {}, task = { spawn = function(f) f() end, wait = function() live = false end }, Game = { invoke = function() calls += 1 end } })
        check()
        assert(calls == c[3], ("lose %s leave %d: %d calls"):format(tostring(c[1]), c[2], calls))
    end
end)
case("macro: a stage's own macro first, then Select Macro, never a missing file or a hub farm", function()
    local files, pilot, Macro = { ["M/own.json"] = true, ["M/any.json"] = true }, false, { load = function() return { "step" } end }
    local cfg = { file = "any", stage = { Story = { Namek = "own" } } }
    run(cut("src/macro.lua", "local checked = {}", "function Macro.start()"), { Macro = Macro, cfg = cfg, Core = { paths = { macro = "M" } }, isfile = function(p) return files[p] end,
        stageOf = function(ld) return "Story", ld end, Hub = { Summer = { piloting = function() return pilot end } } })
    assert(Macro.resolve("Namek") == "own" and Macro.resolve("Shibuya") == "any")
    pilot = true assert(Macro.resolve("Shibuya") == nil and Macro.resolve("Namek") == "own") pilot = false
    files["M/own.json"] = nil assert(Macro.resolve("Namek") == "any") files["M/any.json"] = nil assert(Macro.resolve("Namek") == nil)
end)
case("match: a match restarted by hand during the finish delay is not left", function()
    for _, restart in { false, true } do
        local fire, calls, gf, delayed = nil, {}, val(true), nil
        gf.Changed = { Connect = function() return { Disconnect = noop } end }
        local s2c = { WaitForChild = function() return { OnClientEvent = { Connect = function(_, fn) fire = fn return {} end } } end }
        run(cut("src/match.lua", "table.insert(Hub.connections, s2c:WaitForChild(\"game_finished\")", "-- Auto Skip: the game's own setting"), {
            s2c = s2c, Hub = { connections = {} }, Core = core(), cfg = { finish_delay = 3 }, Match = { finish_chain = function() return { { "replay" }, { "lobby" } } end }, alive = function() return true end,
            call = function(n) table.insert(calls, n) end, workspace = folder({ _DATA = folder({ GameFinished = gf }) }), task = { delay = function(_, f) delayed = f end, wait = noop } })
        fire({ victory = true })
        if restart then gf.Value = false end
        delayed()
        assert(#calls == (restart and 0 or 2), #calls .. " calls")
    end
end)
case("webhook: a cut letter is trimmed, a rate limit is retried, a wrong URL is not", function()
    local codes, sent, body = { 429, 204 }, 0, nil
    local Webhook = {}
    run(cut("src/webhook.lua", "function Webhook.send(payload)", "-- Ping the configured Discord id"), { Webhook = Webhook, valid = function() return true end, cfg = {}, task = { wait = noop }, HttpService = json,
        request = function(r) sent += 1 body = r.Body return { StatusCode = codes[sent] } end })
    assert(Webhook.send({ a = { ("caf\u{e9}"):sub(1, 4) } }) and sent == 2 and body:find('"caf"', 1, true), tostring(body))
    codes, sent = { 404, 204 }, 0
    assert(not Webhook.send({}) and sent == 1)
end)

local failed = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then failed += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n        " .. tostring(err):split("\n")[1]))
end
print(("%d cases, %d failed"):format(#cases, failed))
if failed > 0 then process.exit(1) end

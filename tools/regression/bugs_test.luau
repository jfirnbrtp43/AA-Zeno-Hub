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
    local handlers, c = {}, { config = config or {}, saves = 0, log = noop, paths = { data = "Data" } }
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
    local Hub = { Core = Core, mode = mode, connections = {}, UI = UI, Joiner = { mode_names = { "Story", "Summer Hunt", "Stadium" }, mode_keys = { Story = "story", ["Summer Hunt"] = "summer", Stadium = "stadium" } } }
    Hub.Cycle = run(read("src/cycle.lua"), { getgenv = function() return { ZenoHub = Hub } end, task = { spawn = noop, wait = noop } }, Hub)
    return Hub
end
for name, key in { ["Summer Hunt"] = "summer", Stadium = "stadium" } do
    case("cycle: a " .. name .. " win counts toward its step", function()
        local Core = core({ cycle = { enable = true, steps = { { mode = name, wins = 1 }, { mode = "Story", wins = 1 } } }, summer = { enable = true }, stadium = { on = true, mode = "Climb" } })
        local lobby = cycle(Core, "lobby")
        lobby.Summer, lobby.Stadium = { join = function() return true end }, { join = function() return true end }
        local try = run(cut("src/joiner.lua", "local function try(mode)", "    local ok, plan, why = pcall(modes[mode])") .. "end\nreturn try",
            { Hub = lobby, Core = Core, cfg = { team = {} }, equipTeam = noop })
        assert(try(key) == true, "the join went out")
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
    local cfg = { special = { enable = true, units = {} }, summon = { done = {} } }
    local state = { alive = true, cfg = cfg }
    run(cut("src/lobby.lua", "local function targetLoop(", "local function runTargets(") .. "targetLoop('special', { rukia = true }, 'rotation1')", {
        BANNER = { special = "EventClover" }, Core = core(), alive = function() return state.alive end, cfg = cfg, noResult = {}, retryAt = {}, report = noop, deselect = noop,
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
case("info: a teammate's copy of the unit does not add takedowns", function()
    local me, other = {}, {}
    local function unit(owner, n) return folder({ _stats = folder({ id = val("aqua"), player = val(owner), takedown_count = val(n) }) }) end
    local count = run(cut("src/info.lua", "local function matchTakedowns(id)", "-- ---- Stat tile builder") .. "return matchTakedowns",
        { LP = me, workspace = folder({ _UNITS = folder({ a = unit(me, 10), b = unit(other, 500) }) }) })("aqua")
    assert(count == 10, "counted " .. count .. ", mine are 10")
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
            Summer = { weather = function() return "clear" end }, Game = { loader = function() return { LevelData = { map = "m" } } end }, cfg = { tune = { L = 1 }, needVegito = {}, losses = {}, cardMode = "Easy" } }))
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
                Gameplay = Gameplay, cfg = { sell = rule, sell_farm = off, leave = off }, waveVal = wave, lastVal = last, alive = function() return true end, stageNow = noop, defs = {}, LP = {}, Core = core(),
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
    for k, v in { Hub = { connections = {} }, game = { ReplicatedStorage = chain }, cfg = { enable = true }, counts = counts, HttpService = json, stageKey = noop, mapKey = noop, workspace = { _wave_num = val(15) },
        t0 = 0, trailSeen = 5, trailOff = 1, trail = {}, Core = core(), os = setmetatable({ clock = function() return now end }, { __index = os }) } do g[k] = v end
    run(cut("src/autoplay.lua", "-- One stats line per match", "if cfg.enable then AutoPlay.start() end"), g)
    counts.placed = 10 fire({ victory = true })
    now = 160 counts.placed += 7 fire({ victory = true })
    local lines = files["Data/autoplay_runs.log"]:split("\n")
    local second = serde.decode("json", lines[2])
    assert(second.counts.placed == 7 and second.seconds == 60, ("round 2 logged %d placed, %d s"):format(second.counts.placed, second.seconds))
end)

local failed = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then failed += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n        " .. tostring(err):split("\n")[1]))
end
print(("%d cases, %d failed"):format(#cases, failed))
if failed > 0 then process.exit(1) end

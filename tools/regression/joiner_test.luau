-- Lobby modules (joiner, cycle, party, lobby, relics), review of 2026-12-30: lune run tools/regression/joiner_test
-- The joiner cases run the whole src/joiner.lua in a fake lobby; its loop is a coroutine, and a teleport is simply never resuming it.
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
local function folder(kids)
    local o = table.clone(kids)
    o.FindFirstChild = function(_, n) return kids[n] end
    o.GetChildren = function() local t = {} for _, k in kids do if type(k) == "table" then table.insert(t, k) end end return t end
    return o
end
local function pad(name, more)
    local kids = { Owner = val(nil), Level = val(""), Teleporting = val(false), Timer = val(60), Players = folder({}), PortalReady = val(false) }
    for k, v in more or {} do kids[k] = val(v) end
    local p = folder(kids)
    p.Name = name
    return p
end

local ME = { Name = "Alice" }
local Levels = {
    raid1 = { world = "r" }, portal1 = {}, art1 = { world = "a", name = "Art" },
}
local Worlds = {
    r = { name = "City", raid_world = true, levels = { ["1"] = { id = "raid1" } } },
    a = { name = "Art", _artifact_stage = true, levels = { ["1"] = { id = "art1" } } },
}

-- o: config, clock (shared, kept over reloads), invoke(name, ...), party, stage, profile, cycle
local function hub(o)
    local clock, calls, logs = o.clock or { t = 100000 }, {}, {}
    local config = o.config or {}
    local g = { saved = nil, clock = clock, calls = calls, logs = logs, config = config }
    local pads = {
        _RAID = folder({ Raid = folder({ pad("raidpad") }) }),
        _CHALLENGES = folder({ Challenges = folder({ pad("chalpad") }), DailyChallenge = folder({ pad("dailypad") }) }),
        _PORTALS = folder({ Lobbies = folder({ pad("portalpad") }) }),
    }
    g.portal = pads._PORTALS.Lobbies[1]
    local ws = folder(pads)
    ws.GetServerTimeNow = function() return clock.t end
    local profile = o.profile or { inventory = { unique_items = {} } }
    local ui = { Popups = folder({}), show_matchmaking_popup = function(_, p) p.OnMatchmaking() end }
    local loader = {
        LevelData = {}, IsArenaLobby = false,
        load_core_service = function() return { check_if_unlocked_level = function() return true end } end,
        load_client_service = function() return { session = { profile_data = profile }, notification_windows_ui = ui } end,
    }
    local env = {}
    local Hub = {
        mode = o.mode or "lobby", connections = {}, Party = o.party, Relics = o.relics,
        Core = {
            config = config, emit = noop, on = function() return noop end, keys = function() return {} end,
            log = function(...) local t = table.pack(...) for i = 1, t.n do t[i] = tostring(t[i]) end table.insert(logs, table.concat(t, " ")) end,
            save_config = function() g.saved = serde.encode("json", config) end,
        },
    }
    Hub.Game = {
        loader = function() return loader end, profile = function() return profile end, stage = function() return o.stage end,
        data = function(n) return n == "Levels" and Levels or n == "Worlds" and Worlds or n == "Items" and { p = { name = "Sky Portal" } } or {} end,
        worlds = function(kind) return kind == "raid" and { "r" } or {} end, artifact_worlds = function() return { "a" } end,
        invoke = function(name, ...)
            table.insert(calls, name)
            local r = o.invoke and o.invoke(name, ...)
            if r ~= nil then return r end
            if name == "get_daily_challenge" then return { current_level = { _override_random_seed = 77 } } end
            if name == "get_normal_challenge" then return { current_uuid = 5 } end
            return true
        end,
    }
    env.ZenoHub = Hub
    local loops = {}
    Hub.Cycle = { active = function() return nil end, mark = noop }
    g.env, g.Hub, g.globals = env, Hub, {
        getgenv = function() return env end, script = {}, workspace = ws, getconnections = function() return {} end,
        os = { clock = function() return clock.t end, time = function() return math.floor(clock.t) end, date = os.date },
        task = { wait = function(n) coroutine.yield(n or 0) end, spawn = function(f) table.insert(loops, coroutine.create(f)) end },
        game = { GetService = function() return { LocalPlayer = ME } end },
    }
    if o.cycle then Hub.Joiner = { mode_keys = { Raid = "raid", World = "world" } } Hub.Cycle = run(read("src/cycle.lua"), g.globals, Hub) end
    Hub.Joiner = run(read("src/joiner.lua"), g.globals, Hub)
    local co = loops[#loops]
    -- Runs to the end of the next pass (its 3 s nap); stop(n) = true cuts it off in a wait of n seconds: the teleport.
    function g.pass(stop)
        while true do
            local ok, n = coroutine.resume(co)
            assert(ok, n)
            if coroutine.status(co) == "dead" then return "dead" end
            if stop and stop(n) then return "teleport" end
            clock.t += n
            if n == 3 then return end
            assert(n ~= 30, "the pass failed: " .. (logs[#logs] or ""))
        end
    end
    function g.count(name) local c = 0 for _, x in calls do if x == name then c += 1 end end return c end
    function g.says(text) for _, l in logs do if l:find(text, 1, true) then return true end end return false end
    return g
end
local function again(g, o) o.config, o.clock = serde.decode("json", g.saved), g.clock return hub(o) end

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end

-- Daily / Challenge -------------------------------------------------------------------------------------
for name, o in { queue = { mm = true, wait = 120, calls = "request_matchmaking" }, pad = { mm = false, wait = 90, calls = "request_join_lobby" } } do
    case("daily: a crash or reload in the " .. name .. " does not use up the day", function()
        local g = hub({ config = { joiner = { daily = { enable = true, mm = o.mm, done = 11 } } } })
        g.pass(function(n) return n == o.wait end)
        assert(g.count(o.calls) == 1, "went in")
        g = again(g, {})
        g.pass(function(n) return n == o.wait end)
        assert(g.count(o.calls) == 1, "tried again after the reload")
        g = again(g, { mode = "match", stage = "Daily Challenge" }) -- the match loads
        g.pass()
        assert(g.config.joiner.daily.done == 77 and g.config.joiner.daily.pending == nil, "counts once the match is there")
        g = again(g, {}) -- won, lost or left: played for today
        g.pass()
        assert(g.count(o.calls) == 0 and g.Hub.Joiner.reasons["Daily Challenge"] == "done")
    end)
end
case("daily: another match does not confirm it, and a value saved before the update still counts", function()
    local config = { joiner = { daily = { enable = true, done = 11, pending = 77 }, challenge = { done = 5 } } }
    local g = hub({ mode = "match", stage = "Raid", config = config })
    g.pass()
    assert(config.joiner.daily.done == 11 and config.joiner.challenge.done == 5)
    g = hub({ config = { joiner = { daily = { enable = true, done = 77 } } } })
    g.pass()
    assert(g.count("request_join_lobby") == 0)
end)

-- What a try came to ------------------------------------------------------------------------------------
case("joiner: a start that brings nothing keeps its 60 s, says why and lets the next mode try", function()
    local g = hub({ config = { joiner = { raid = { enable = true, world = "City", level = "Level 1" }, daily = { enable = true }, order = { "Raid", "Daily Challenge" } } } })
    g.pass()
    assert(g.Hub.Joiner.reasons.Raid == "the match did not start", tostring(g.Hub.Joiner.reasons.Raid))
    assert(g.count("request_leave_lobby") == 1, "the pad is free again")
    assert(g.count("get_daily_challenge") == 0, "the lobby jobs are asked before the next mode")
    g.pass()
    assert(g.count("get_daily_challenge") == 1 and g.count("request_lock_level") == 1, "the raid waits, the daily goes")
end)
case("joiner: a refused stage keeps its own 60 s", function()
    local g = hub({ config = { joiner = { raid = { enable = true, world = "City", level = "Level 1" } } }, invoke = function(n) if n == "request_lock_level" then return false end end })
    g.pass() g.pass()
    assert(g.count("request_lock_level") == 1 and g.Hub.Joiner.reasons.Raid == "the stage was refused")
    g.clock.t += 60 g.pass()
    assert(g.count("request_lock_level") == 2)
end)
case("cycle: a step whose start never works is skipped", function()
    local g = hub({ cycle = true, config = { cycle = { enable = true, steps = { { mode = "Raid", wins = 1 }, { mode = "World", wins = 1 } } }, joiner = { raid = { world = "City", level = "Level 1" } } } })
    for _ = 1, 100 do g.pass() if g.config.cycle.i == 2 then break end end
    assert(g.config.cycle.i == 2, "still on step 1 after " .. g.count("request_start_game") .. " starts")
    assert(g.count("request_start_game") > 1, "not after the first one")
end)

-- Portals -----------------------------------------------------------------------------------------------
local function portals(tries) return { inventory = { unique_items = { { item_id = "p", uuid = "u", _unique_item_data = { _portal_tries = tries, _portal_max_tries = 3 } } } } } end
case("portal: one opened on its last try is started again when the first start fails", function()
    local profile, g = portals(2), nil
    g = hub({ profile = profile, config = { joiner = { portal = { enable = true, portals = { ["Sky Portal"] = true } } } }, invoke = function(n)
        if n == "use_portal" then
            profile.inventory.unique_items[1]._unique_item_data._portal_tries = 3
            g.portal.Owner.Value, g.portal.PortalReady.Value, g.portal.Level.Value = ME, true, "portal1"
        end
    end })
    g.pass()
    g.clock.t += 60 g.pass()
    assert(g.count("use_portal") == 1 and g.count("request_start_game") == 2, g.count("request_start_game") .. " starts")
    assert(g.Hub.Joiner.portal_left(), "the Hunt still waits for it")
end)
case("portal: a pad the Artifact stage opened is left, not started as a portal", function()
    local g = hub({ profile = portals(0), config = { joiner = { portal = { enable = true, portals = { ["Sky Portal"] = true } } } } })
    g.portal.Owner.Value, g.portal.PortalReady.Value, g.portal.Level.Value = ME, true, "art1"
    g.pass()
    assert(g.count("request_start_game") == 0 and g.count("request_leave_lobby") == 1)
    g.portal.Owner.Value = nil
    g = hub({ profile = portals(3), config = g.config }) -- nothing left to open: that pad is not ours to start
    g.portal.Owner.Value, g.portal.PortalReady.Value, g.portal.Level.Value = ME, true, "art1"
    g.pass()
    assert(g.count("request_start_game") == 0)
end)

-- Server calls ------------------------------------------------------------------------------------------
case("joiner: the challenge is asked every 30 s, and again when the half hour turns", function()
    local g = hub({ clock = { t = 180000 }, config = { joiner = { challenge = { enable = true, done = 5 } } } })
    g.pass() g.pass() g.pass()
    assert(g.count("get_normal_challenge") == 1, g.count("get_normal_challenge") .. " calls")
    g.clock.t += 30 g.pass()
    assert(g.count("get_normal_challenge") == 2, "after 30 s")
    g.clock.t = 181799 g.pass() -- one second before the turn; the pass ends 2 s after it
    local before = g.count("get_normal_challenge")
    g.pass()
    assert(g.count("get_normal_challenge") == before + 1, "a new half hour, a new challenge")
end)
case("joiner: after a try the daily is asked again", function()
    local g = hub({ clock = { t = 180000 }, config = { joiner = { daily = { enable = true } } }, invoke = function(n) if n == "request_join_lobby" then return false end end })
    g.pass()
    g.clock.t += 14 g.pass() -- its 15 s are over, the 30 s of the answer are not
    assert(g.count("get_daily_challenge") == 2)
end)

-- Teams -------------------------------------------------------------------------------------------------
case("team: a saved Takedown slot is not loaded over the farm's own team, and stays saved", function()
    local loaded, back, cfg = {}, {}, { team = { takedown = "3", raid = "2" } }
    local equip = run(cut("src/joiner.lua", "local function ownHotbar(", "-- High Cost and Idol") .. "return equipTeam0", {
        Hub = { Summer = { hotbarBack = function(mode) table.insert(back, mode) end } }, cfg = cfg, teamMatches = function(slot) return table.find(loaded, slot) ~= nil end, Core = { log = noop }, task = { wait = noop },
        pcall = pcall, Game = { invoke = function(_, slot) table.insert(loaded, slot) end } })
    equip("takedown") equip("raid")
    assert(#loaded == 1 and loaded[1] == "2" and cfg.team.takedown == "3")
    equip("legend")
    assert(table.concat(back, " ") == "takedown legend", "a mode without a team asks for the own hotbar, one with a team does not")
end)

-- Party -------------------------------------------------------------------------------------------------
local function party(cfg, players) -- the real src/party.lua; Bob is the friend
    local clock, waited = { t = 0 }, 0
    local Players = { LocalPlayer = ME, GetPlayers = function() return players end }
    ME.GetAttribute = noop
    local Hub = { mode = "match", connections = {}, Core = { config = { party = cfg }, log = noop, save_config = noop } }
    local env = { ZenoHub = Hub }
    local P = run(read("src/party.lua"), { getgenv = function() return env end, game = { GetService = function() return Players end }, os = { clock = function() return clock.t end }, workspace = {},
        task = { spawn = noop, wait = function(n) clock.t += n waited += n if clock.t >= 7 and clock.t - n < 7 then table.insert(players, { Name = "Bob", DisplayName = "Bob" }) end end } }, Hub)
    return P, function() return waited end
end
case("party: the host waits for a listed player who is still loading, and only then", function()
    local P, waited = party({ host = true, list = { "bob" } }, { ME })
    P.arrive()
    assert(waited() >= 7 and waited() <= 8, waited() .. " s")
    P, waited = party({ host = true, list = { "carl" } }, { ME })
    P.arrive()
    assert(waited() == 40, waited() .. " s")
    for _, cfg in { { host = false, list = { "carl" } }, { host = true, list = {} } } do
        P, waited = party(cfg, { ME })
        P.arrive()
        assert(waited() == 0)
    end
end)
case("party: a normal pad is taken after that wait, and not once Pause was pressed", function()
    local g, paused
    local function start()
        g = hub({ config = { joiner = { raid = { enable = true, world = "City", level = "Level 1" } } }, party = { following = noop, wait_for_party = noop,
            arrive = function() assert(g.count("request_join_lobby") == 0, "before the pad") table.insert(g.calls, "arrive") g.config.joiner.paused = paused end } })
        g.pass()
    end
    start()
    assert(g.count("arrive") == 1 and g.count("request_join_lobby") == 1)
    paused = true start()
    assert(g.count("arrive") == 1 and g.count("request_join_lobby") == 0)
end)
case("server: nothing is sent from the Stadium lobby and the joiners do not wait there", function()
    local calls, arena, logs = {}, true, 0
    local step, pending = run("local srvPending, srvTried, srvFails, srvLast = 'server check', -99, 0, ''\n" .. cut("src/party.lua", "local srvOwn = 0", "-- Lobby.hold (src/lobby.lua)") .. "return serverStep, function() return srvPending end", {
        cfg = { server_join = true, server_id = "AB-CD" }, os = { clock = function() return 100 end }, Core = { log = function() logs += 1 end, save_config = noop },
        Game = { loader = function() return { IsArenaLobby = arena } end, invoke = function(n) table.insert(calls, n) return n == "hub_get_state" and { current = { type = "Public" } } or true end } })
    step() step()
    assert(#calls == 1 and logs == 1 and pending() == nil, table.concat(calls, ","))
    arena = false step()
    assert(calls[3] == "hub_join_id" and pending(), "the main lobby goes there as before")
end)

-- Lobby: summons ----------------------------------------------------------------------------------------
case("summon: three empty pulls in a row give a rotation up, also over reloads", function()
    local cfg = { special = { enable = true, units = {} }, summon = { done = {}, empty = {} } }
    local function visit(rotation, result)
        cfg = serde.decode("json", serde.encode("json", cfg))
        run(cut("src/lobby.lua", "local function targetLoop(", "local function runTargets(") .. "targetLoop('special', { rukia = true }, ...)", {
            BANNER = { special = "EventClover" }, Core = { log = noop, keys = function() return {} end, save_config = noop }, alive = function() return true end, cfg = cfg, retryAt = {}, report = noop, deselect = noop,
            plans = { special = function() return "gems" end }, pull = function() return result or {} end, os = os }, rotation)
        return cfg.summon.done.EventClover
    end
    assert(not visit("a") and not visit("a") and visit("a") == "a", "given up at the third")
    assert(visit("b") == "a" and visit("b") == "a", "a new rotation starts at zero")
    assert(visit("b", { { unit_id = "rukia" } }) == "b" and cfg.summon.empty.EventClover == nil, "a result clears it")
end)
case("summon: the event banner rests after an empty pull and an ended one is left alone", function()
    local clock, pulls, banner = 0, 0, { active = true, item_cost = { item_id = "coin", amount = 1 } }
    local event = run(cut("src/lobby.lua", "local function runEvent()", "local function summon()") .. "return runEvent", {
        cfg = { event = { enable = true, banner = "x" } }, Banners = { x = banner }, retryAt = {}, os = { clock = function() return clock end }, alive = function() return true end,
        count = function() return 5 end, pull = function() pulls += 1 return {} end, report = noop, Core = { log = noop } })
    event() clock += 5 event()
    assert(pulls == 1, pulls .. " pulls")
    clock += 60 event()
    assert(pulls == 2)
    banner.active = false clock += 100 event()
    assert(pulls == 2)
end)
-- openStar, pull and the claim job cut from the file, as coroutines on one clock
local function lobbyJobs(globals)
    local clock = { t = 1000 }
    local signal = { Connect = function() return { Disconnect = function() clock.cut = true end } end }
    local g = {
        cfg = { stars = { enable = true } }, alive = function() return true end, Core = { log = noop }, notify = noop, call = noop, s2c = { show_unit_and_item_rewards = { OnClientEvent = signal } },
        os = { clock = function() return clock.t end }, task = { wait = function(n) coroutine.yield(n) end }, Items = {},
    }
    for k, v in globals do g[k] = v end
    local star, pull, claims, unit = run("local claim = claimJob\n" .. cut("src/lobby.lua", "local opening, ", "local function stars()") .. "local got = {}\n" .. cut("src/lobby.lua", "local COOLDOWN", "-- \"Rare 6")
        .. cut("src/lobby.lua", "local function claimApart()", "local function targetLoop(") .. "return openStar, pull, claimApart, function(u) table.insert(got, u) end", g)
    return star, pull, claims, unit, clock
end
case("stars: an error while opening one does not block the summons", function()
    local star, pull, _, unit, clock = lobbyJobs({ count = function() error("no session") end, Game = { invoke = noop } })
    local a = coroutine.create(star)
    local ok, err = coroutine.resume(a, "capsule")
    assert(not ok and tostring(err):find("no session") and clock.cut, "the error is still raised and the listener is gone")
    local b = coroutine.create(pull)
    assert(coroutine.resume(b, "banner", "gems"))
    unit("x")
    local t0 = clock.t
    while coroutine.status(b) ~= "dead" do local _, n = coroutine.resume(b) if type(n) == "number" then clock.t += n end end
    assert(clock.t - t0 < 5, "waited " .. clock.t - t0)
end)
case("sell: a unit claimed next to a pull is never in the pull's list", function()
    local claiming, unit = 0, nil
    local _, pull, claims, add, clock = lobbyJobs({ claimJob = function() claiming += 1 coroutine.yield(1) unit("claimed") end, Game = { invoke = noop } })
    unit = add
    local c, p = coroutine.create(claims), coroutine.create(pull)
    coroutine.resume(c)
    coroutine.resume(p, "banner", "gems") -- waits: a claim is running
    coroutine.resume(c)
    assert(coroutine.status(c) == "dead")
    coroutine.resume(p)
    local c2 = coroutine.create(claims)
    coroutine.resume(c2)
    assert(claiming == 1, "a claim waits for the pull")
    add("pulled")
    local res
    while coroutine.status(p) ~= "dead" do local _, r = coroutine.resume(p) if type(r) == "table" then res = r else clock.t += r end end
    add("late")
    assert(#res == 1 and res[1] == "pulled", table.concat(res, ","))
    coroutine.resume(c2)
    assert(claiming == 2)
end)

-- Relics ------------------------------------------------------------------------------------------------
case("relics: the run log is read once, and not before the farm or the report needs it", function()
    local reads = 0
    local history = run(cut("src/relics.lua", "local learned\n", "local function yieldOf(") .. "return history", {
        Hub = { mode = "lobby", RunLog = { file = "runs" } }, isfile = function() return true end, readfile = function() reads += 1 return "" end, pcall = pcall, cfg = {} })
    assert(reads == 0)
    history() history()
    assert(reads == 1)
end)

-- Matchmaking popup (game change of 2026-12-31) ----------------------------------------------------------
-- where: path of the Yes button under ButtonHolder ("slot", "flat" or nil = missing)
local function popup(where)
    local yes = { Name = "Yes", Activated = {} }
    local sent, w = {}, nil
    w = { Captcha = { Text = "435246" }, TypeBox = { Text = "" }, Destroy = function() w = nil end, ButtonHolder = {
        FindFirstChild = function(_, _, deep) return (where == "flat" or (where == "slot" and deep)) and yes or nil end } }
    local params
    local ui = { Popups = { FindFirstChild = function() return w end } }
    function ui.show_matchmaking_popup(self, p)
        if self.HAS_MATCHMAKING_PROMPT then return end
        self.HAS_MATCHMAKING_PROMPT, params = true, p
    end
    local press = { Fire = function() if w.TypeBox.Text == w.Captcha.Text then params.OnMatchmaking() end end }
    local join = run("local Joiner = {}\n" .. cut("src/joiner.lua", "function Joiner.matchmake(id)", "-- The loop asks every 3 s") .. "return Joiner.matchmake", {
        cfg = {}, script = {}, pcall = pcall, os = { time = os.time }, task = { wait = noop, spawn = function(f, ...) f(...) end },
        getconnections = function(sig) assert(sig == yes.Activated) return { press } end,
        Core = { log = noop, save_config = noop },
        Game = { loader = function() return { load_client_service = function() return { notification_windows_ui = ui } end } end,
            invoke = function(...) table.insert(sent, { ... }) end },
    })
    return join, sent, ui
end
case("matchmaking: Yes is pressed inside the slot frame and where it used to be", function()
    for _, where in { "slot", "flat" } do
        local join, sent = popup(where)
        assert(join("art1") == true, where)
        assert(#sent == 1 and sent[1][1] == "request_matchmaking" and sent[1][2] == "art1")
    end
end)
case("matchmaking: a failed popup does not block the next one", function()
    local join, sent, ui = popup(nil)
    assert(join("art1") == false)
    assert(ui.HAS_MATCHMAKING_PROMPT == false and sent[1][1] == "leave_matchmaking")
end)

-- Find Match on the results screen (user, 2027-01-01) ----------------------------------------------------
local function ended(joiner, id, more)
    Levels.raid1._MATCHMAKING, Levels.raid1._raid_daily_tries = { max_players = 4 }, nil
    Levels.art1._MATCHMAKING = { max_players = 6 }
    for _, m in joiner do if type(m) == "table" and m.enable then m.world = "City" m.level = "Level 1" end end
    local g = hub({ mode = "match", config = { joiner = joiner, auto = more and more.auto }, invoke = more and more.invoke })
    local L = g.Hub.Game.loader()
    L.LevelData = { id = id, _gamemode = "x" }
    local rui = { _can_ingame_matchmake = function() return not (more and more.refused) end, _party_owner_deciding = function() return more and more.member and {} or nil end }
    L.load_client_service = function() return { session = { profile_data = more and more.profile or {} }, results_ui = rui } end
    if more and more.noProfile then g.Hub.Game.profile = function() return nil end end
    return g, rui
end
local RAID = function() return { enable = true, mm = true } end
case("find match: a stage its joiner still wants is queued again", function()
    local g = ended({ raid = RAID() }, "raid1")
    assert(g.Hub.Joiner.find_match(true) == "queue" and g.Hub.Joiner.find_match(false) == "queue")
    assert(ended({ artifact = { enable = true, mm = true } }, "art1").Hub.Joiner.find_match(true) == "queue")
end)
case("find match: matchmaking off, joiner off, paused or another stage leave the old choices", function()
    assert(ended({ raid = { enable = true, mm = false } }, "raid1").Hub.Joiner.find_match(true) == nil)
    assert(ended({ raid = { enable = false, mm = true } }, "raid1").Hub.Joiner.find_match(true) == nil)
    assert(ended({ raid = RAID(), paused = true }, "raid1").Hub.Joiner.find_match(true) == nil)
    assert(ended({ raid = RAID() }, "art1").Hub.Joiner.find_match(true) == nil)
end)
case("find match: the lobby when a higher mode may be ready, or the game offers no button", function()
    local order = { "Daily Challenge", "Raid" }
    assert(ended({ raid = RAID(), daily = { enable = true, done = 11 }, order = order }, "raid1").Hub.Joiner.find_match(true) == "lobby")
    assert(ended({ raid = RAID(), daily = { enable = true, done = 77, rest = 100001 }, order = order }, "raid1").Hub.Joiner.find_match(true) == "queue", "the daily is done")
    assert(ended({ raid = RAID(), daily = { enable = true, done = 11 }, order = { "Raid", "Daily Challenge" } }, "raid1").Hub.Joiner.find_match(true) == "queue", "a lower mode waits")
    assert(ended({ raid = RAID(), takedown = { enable = true }, order = { "Takedown Farm", "Raid" } }, "raid1").Hub.Joiner.find_match(true) == "lobby")
    assert(ended({ raid = RAID() }, "raid1", { refused = true }).Hub.Joiner.find_match(true) == "lobby")
    assert(ended({ raid = RAID() }, "raid1", { member = true }).Hub.Joiner.find_match(true) == "lobby")
end)
case("find match: the lobby remembers until when the daily and the challenge are done", function()
    local g = hub({ config = { joiner = { daily = { enable = true, done = 77 }, challenge = { enable = true, done = 5 } } } })
    g.pass()
    assert(g.config.joiner.daily.rest == 100800 and g.config.joiner.challenge.rest == 100800, tostring(g.config.joiner.daily.rest))
    g = hub({ config = { joiner = { daily = { enable = true, done = 11 } } } })
    g.pass(function(n) return n == 90 end)
    assert(g.config.joiner.daily.rest == nil, "a daily that is still open is not at rest")
end)
case("find match: a raid without tries left is not queued, this win included", function()
    local g = ended({ raid = RAID() }, "raid1", { noProfile = true, profile = { raid_tries = { levels = { raid1 = 2 } } } })
    Levels.raid1._raid_daily_tries = 3
    assert(g.Hub.Joiner.find_match(true) == nil and g.Hub.Joiner.find_match(false) == "queue")
    Levels.raid1._raid_daily_tries = nil
end)
case("find match: a lost daily only with Auto Replay on", function()
    local j = { daily = { enable = true, mm = true, done = 77 } }
    assert(ended(j, "__DAILY_CHALLENGE").Hub.Joiner.find_match(false) == nil)
    assert(ended(j, "__DAILY_CHALLENGE", { auto = { replay = true } }).Hub.Joiner.find_match(false) == "queue")
    assert(ended(j, "__DAILY_CHALLENGE", { auto = { replay = true } }).Hub.Joiner.find_match(true) == nil)
end)
case("find match: waits for the queue, leaves it when nobody comes, gives up at once when it never starts", function()
    for _, o in { { starts = true, least = 110, most = 131 }, { starts = false, least = 9, most = 15 } } do
        local g, rui
        g, rui = ended({ raid = RAID() }, "raid1", { invoke = function(n) if n == "request_matchmaking" then rui._in_matchmaking = o.starts end end })
        local co, waited, res = coroutine.create(g.Hub.Joiner.queue_again), 0, nil
        while coroutine.status(co) ~= "dead" do
            local ok, n = coroutine.resume(co)
            assert(ok, n)
            if coroutine.status(co) == "dead" then res = n else waited += n end
        end
        assert(res == false and waited >= o.least and waited <= o.most, tostring(waited))
        assert(g.count("request_matchmaking") == 1 and g.count("leave_matchmaking") == 1 and g.config.joiner.mmAt == nil)
    end
end)

local failed = 0
table.sort(cases, function(a, b) return a[1] < b[1] end)
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then failed += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n        " .. tostring(err):split("\n")[1]))
end
print(("%d cases, %d failed"):format(#cases, failed))
if failed > 0 then process.exit(1) end
print("joiner_test ok")

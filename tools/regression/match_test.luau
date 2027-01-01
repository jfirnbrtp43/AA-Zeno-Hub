-- Match modules (vote start, macro, abilities, phoenix), cut out of src/: lune run tools/regression/match_test
local fs, luau, serde, process = require("@lune/fs"), require("@lune/luau"), require("@lune/serde"), require("@lune/process")

local function cut(path, from, to)
    local src = fs.readFile(path):gsub("\r\n", "\n")
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end
local function run(code, globals) return luau.load(code, { environment = globals })() end
local function noop() end
local function val(v) return { Value = v } end
local json = { JSONDecode = function(_, s) return serde.decode("json", s) end }

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end

case("abilities: a Hunt or Takedown match keeps how the player wants a unit cast", function()
    local cfg = { ritual_v1 = true, gap = 7, buddha_form = "Sword", warlord_mode = "Defend", nuke_aim = false, smart_units = { erwin = true } }
    local pilot = { smart = true, smart_units = { wendy = true } }
    local used, set = run(cut("src/abilities.lua", "if not cfg.ritual_v1 then", "local function smartOn(id)") .. "return cfg, setBoth", {
        cfg = cfg, Core = { save_config = noop }, SMART_ORDER = {}, Hub = { Takedown = { pilotAbility = function() return pilot end } } })
    assert(used == pilot and used.smart_units.wendy and not used.smart_units.erwin, "the farm picks the smart units")
    assert(used.buddha_form == "Sword" and used.warlord_mode == "Defend" and used.nuke_aim == false and used.gap == 7, "settings lost")
    set("buddha_form", "Scythe")
    assert(used.buddha_form == "Scythe" and cfg.buddha_form == "Scythe", "a change in the match works now and is saved")
    assert(cfg.smart_units.erwin and not cfg.smart_units.wendy, "the saved list is untouched")
end)

case("macro: an empty or unreadable file owns no stage", function()
    local files, now, Macro = { ["M/new.json"] = "{}", ["M/bad.json"] = '{"1":', ["M/good.json"] = '{"1":{"Type":"spawn_unit","Time":"1 0"}}' }, 0, {}
    local cfg = { stage = { Story = {} } }
    run(cut("src/macro.lua", "function Macro.load(name)", "-- Status overlay") .. cut("src/macro.lua", "local macroRan = false", "function Macro.start()"), {
        Macro = Macro, cfg = cfg, ALIAS = {}, HttpService = json, Hub = { connections = {} }, Core = { paths = { macro = "M" }, on = noop }, os = { clock = function() return now end },
        isfile = function(p) return files[p] ~= nil end, readfile = function(p) return files[p] end, stageOf = function(map) return "Story", map end })
    for _, name in { "new", "bad" } do
        cfg.file = name
        assert(Macro.resolve("Namek") == nil, name .. " as Select Macro")
    end
    cfg.file, cfg.stage.Story.Namek = "good", "new"
    assert(Macro.resolve("Namek") == "good", "an empty stage macro falls back to Select Macro")
    files["M/new.json"] = files["M/good.json"]
    now = 6
    assert(Macro.resolve("Namek") == "new", "it counts once it has steps")
end)

-- The end of src/macro.lua in a fake match. The wait before the first start runs `during(n, x)` on every pass.
local function macroBoot(play, during)
    local x = { starts = 0, stopped = 0, handlers = {}, live = true, Hub = { connections = {} }, cfg = { play = play } }
    local passes, waiting = 0, nil
    local event = { Connect = function(_, fn) x.finish = fn return {} end }
    local node = {}
    node.WaitForChild = function() return node end
    node.OnClientEvent, node.Changed = event, { Connect = function() return {} end }
    local G = { Hub = x.Hub, cfg = x.cfg, options = {}, alive = function() return x.live end, workspace = node, game = { GetService = function() return node end },
        Core = { on = function(name, fn) x.handlers[name] = fn return noop end },
        task = { spawn = function(fn) waiting = fn end, wait = function() passes += 1 assert(passes < 50, "waits forever") during(passes, x) end } }
    G.Macro = { start = function() x.starts += 1 x.bootedAtStart = x.Hub.booted end, record = function(on) assert(on == false) x.stopped += 1 end }
    setmetatable(G, { __index = _G })
    x.run = function()
        luau.load("local runId = 0\nfunction Macro.stop() runId += 1 end\n" .. cut("src/macro.lua", "-- Stop at match end; start once", "return Macro"), { environment = G })()
        if waiting then waiting() end
        return x
    end
    return x
end
case("macro: the card says which macro this match plays, and why", function()
    local cfg, held, name = { play = true, stage = { Raid = { Namek = "mine" } } }, false, nil
    local Macro = { resolve = function() return name end, held = function() return held end }
    local Hub = { mode = "match" }
    run(cut("src/macro.lua", "function Macro.thisMatch()", "\n-- One-time move"), { Macro = Macro, Hub = Hub, cfg = cfg,
        Game = { loader = function() return { LevelData = { map = "namek_map" } } end }, stageOf = function() return "Raid", "Namek" end })
    local function says(line, own)
        local title, map, text, isOwn = Macro.thisMatch()
        assert(title == "Raid, Namek" and map == "namek_map" and text == line and isOwn == own, tostring(text))
    end
    says("No macro for this map", false)
    name = "other" says("No macro for this map, so other plays", false)
    name = "mine" says("mine plays", true)
    cfg.play = false says("mine would play", true)
    held = true says("Lost too often with its macro, Auto Play takes over", true)
    Hub.mode = "lobby" assert(Macro.thisMatch() == nil)
end)

case("macro: starts once every module is loaded, not before", function()
    local x = macroBoot(true, function(n, x) if n == 3 then x.Hub.booted = true end end).run()
    assert(x.starts == 1 and x.bootedAtStart, x.starts .. " starts")
    assert(macroBoot(false, function(_, x) x.Hub.booted = true end).run().starts == 0, "Play Macro off")
end)
case("macro: no start when the hub is replaced or the match ends while loading", function()
    assert(macroBoot(true, function(n, x) if n == 3 then x.live = false end end).run().starts == 0, "replaced hub")
    assert(macroBoot(true, function(n, x) if n == 2 then x.finish() elseif n == 3 then x.Hub.booted = true end end).run().starts == 0, "match over")
end)
case("macro: plays again after a seamless replay; a reload ends the recording", function()
    local x = macroBoot(true, function(_, x) x.Hub.booted = true end).run()
    x.handlers.match_restarted()
    assert(x.starts == 2)
    x.cfg.play = false x.handlers.match_restarted()
    assert(x.starts == 2, "Play Macro off")
    for _, c in x.Hub.connections do if c.Disconnect then c.Disconnect() end end
    assert(x.stopped == 1, "recording left running")
end)

case("match: an error in another module's check does not end the start votes", function()
    local votes, passes, vf, logs = 0, 0, val(false), 0
    local node = {}
    node.WaitForChild = function(_, k) return k == "VotingFinished" and vf or node end
    run(cut("src/match.lua", "local function voteStartOn()", "-- Auto Vote to Lose"), {
        Core = { config = {}, log = function() logs += 1 end }, workspace = node, alive = function() return passes < 6 end, forced = function() return false end,
        Hub = { Stadium = { preStartBusy = function() if passes < 3 then error("broken") end return passes == 3 end } },
        Game = { invoke = function(name) assert(name == "vote_start") votes += 1 end }, task = { spawn = function(fn) fn() end, wait = function() passes += 1 end } })
    assert(votes == 2, votes .. " votes")
    assert(logs == 1, "the same error is logged once, not " .. logs)
end)

case("phoenix: sells whenever Auto Play runs, also with only the Stadium tab on", function()
    local running, hp, boss = true, {}, false
    local ready = run(cut("src/phoenix.lua", "local function readyToSell()", "-- The Phoenix to push to max") .. "return readyToSell", {
        cfg = { enable = true }, blocked = false, workspace = { FindFirstChild = noop }, Core = { config = { autoplay = { enable = false } } },
        Game = { state = function() return hp end },
        Hub = { AutoPlay = { running = function() return running end, macroOwns = function() return false end, bossAlive = function() return boss end } } })
    assert(ready() == true, "main switch off, Stadium on")
    boss = true
    assert(ready() == false, "not while the boss is there")
    boss, hp = false, { hp = 40, max_hp = 100 }
    assert(ready() == false, "not with the base below half health")
    hp = {}
    running = false
    assert(ready() == false, "nobody would place him again")
end)

-- Prices and damage per second of each level as the game gives them (live 2027-01-01).
local PHX = { price = 1500, dps = { [0] = 131.6, 433.3, 1083, 1931.4, 2544.3, 2888.9, 4355, 4235.8, 5660.9 }, cost = { 2500, 4000, 6000, 8000, 11000, 14000, 18000, 22000 } }
local CELL = { price = 1300, dps = { [0] = 29, 60.4, 98.6, 169, 225, 281.7, 366, 450.7, 563, 704, 845 }, cost = { 1400, 2200, 3500, 4500, 6000, 7500, 8000, 10000, 12000, 15000 } }
local ELY = { price = 2000, dps = { [0] = 700, 1750, 3500, 5250, 10500 }, cost = { 5000, 10000, 35000, 70000 } }
local function at(d, lvl, bonus)
    local spent = d.price
    for l = 1, lvl do spent += d.cost[l] end
    return { dps = d.dps, cost = d.cost, price = d.price, goal = #d.cost, max = #d.cost, lvl = lvl, spent = spent, mult = 1, bonus = bonus }
end
local function forecaster() return run(cut("src/phoenix.lua", "local REFUND", "-- What a wave pays") .. "return pays, forecast", { table = table, math = math, type = type }) end
case("phoenix: a rebirth pays in a long match, never in a normal 15 wave one", function()
    local pays = forecaster()
    local function team(l) return { at(PHX, l or 0, 1.5), at(PHX, 0, 1.5), at(PHX, 0, 1.5), at(CELL, 0), at(ELY, 0), at(ELY, 0) } end
    assert(not pays(team(), 0, 15000, 10, "rebirth"), "15 waves, seen from wave 5")
    assert(not pays(team(), 0, 15000, 15, "rebirth"))
    assert(pays(team(), 0, 15000, 50, "rebirth"), "50 waves")
    assert(pays(team(), 0, 40000, 20, "rebirth"), "rich stage")
    assert(not pays(team(8), 0, 15000, 2, "rebirth"), "he is at max already, two waves left")
    local ok, more = pays(team(8), 0, 15000, 0, "rebirth")
    assert(not ok and more == 0, "last wave")
end)
case("phoenix: after the first sale the others are sold only when that pays; money with no other use makes it pay", function()
    local pays, forecast = forecaster()
    local team = { at(PHX, 0, 1.5), at(PHX, 6, 1.5) }
    team[1].mult = 1.5
    assert(not pays(team, 0, 10000, 3, 2), "47,000 yen thrown away three waves before the end")
    assert(pays(team, 0, 10000, 40, 2))
    local full = { at(PHX, 8, 1.5), at(PHX, 8, 1.5), at(PHX, 8, 1.5) }
    assert(pays(full, 300000, 15000, 5, "rebirth"), "all maxed, yen lying around")
    local lvl = full[1].lvl
    forecast(full, 300000, 15000, 5, "rebirth")
    assert(full[1].lvl == lvl and full[1].mult == 1, "the forecast changes nothing")
end)
case("phoenix: the wave income counts what comes in, not our refunds", function()
    local fire
    local perWave, sub = run(cut("src/phoenix.lua", "local earned, lastMoney", "local sold, seen, blocked") .. "return perWave, function(n) earned -= n end", {
        LP = { WaitForChild = function() return { WaitForChild = function() return { Changed = { Connect = function(_, f) fire = f return true end } } end } end },
        Hub = { connections = {} }, table = table })
    fire(100) perWave(1) fire(1100) fire(50) fire(2050) -- 1000 and 2000 came in, 1050 was spent
    assert(perWave(2) == 3000, "a full wave")
    fire(23800) sub(21750)
    assert(perWave(3) == 1500, "nothing but a refund in wave 2")
    perWave(1)
    assert(perWave(1) == nil, "a new round starts over")
end)

local failed = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then failed += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n        " .. tostring(err):split("\n")[1]))
end
print(("%d cases, %d failed"):format(#cases, failed))
if failed > 0 then process.exit(1) end
print("match_test ok")

-- Auto Play and the Map Picker: lune run tools/regression/autoplay_test
-- Every case runs the real code cut out of src/ against a fake game.
local fs, luau, serde, process, roblox = require("@lune/fs"), require("@lune/luau"), require("@lune/serde"), require("@lune/process"), require("@lune/roblox")
local Vector3, CFrame = roblox.Vector3, roblox.CFrame
local function cut(path, from, to)
    local src = fs.readFile(path):gsub("\r\n", "\n")
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end
local function run(code, globals) return luau.load(code, { environment = globals })() end
local function noop() end
local function val(v) return { Value = v } end
local AP = "src/autoplay.lua"

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end

-- Placing: `near` spots are found by the first pass, `far` ones only by a wider one; server(spot, unit id) = true, or a message, or nil (silent).
local function placer(near, far, server)
    local w = { now = 1000, asked = {}, stadium = false, units = {}, message = nil }
    local function spot(x) return { pos = Vector3.new(x, 0, 0), key = x, score = 0, cls = "G" } end
    local listen
    local event = { OnClientEvent = { Connect = function(_, fn) listen = fn end } }
    local replicated = { WaitForChild = function(self, n) return n == "show_message" and event or self end }
    local G = {
        Vector3 = Vector3, CFrame = CFrame, BOOSTS = { 1, 2, 4, 100 }, Hub = { connections = {} }, game = { ReplicatedStorage = replicated },
        table = setmetatable({ insert = function(t, v) if v ~= nil then table.insert(t, v) end end }, { __index = table }),
        os = { clock = function() return w.now end }, task = { wait = function(n) w.now += n or 0.02 end, delay = noop }, stad = function() return w.stadium end, StadiumPlay = { arenaBlocked = noop },
        blacklist = {}, recent = {}, slotBlock = {}, learnedCap = {}, copyNo = 0, counts = { placed = 0, refused_pos = 0, refused_silent = 0, learned_cap = 0 },
        hb = {}, slotOf = function(_, u) if not u.summon then return 1 end end, isCopy = function(u, h) return u._stats.id.Value == h.id end,
        hitR = function() return 1.87 end, packed = function() return false end, touches = noop, spacing = function() return 3.74 end, placedList = function() return {} end, centerFor = function() return Vector3.new(0, 0, 0) end,
        rank = function(_, _, _, _, boost)
            local out = {}
            for _, x in near do table.insert(out, spot(x)) end
            for _, x in boost > 1 and far or {} do table.insert(out, spot(x)) end
            return out
        end,
        LP = { _stats = { resource = val(0) } }, workspace = { _wave_num = val(1) }, logLine = noop, Core = { log = noop }, pcall = pcall,
    }
    G.homeOf = run(cut(AP, "local function homeOf(", "local ROOT") .. "return homeOf", {})
    G.Game = { invoke = function(_, id, cf)
        local x = math.round(cf.Position.X)
        table.insert(w.asked, x)
        local r = server(x, id, #w.asked)
        if type(r) == "string" then listen(r) return false end
        return r == true
    end }
    local place, free = run(cut(AP, "local lastMsg, lastMsgAt", "AutoPlay.pickedSpot, AutoPlay.mapKey") .. cut(AP, "local function blocked(", "-- The unit's Map Picker spot")
        .. cut(AP, "local function place(slot", "-- \"Learn My Placements\"") .. "return place, freeSpots", G)
    w.free, w.caps = free, G.learnedCap
    function w.place(id) return place(1, { id = id or "erwin", uuid = id or "erwin", def = {} }, {}, function() return true end) end
    return w
end
local BAD = "Cannot place unit here!"
local function unit(id, x, summon) return { summon = summon, _stats = { id = val(id), FindFirstChild = function(s, n) return rawget(s, n) end }, GetPivot = function() return { Position = Vector3.new(x, 0, 0) } end } end

case("Curse of Repulsion keeps every unit 9 studs apart, packed or not", function()
    local run_, pack = nil, true
    local spacing = run(cut(AP, "local PACK = 1.0", "local function setupGhost") .. "return spacing", {
        math = math, cfg = setmetatable({}, { __index = function() return pack end }), Core = { config = {} },
        Game = { loader = function() return { LevelData = { _dungeon_run = run_ } } end },
    })
    assert(spacing(1.87, 1.87) == 1, "packed without the curse")
    run_ = { curses = { _curse_mage = true } }
    assert(spacing(1.87, 1.87) == 1, "another curse")
    run_ = { curses = { _curse_repulsion = true } }
    assert(spacing(1.87, 1.87) > 9 and spacing(5, 1.87) > 9, "packed with the curse")
    pack = false
    assert(spacing(1.87, 1.87) > 9 and spacing(5, 5) == 10, "not packed with the curse")
    assert(spacing(1.87, 1.87, -2) > 9 and spacing(1.87, 1.87, 3.2) == 3.74, "a unit more than 3 studs higher does not count")
    run_ = nil
    assert(spacing(1.87, 1.87) == 3.74, "not packed without the curse")
end)
case("Curse of Repulsion: farms outside, Snow Reaper aside, all four Commanders reach Vego's spot", function()
    local curse = true
    local ranges = { farm = 6, vego = 22, rukia = 30, erwin = 21 }
    local function place_(on)
        curse = on
        local G = {
            math = math, table = table, Vector3 = Vector3, STEP = 2, ROOT = 1.296, syncLayoutSeed = noop, stad = function() return false end, packed = function() return true end,
            cfg = { ground = 60, hill = 60 }, hb = {}, isFarm = function(d) return d.role == "farm" end, roleOf = function(d) return d.role end,
            buffKind = function(h) return h.id == "erwin" and "physical" or nil end, plannedRange = function(_, h) return ranges[h.id] end, BUFFS = { erwin = "physical" }, MATE = {},
            cell = function(ix, iz) return { pos = Vector3.new(ix * 2, 0, iz * 2), cls = "G", key = ix * 100003 + iz } end,
            ray = function(x, z) return { pos = Vector3.new(x, 0, z), cls = "G", key = x .. "," .. z } end,
            SPIRAL = setmetatable({}, { __index = function(_, k) local x = math.floor(k / 1000 + 0.5) local z = k - x * 1000 return math.max(math.abs(x), math.abs(z)) * 10 end }),
            hitR = function() return 1.87 end, Sac = { zone = noop }, apart = function() return curse end, StadiumPlay = {},
            spacing = function() return curse and 9.1 or 1 end,
            Hub = { Dungeon = { isSupport = function(id) return id == "rukia" end } },
        }
        G.scoreReach = run(cut(AP, "local function covers(", "local function dpsAt(") .. cut(AP, "local MATE = ", "-- Candidate spots for a slot") .. "return scoreReach", G)
        local rank = run(cut(AP, "local CLEAR = ", "-- Ghost check (road, bounds)") .. "return rank", G)
        local placed = {}
        for _, id in { "farm", "farm", "farm", "farm", "vego", "rukia", "rukia", "rukia", "erwin", "erwin", "erwin", "erwin" } do
            local h = { id = id, def = { role = id == "farm" and "farm" or id == "erwin" and "buffer" or "dps", _base_damage_type = "physical" } }
            G.hb[1] = { id = "vego", def = {} }
            for _, c in rank(1, h, placed, Vector3.new(0, 0, 0), 1) do
                local free = true
                for _, p in placed do free = free and (p.pos - c.pos).Magnitude >= G.spacing() end
                if free then
                    table.insert(placed, { id = id, pos = c.pos, r = 1.87, range = ranges[id], attacks = id ~= "farm", buffer = id == "erwin", buffs = G.buffKind(h), kind = "physical", power = id == "vego" and 100 or id == "rukia" and 5 or 0 })
                    break
                end
            end
        end
        assert(#placed == 12, "all placed")
        local out = {}
        for i = 9, 12 do table.insert(out, (placed[i].pos - placed[5].pos).Magnitude) end
        return out, placed
    end
    local far, placed = place_(true)
    for _, d in far do assert(d <= 21, "a Commander stands " .. d .. " studs away") end
    assert((placed[1].pos - placed[5].pos).Magnitude > 21 and (placed[6].pos - placed[5].pos).Magnitude >= 19)
    for _, d in place_(false) do assert(d <= 21) end
end)
case("a refused spot is not asked again this round, and the search widens", function()
    local near = {}
    for x = 1, 40 do near[x] = x end
    local w = placer(near, { 90 }, function(x) return x == 90 or BAD end)
    local ok, tries = false, 0
    repeat
        ok = w.place()
        tries += 1
        w.now += 120 -- the longest wait between two tries
    until ok or tries == 12
    assert(ok, "never placed in " .. tries .. " tries")
    local seen = {}
    for _, x in w.asked do assert(not seen[x], "asked twice for " .. x) seen[x] = true end
end)
case("three bad spots near the path: the wider pass runs at once", function()
    local w = placer({ 1, 2, 3 }, { 50 }, function(x) return x == 50 or BAD end)
    assert(w.place() == true and #w.asked == 4, #w.asked .. " calls")
end)
case("no more than six spots per try, over all passes", function()
    local w = placer({ 1, 2, 3 }, { 50, 51, 52, 53, 54 }, function() return BAD end)
    assert(not w.place() and #w.asked == 6, #w.asked .. " calls")
end)
case("a silent refusal blocks for two minutes only", function()
    local w = placer({ 1 }, {}, noop)
    w.place() assert(#w.asked == 3, "tried three times")
    w.now += 60 w.place() assert(#w.asked == 3, "still blocked")
    w.now += 70 w.place() assert(#w.asked == 6, "free again")
end)
case("a spot refused to one unit is open to another after two minutes", function()
    local w = placer({ 1 }, {}, function(_, id) return id == "bulma" or BAD end)
    assert(not w.place("erwin") and not w.place("bulma") and #w.asked == 1, "blocked for all at first")
    w.now += 130
    assert(not w.place("erwin") and #w.asked == 1, "the same unit does not ask again")
    assert(w.place("bulma") == true)
end)
case("Stadium: a refused spot opens again during the run", function()
    local w = placer({ 1 }, {}, function() return BAD end)
    w.stadium = true
    w.place() w.now += 300 w.place() assert(#w.asked == 1)
    w.now += 310 w.place() assert(#w.asked == 2)
end)
case("a unit that leaves or moves frees the spots around it, a walking summon does not", function()
    local w = placer({ 1, 30 }, {}, function() return BAD end)
    w.free({ unit("bulma", 0), unit("aot_generic", 30, true) })
    w.place() assert(#w.asked == 2)
    w.free({}) -- both gone
    w.place() assert(#w.asked == 3 and w.asked[3] == 1, "only the spot beside the sold unit")
    local u = unit("bulma", 0)
    w.free({ u }) w.free({ u }) w.place() assert(#w.asked == 3, "it still stands")
    u.GetPivot = function() return { Position = Vector3.new(100, 0, 0) } end
    u._stats.formation_goal = val({ Position = Vector3.new(0, 0, 0) })
    w.free({ u }) w.place() assert(#w.asked == 3, "only its model runs about, it still stands there")
    u._stats.formation_goal = nil
    w.free({ u }) w.place() assert(#w.asked == 4, "moved")
end)
case("'Wave Completed!' during a placement is not its refusal", function()
    local w = placer({ 1 }, {}, function(_, _, n) return n > 1 or "Wave Completed!" end)
    assert(w.place() == true and #w.asked == 2, "retried and placed")
    for text, reason in { ["Not enough money!"] = "Not enough money!", ["You're out, you can't place units"] = "You're out, you can't place units",
        ["Unique units may not be placed with others of its kind..."] = "Unique units may not be placed with others of its kind...", ["Cannot place more than 4 of this unit!"] = "cap" } do
        w = placer({ 1 }, {}, function() return text end)
        local ok, why = w.place()
        assert(ok == false and why == reason and #w.asked == 1, tostring(why))
    end
    assert(w.caps.erwin == nil or w.caps.erwin == 4)
end)

-- Switches -------------------------------------------------------------------------------------------------
case("Stadium: its own Auto Upgrade switch decides, off included", function()
    for _, c in { { true, false, true, false }, { true, true, false, true }, { false, false, true, true }, { false, true, false, false } } do
        local upOn = run(cut(AP, "local function stad()", "local function store()") .. cut(AP, "local function upOn()", "local METHODS") .. "return upOn",
            { Hub = { Stadium = { profile = function() return c[1] end, cfg = function() return { upgrade = c[2] } end } }, cfg = { upgrade = c[3] } })
        assert(upOn() == c[4], ("stadium %s, its switch %s, main %s"):format(tostring(c[1]), tostring(c[2]), tostring(c[3])))
    end
end)
case("Stadium arena with its switch off: units still go to the base, not to the path point", function()
    local base, path = Vector3.new(27, 0, -340), Vector3.new(-64, 0, -294)
    for _, here in { true, false } do
        local cfg = { distance = 50, unit = {} }
        local center, store = run(cut(AP, "local function stad()", "local function upOn()") .. cut(AP, "local copyNo = 0", "-----------") .. "return centerFor, store", {
            Hub = { Stadium = { inArena = function() return here end, profile = function() return false end } }, cfg = cfg, pcall = pcall,
            StadiumPlay = { arenaCenter = function() return base end }, pickedSpot = noop, Sac = { ID = "griffin" }, auraPoint = noop, pathPoint = function() return path end,
        })
        assert(center(1, { id = "goku" }) == (here and base or path) and store() == cfg.unit, tostring(here))
    end
end)
case("a unit's own Target also counts in the Stadium", function()
    local prio = run(cut(AP, "local function unitPrio(", "local logLine") .. "return unitPrio",
        { cfg = { unit = { goku = { priority = "strongest" }, enel = { priority = "soaring" } } }, store = function() return { goku = { limit = 1 } } end, UNIT_PRIOS = { "Use global" } })
    local ground = { GetAttribute = noop }
    assert(prio({ id = "goku" }, ground) == "strongest" and prio({ id = "enel" }, ground) == nil and prio({ id = "bulma" }, ground) == nil)
end)
case("running and fusing follow the Stadium tab when the main switch is off", function()
    local piloting, macro, A = true, false, {}
    run(cut(AP, "local function on()", "------------------------------------------------------------------ logging"),
        { AutoPlay = A, Hub = { Stadium = { piloting = function() return piloting end } }, cfg = { enable = false, fuse = true }, looping = true, macroOwns = function() return macro end })
    assert(A.running() and A.fusing())
    macro = true assert(not A.running() and not A.fusing(), "a macro plays")
    macro, piloting = false, false assert(not A.running() and not A.fusing(), "nothing plays")
end)

-- Loop -----------------------------------------------------------------------------------------------------
local function starter(hotbar, on) -- on(started) = Auto Play is switched on
    local w, thread = { waited = 0, started = false }, nil
    local G = {
        AutoPlay = {}, runId = 0, looping = false, alive = function() return true end, on = function() return on(w.started) end, hotbar = hotbar, START_HOLD = 1.5, lanes = {},
        task = { spawn = function(fn) thread = fn end, wait = function(n) w.waited += n assert(w.waited < 1000, "still waiting") end }, workspace = { FindFirstChild = noop },
        Game = { spawnScale = function() return 1 end }, stageKey = function() return "-" end, Core = { log = noop }, status = noop, snapshot = noop, ensureReady = function() w.started = true end, logLine = noop,
    }
    run(cut(AP, "function AutoPlay.start()", "function AutoPlay.ensureRunning") .. "AutoPlay.start() AutoPlay.running = function() return looping end", G)
    thread()
    w.looping = G.AutoPlay.running()
    return w
end
case("a hotbar that loads late still starts Auto Play", function()
    local n = 0
    local w = starter(function() n += 1 if n < 60 then error("no session") end return { [1] = { id = "x" } } end, function(started) return not started end)
    assert(w.started and n == 60, "read " .. n)
end)
case("switched off while waiting for the hotbar: it can be started again", function()
    local n = 0
    local w = starter(function() return {} end, function() n += 1 return n < 5 end)
    assert(not w.started and w.looping == false, "still marked as running")
end)
case("teammates are counted once a second", function()
    local now, scans, A = 10, 0, {}
    run(cut(AP, "local mates =", "------------------------------------------------------------------ units and planning"),
        { AutoPlay = A, lanes = { { length = 1, samples = {} } }, os = { clock = function() return now end }, workspace = { FindFirstChild = function() return { GetChildren = function() scans += 1 return {} end } end } })
    assert(A.teammates() == 0) A.teammates() assert(scans == 1, scans .. " scans")
    now += 1.1 A.teammates() assert(scans == 2)
end)
case("the stats line is written when only the Stadium tab runs Auto Play, one file a month with the account", function()
    local files, fire = {}, nil
    local ev = { OnClientEvent = { Connect = function(_, fn) fire = fn end } }
    local chain = { WaitForChild = function(self, n) return n == "game_finished" and ev or self end }
    local G = { Hub = { connections = {} }, game = { ReplicatedStorage = chain }, cfg = { enable = false }, counts = { placed = 0, upgrades = 0 }, LP = { Name = "Someone" }, t0 = 0, trailSeen = 0, trailOff = 0,
        table = { insert = noop }, HttpService = { JSONEncode = function(_, v) return serde.encode("json", v) end }, stageKey = noop, mapKey = noop, workspace = { _wave_num = val(15) },
        Core = { paths = { data = "Data" } }, os = { date = function(f) return f == "%Y-%m" and "2026-12" or "-" end, clock = function() return 60 end }, math = math, pcall = pcall,
        isfile = function(p) return files[p] ~= nil end, writefile = function(p, s) files[p] = s end, appendfile = function(p, s) files[p] ..= s end }
    run(cut(AP, "-- One stats line per match", "if cfg.enable then\n    AutoPlay.start()"), G)
    fire({ victory = true }) assert(next(files) == nil, "nothing placed: no line")
    G.counts.placed = 9 fire({ victory = true })
    local line = serde.decode("json", (files["Data/autoplay_runs_2026-12.log"]:gsub("\n", "")))
    assert(line.user == "Someone" and line.counts.placed == 9 and G.counts.placed == 0)
end)

-- Map Picker -----------------------------------------------------------------------------------------------
case("dungeon room: farms and cheap buffer levels first, then by value; saving up blocks only poor buys", function()
    local wave = val(5)
    local rates = { dps = 2, side = 1.5, poor = 0.5, buffer = "support" }
    local defs, hb, units = {}, {}, {}
    for i, u in { { "dps", 35000 }, { "side", 9000 }, { "poor", 500 }, { "buffer", 1500 }, { "farm", 8000 }, { "bad", 10 } } do
        defs[u[1]] = { cost = u[2] }
        hb[i] = { id = u[1], def = defs[u[1]] }
        units[i] = { slot = i, _stats = { id = val(u[1]), upgrade = val(0), max_upgrade = val(5), total_spent = val(0) } }
    end
    local phoenix
    local list, pick, METHODS = run("local METHODS = {'a', 'b', 'c', 'd', 'e'}\n" .. cut(AP, "-- A dungeon room with Auto Team on: bought", "local looping = false") .. "return upgradeList, pickUpgrade, METHODS", {
        Hub = { Phoenix = { lead = function() return phoenix end }, Dungeon = { upgradeRates = function() return function(id) return rates[id] end end } }, hb = hb, defs = defs, totalWaves = 15,
        LP = { _stats = { resource = val(0) } }, workspace = { _wave_num = wave }, cfg = { ulimit = {}, uwave = {}, uorder = {}, method = "a" }, upBlock = {},
        upOn = function() return true end, stad = function() return false end, stadSet = function() return false end, Sac = { push = noop, over = noop }, slotOf = function(_, u) return u.slot end,
        upCost = function(_, d) return d.cost end, isFarm = function(d) return d == defs.farm end, farmAt = function(_, l) return l * 1000 end,
        paysBack = function() return true end, dpsAt = function(_, l) return l end, os = os, table = table, math = math, tostring = tostring,
    })
    local l = list(units)
    local order = {}
    for i, e in l do order[i] = e.id end
    assert(table.concat(order, " ") == "buffer farm dps side poor", table.concat(order, " "))
    phoenix = units[2] -- a Phoenix on his way to max: only he and the farms
    local two = list(units)
    assert(#two == 2 and two[1].id == "farm" and two[2].unit == phoenix, #two .. " left")
    phoenix = {} -- he cannot be upgraded right now: everyone as usual
    assert(#list(units) == 5)
    phoenix = nil
    table.remove(l, 1) table.remove(l, 1)
    assert(pick(l, 40000, 1).id == "dps")
    assert(pick(l, 10000, 1).id == "side")
    assert(pick(l, 1000, 1).id == "dps") -- waits
    wave.Value = 14
    assert(pick(l, 1000, 1).id == "poor")
end)
case("map picker: nothing is drawn until its tab is on screen, then once", function()
    for _, c in { { "swordsmith", nil, "swordsmith" }, { nil, nil, "first" }, { "swordsmith", { id = "picked" }, nil } } do
        local shown, tab, steps, drawn, Hub = false, { Visible = false }, 0, {}, {}
        run(cut("src/mappicker.lua", "task.spawn(function()\n    local shown", "-- exposed for checks"), {
            task = { spawn = function(fn) fn() end, wait = function()
                steps += 1
                if steps == 3 then shown = true end
                if steps == 5 then assert(#drawn == 0, "drawn for a closed tab") tab.Visible = true end
                if steps == 9 then Hub.gone = true end
            end },
            Hub = Hub, getgenv = function() return { ZenoHub = not Hub.gone and Hub or nil } end, lib = { IsShown = function() return shown end }, Tabs = { AutoPlay = { Frame = tab } }, map = c[2], startId = c[1],
            labels = { "first" }, select = function(id) table.insert(drawn, id) end, ui = { drop = { SetValue = function(_, l) table.insert(drawn, l) end } }, build = noop, refresh = noop, unitOf = noop,
            Core = { log = function(...) error(table.concat({ ... }, " ")) end }, pcall = pcall, table = table })
        assert(#drawn == (c[3] and 1 or 0) and drawn[1] == c[3], #drawn .. " drawn")
    end
end)

local bad = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then bad += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n      " .. tostring(err)))
end
print(("%d cases, %d failed"):format(#cases, bad))
if bad > 0 then process.exit(1) end
print("autoplay_test ok")

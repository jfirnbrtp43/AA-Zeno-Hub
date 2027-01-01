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

case("Zombie defaults to four placements only when the cap is missing", function()
    local cap, learned = run(cut(AP, "local learnedCap = {}", "------------------------------------------------------------------ path")
        .. "return placementCap, learnedCap", { math = math })
    local h = { id = "giselle_evolved", def = {}, uuid = "z" }
    assert(cap(h) == 4)
    h.def.spawn_cap = 2
    assert(cap(h) == 2)
    h.def.spawn_cap = nil
    h.traits = { { trait = "unique" } }
    assert(cap(h) == 1)
    h.traits = {}
    learned.z = 1
    assert(cap(h) == 1)
    assert(cap({ id = "other", def = {}, uuid = "a" }) == 3)
end)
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
            buffKind = function(h) return h.id == "erwin" and "physical" or nil end, plannedRange = function(_, h) return ranges[h.id] end, BUFFS = { erwin = "physical" }, MATE = {}, TRAPPERS = {},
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
            AutoPlay = { center = noop }, StadiumPlay = { arenaCenter = function() return base end }, pickedSpot = noop, Sac = { ID = "griffin" }, auraPoint = noop, pathPoint = function() return path end,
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

case("Adaptive: compare farm plans with exhaustive whole-level combinations", function()
    local farm = run(cut(AP, "-- Adaptive evaluates", "local function adaptivePick") .. "return adaptiveFarm", {
        table=table, farmAt=function(d,l) return d.income[l+1] end,
        upCost=function(u,d,l) return math.ceil(d.cost[l+1]*u.scale) end,
    })
    local b = {cost={1500,3000,4500,7500,10000,12500}, income={250,750,1500,3000,5000,8000,10000}}
    local c = {cost={1000,1750,2500,3000}, income={200,500,1000,1750,2500}}
    local function check(start, money, waves, scale)
        local farms = {}
        for i, d in {b,c,c,c} do
            local lvl = i==1 and start or 0
            farms[i]={unit={scale=scale,_stats={FindFirstChild=noop}},def=d,lvl=lvl,goal=#d.cost,cost=math.ceil(d.cost[lvl+1]*scale),isfarm=true}
        end
        local best=0
        local function visit(i,left,extra)
            local f=farms[i]
            if not f then
                best=math.max(best,waves and extra*waves-(money-left) or extra)
                return
            end
            for l=f.lvl,f.goal do
                if l>f.lvl then left-=math.ceil(f.def.cost[l]*scale) end
                if left<0 then break end
                visit(i+1,left,extra+f.def.income[l+1]-f.def.income[f.lvl+1])
            end
        end
        visit(1,money,0)
        local left,gain=money,0
        while true do
            local f=farm(farms,left,waves)
            if not f then break end
            left-=f.cost
            assert(left>=0 and f.lvl<f.goal)
            gain+=f.def.income[f.lvl+2]-f.def.income[f.lvl+1]
            f.lvl+=1
            f.cost=math.ceil((f.def.cost[f.lvl+1] or math.huge)*scale)
        end
        assert((waves and gain*waves-(money-left) or gain)==best)
        return gain
    end
    assert(check(0,4500,nil,1)==1400)
    assert(check(1,4500,nil,1)==1100)
    assert(check(2,4500,nil,1)==1500)
    for _, scale in {1,0.8,1.5} do
        for _, waves in {0,2,4,12} do
            for _, money in {999,1500,4500,7500,15000,45000,90000} do check(0,money,waves,scale) end
        end
    end
end)
case("Adaptive: survival, support unlocks, early exits, manual caps and late upgrades", function()
    local cfg = {method="adaptive",ulimit={},uwave={}}
    local hb,units={},{}
    local money,wave,state,finish=val(4500),val(1),{hp=100,max_hp=100},15
    for i,id in {"bulma","toji_evolved","giselle_evolved","rukia_bankai_evolved"} do
        hb[i]={id=id,def={id=id,cost=1500}}
        units[i]={slot=i,_stats={id=val(id),upgrade=val(0),max_upgrade=val(5),FindFirstChild=noop}}
    end
    local upgrade,pick=run("local METHODS={'a','b','c','d','e','adaptive'}\n"..cut(AP,"-- A dungeon room with Auto Team on: bought","local looping = false").."return upgradeList,pickUpgrade",{
        BUFFS={erwin='physical'},cfg=cfg,hb=hb,Hub={},AutoPlay={endWave=function() return finish end},Game={state=function() return state end},
        LP={_stats={resource=money}},workspace={_wave_num=wave},upBlock={},upOn=function() return true end,stadSet=noop,
        Sac={push=noop,over=noop},slotOf=function(_,u) return u.slot end,isIdol=noop,isFarm=function(d) return d.id=="bulma" end,
        roleOf=function() return "dps" end,plannedPower=function() return 1 end,dpsAt=function(d,l) return d.dps and d.dps[l] or l end,
        upCost=function(_,d,l) return d.prices and d.prices[l+1] or d.cost end, farmAt=function(_,l) return 250+l*500 end,os=os,table=table,math=math,tostring=tostring,
    })
    local function nextUp() return pick(upgrade(units),money.Value,100) end
    assert(#upgrade(units)==3 and nextUp().unlock)
    cfg.uwave[4]=2
    assert(nextUp().slot==1)
    state.hp=30
    assert(nextUp().slot==2 and nextUp().first)
    state.hp=100
    wave.Value=2
    assert(nextUp().slot==2)
    units[2]._stats.upgrade.Value=1
    assert(nextUp().unlock)
    units[4]._stats.upgrade.Value=1
    assert(nextUp().slot==1)
    units[4]._stats.upgrade.Value=0
    finish=4
    assert(nextUp().slot==4)
    units[4]._stats.upgrade.Value=1
    assert(nextUp().slot==2)
    cfg.ulimit[2]=-2
    assert(nextUp().slot==4 and not nextUp().support)
    cfg.ulimit[4]=1
    assert(nextUp()==nil)
    cfg.ulimit[2]=-1
    assert(nextUp().slot==2)
    cfg.uwave[2]=4
    assert(nextUp()==nil)
    finish=nil
    state.last_wave=true
    assert(nextUp()==nil)
    state.last_wave=false
    assert(nextUp().slot==1)
    state.last_wave=true
    cfg.ulimit[4]=0
    local snow=units[4]._stats
    snow.upgrade.Value,snow.max_upgrade.Value=5,8
    hb[4].def.dps={[5]=9800/6,[6]=11200/7,[7]=15400/6.5,[8]=22400/6.5}
    hb[4].def.prices={[6]=16000,[7]=25000,[8]=30000}
    money.Value=40999
    assert(nextUp()==nil)
    money.Value=41000
    assert(nextUp().slot==4)
    cfg.ulimit[4]=6
    assert(nextUp()==nil)
    cfg.ulimit[4]=0
    units[5]={slot=4,_stats={id=snow.id,upgrade=val(0),max_upgrade=val(8)}}
    hb[4].def.prices[1]=2200
    assert(nextUp().unit==units[5] and nextUp().unlock)
    units[5]._stats.id=val('erwin')
    for _,e in upgrade(units) do assert(e.unit~=units[5],'buffers are only upgraded for Griffin') end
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
    local phoenix, pace, scale, idol = nil, nil, 1, "buffer"
    local money = val(0)
    local list, pick, METHODS = run("local METHODS = {'a', 'b', 'c', 'd', 'e'}\n" .. cut(AP, "-- A dungeon room with Auto Team on: bought", "local looping = false") .. "return upgradeList, pickUpgrade, METHODS", {
        BUFFS = {}, roleOf = function() return "dps" end, isIdol = function(id) return id == idol end, Game = { modifier = function() return scale end }, Hub = { Mansion = { pace = function() return pace end }, Phoenix = { lead = function() return phoenix end }, Dungeon = { upgradeRates = function() return function(id) return rates[id] end end } }, hb = hb, defs = defs, totalWaves = 15,
        LP = { _stats = { resource = money } }, workspace = { _wave_num = wave }, cfg = { ulimit = {}, uwave = {}, uorder = {}, method = "a" }, upBlock = {},
        upOn = function() return true end, stad = function() return false end, stadSet = function() return false end, Sac = { push = noop, over = noop }, slotOf = function(_, u) return u.slot end,
        upCost = function(_, d) return d.cost end, isFarm = function(d) return d == defs.farm or d.second end, farmAt = function(_, l) return l * 1000 end,
        paysBack = function() return true end, dpsAt = function(_, l) return l end, os = os, table = table, math = math, tostring = tostring,
    })
    local l = list(units)
    local order = {}
    for i, e in l do order[i] = e.id end
    assert(table.concat(order, " ") == "farm buffer dps side poor", table.concat(order, " "))
    scale = 2 -- High Cost: Idol's own upgrades lower nothing
    for _, e in list(units) do assert(e.id ~= "buffer") end
    scale = 1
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
    -- the farm in the first slot comes before a cheaper one behind it; both come before the buffer
    table.insert(units, { slot = 7, _stats = { id = val("farm"), upgrade = val(1), max_upgrade = val(5), total_spent = val(0) } })
    hb[7] = { id = "farm", def = { cost = 100, farm_amount = 1, second = true } }
    local farms = list(units)
    assert(farms[1].slot == 5 and farms[2].slot == 7 and farms[3].id == "buffer")
    assert(pick(farms, 500, 1).slot == 7) -- Bulma too dear: what there is goes to the next farm
    -- Mansion: the first damage unit's next level comes first while it is behind its pace
    defs.dps.cost, pace = 4500, 1
    assert(list(units)[1].id == "dps" and list(units)[1].first)
    units[1]._stats.upgrade.Value = 1 -- on pace: farms again
    assert(list(units)[1].id == "farm")
    defs.dps.cost, pace, money.Value = 8000, 3, 15000 -- dear: only when as much is left for the farms
    assert(list(units)[1].id == "farm")
    money.Value = 16000
    assert(list(units)[1].id == "dps")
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

case("Best Spot: soonest and longest reach, ahead of the enemies on the field, on the unit's own ground", function()
    local samples = {}
    for x = 0, 200, 2 do table.insert(samples, { p = Vector3.new(x, 0, 0), prog = x / 300 }) end
    for z = 2, 100, 2 do table.insert(samples, { p = Vector3.new(200, 0, z), prog = (200 + z) / 300 }) end
    local AutoPlay, road = {}, false
    run(cut(AP, "function AutoPlay.bestSpot", "-- Same as cell() for any point"), { AutoPlay = AutoPlay, math = math, STEP = 2, lanes = { { samples = samples, length = 300 } },
        cell = function(ix, iz)
            if iz == 0 and not road then return false end
            return { pos = Vector3.new(ix * 2, 0, iz * 2), cls = iz < 0 and "H" or "G" }
        end })
    local open = AutoPlay.bestSpot(20, 20, false, {})
    assert(open.X <= 24 and open.Z > 0, "starts near the spawn, beside a path it cannot stand on")
    assert(AutoPlay.bestSpot(20, 20, true, {}).Z < 0, "hill unit")
    local late = AutoPlay.bestSpot(20, 20, false, { 0.5 })
    assert(late.X >= 150, "ahead of enemies already half way: " .. late.X)
    road = true
    assert(AutoPlay.bestSpot(20, 20, false, {}).Z >= 0)
    for z = 1, #samples do samples[z] = nil end
    assert(AutoPlay.bestSpot(20, 20, false, {}) == nil)
end)

case("Best Spot leak check: cheapest buy that kills in reach, waits only when it helps, catches what already passed", function()
    local samples = {}
    for x = 0, 200, 2 do table.insert(samples, { p = Vector3.new(x, 0, 0), prog = x / 200 }) end
    local foe, units, hb = nil, {}, {}
    local AutoPlay = {}
    local G = { AutoPlay = AutoPlay, math = math, table = table, STEP = 2, TRAPPERS = {}, hb = hb, lanes = { { samples = samples, length = 200 } }, pickedSpot = noop,
        slotOf = function(_, u) return u.slot end, homeOf = function() return Vector3.new(50, 0, 0) end, isFarm = function(d) return d.farm end, roleOf = function(d) return d.farm and "farm" or "dps" end,
        dpsAt = function(d, l) return d.dps * (l + 1) end, cell = function(ix, iz) return { pos = Vector3.new(ix * 2, 0, iz * 2), cls = "G" } end }
    run(cut(AP, "function AutoPlay.bestSpot", "-- Same as cell() for any point") .. cut(AP, "function AutoPlay.guard", "-- Enemy trail: ground enemies"), G)
    AutoPlay.foes = function() return { foe } end
    AutoPlay.center = function() return Vector3.new(50, 0, 0) end
    AutoPlay.freshDps = function(h) return h.def.dps end
    hb[1] = { id = "carry", def = { dps = 100, range = 21 } }
    hb[2] = { id = "side", def = { dps = 50, range = 21 } }
    local stats = { damage = val(100), range = val(20), attack_cooldown = val(1) }
    stats.FindFirstChild = function(s, n) return rawget(s, n) end
    units[1] = { slot = 1, _stats = stats }
    local up = { unit = units[1], slot = 1, lvl = 0, cost = 1000, id = "carry" }
    local side = { slot = 2, h = hb[2], cost = 300 }
    local farm = { slot = 3, h = { def = { farm = true } }, farm = true, cost = 1 }
    local function buy(health, i, money, rate) foe = { lane = 1, i = i, health = health, pace = 2 } return AutoPlay.guard(units, { farm, side }, { up }, money, rate or 1) end
    assert(buy(1000, 1, 9999) == nil, "dies in reach: nothing to do") -- about 2,100 damage while in reach
    local g = buy(2000, 1, 9999)
    assert(g.place == side and not g.wait and not g.center, "a cheap second unit closes the gap for less than the level")
    side.cost = 5000
    g = buy(2000, 1, 9999)
    assert(g.up == up and not g.wait, "the level is cheaper now")
    g = buy(2000, 1, 990)
    assert(g.up == up and g.wait, "a moment of saving")
    assert(buy(2000, 1, 0) == nil, "too far off: farms as usual")
    side.cost = 300
    g = buy(2000, 45, 9999)
    assert(g.place == side and g.center and g.center.X > 88, "walked past the team: the next unit stands ahead of it")
    units[1] = nil
    assert(buy(2000, 1, 9999) == nil, "no fighter yet")
    -- the first spot: enemies with more health than a short stretch allows pull it to where the path is longest in reach
    for z = 2, 30, 2 do table.insert(samples, { p = Vector3.new(200, 0, z), prog = 1 }) end
    for x = 198, 150, -2 do table.insert(samples, { p = Vector3.new(x, 0, 30), prog = 1 }) end
    assert(AutoPlay.bestSpot(20, 20, false, {}, 0).X < 60 and AutoPlay.bestSpot(20, 20, false, {}, 80).X > 150)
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

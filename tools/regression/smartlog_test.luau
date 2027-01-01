-- Smart Play recorder: lune run tools/regression/smartlog_test (the whole real src/smartlog.lua in a fake match)
local fs, luau, serde, process = require("@lune/fs"), require("@lune/luau"), require("@lune/serde"), require("@lune/process")
local code = fs.readFile("src/smartlog.lua")
local function cfg(hp) return { unit_id = "u" .. hp, override_stats = { { health = hp } } } end
local function wave(unit, n, diff) return { wave = { { unit = unit, amount = n } }, wave_diff_scale = diff } end
local Waves = {
    act1 = { initial_unit_configs = { normal = cfg(15), boss = cfg(400) }, waves = { wave("normal", 3, 0.5) } },
    act2 = { template = "act1", override_waves = { wave("boss", 1, 2) } },
    own = { template = "act1", initial_unit_configs = { normal = cfg(20) }, waves = { wave("normal", 7, 1) } },
    plain = { template = "act1" },
    inf = { template = "act1", infinite = true },
    gen = { initial_unit_configs = { normal = cfg(9) }, wave_generator = function(n) return wave("normal", n, n * 2) end },
}

local function enemy(id, hp, owner)
    local kids = { id = { Value = id }, player = { Value = owner }, speed = { Value = 2 }, resource_reward = { Value = 10 } }
    local e = { Name = id, tagged = true, hum = hp and { MaxHealth = hp } }
    function e:FindFirstChild(n) return n == "_stats" and { FindFirstChild = function(_, k) return kids[k] end } or nil end
    function e:FindFirstChildOfClass() return e.hum end
    return e
end
local function match(ld)
    local m = { wave = 1, lines = {}, units = {}, logs = {} }
    local LP = { Name = "tester" }
    local hub = { mode = "match", dev = true, connections = {} }
    hub.Core = { paths = { data = "D" }, log = function(...) table.insert(m.logs, table.concat({ ... }, " ")) end,
        on = function(_, f) m.finished = f return function() end end }
    hub.Game = { data = function() return Waves end, loader = function() return { LevelData = ld } end,
        state = function() return { wave = m.wave, hp = 100, max_hp = 100, money = 5 } end }
    local services = {
        HttpService = { JSONEncode = function(_, v) return serde.encode("json", v) end }, Players = { LocalPlayer = LP },
        CollectionService = { HasTag = function(_, e, t) return t == "pve_units" and e.tagged end,
            GetInstanceAddedSignal = function() return { Connect = function(_, f) m.spawned = f return {} end } end },
    }
    local folder = { GetChildren = function() return m.units end }
    luau.load(code, { environment = {
        game = { GetService = function(_, n) return services[n] end }, getgenv = function() return { ZenoHub = hub } end,
        workspace = { FindFirstChild = function(_, n) return n == "_UNITS" and folder or nil end },
        isfolder = function() return true end, makefolder = function() end, isfile = function() return false end,
        writefile = function(_, l) table.insert(m.lines, serde.decode("json", l)) end,
        task = { spawn = function(f) m.loop = coroutine.create(f) coroutine.resume(m.loop) end, wait = coroutine.yield },
    } })(hub)
    function m.tick() assert(coroutine.resume(m.loop)) end
    return m
end
local function static(ld, n)
    local m = match(ld)
    m.wave = n or 1
    m.units = { enemy("x", 1) }
    m.tick()
    m.finished({ victory = true })
    assert(#m.logs == 0, m.logs[1])
    return m.lines[#m.lines].static, m.lines[#m.lines]
end

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end
case("a stage's own waves win over the template's, with the template's enemies", function()
    local s = static({ waves = "act2" })
    assert(s.diff == 2 and s.entries[1].hp == 400 and s.entries[1].a == 1)
    s = static({ waves = "own" })
    assert(s.entries[1].a == 7 and s.entries[1].hp == 20)
    s = static({ waves = "plain" })
    assert(s.entries[1].a == 3 and s.entries[1].hp == 15)
end)
case("infinite and event stages log the roster, never fixed waves; Survival's generator is used", function()
    local s = static({ waves = "inf" })
    assert(s.inf and s.tpl == "act1" and not s.entries)
    s = static({ _override_waves = { infinite = true, template = "act1" } })
    assert(s.inf and s.tpl == "act1")
    s = static({ waves = "gen" }, 4)
    assert(s.diff == 8 and s.entries[1].a == 4 and s.entries[1].hp == 9)
    assert(static({}) == nil)
end)
case("match facts are on the line", function()
    local _, l = static({ waves = "act1", _gamemode = "infinite_tower", _difficulty = "Hard", floor_num = 268, _number_of_lobby_players = 2, _portal_depth = 9, _levelmodifiers = { { id = "fast_enemies_2" } } })
    assert(l.match.players == 2 and l.match.floor == 268 and l.match.depth == 9 and l.match.mods[1] == "fast_enemies_2" and l.match.difficulty == "Hard")
end)
case("an enemy that dies between two looks counts, once, in the wave it spawned in", function()
    local m = match({ waves = "act1" })
    local a = enemy("fast", 50)
    m.spawned(a) -- gone before the next look
    local b = enemy("slow", 70)
    m.units = { b, enemy("mine", 999, "player") }
    m.spawned(b)
    m.tick() m.tick()
    m.wave = 2 -- the wave turns and an enemy spawns before the loop looks again
    m.spawned(enemy("late", 90))
    m.finished({ victory = false })
    local one, two = m.lines[1], m.lines[2]
    assert(one.wave == 1 and one.enemies == 2 and one.max_hp == 70 and one.sum_hp == 120)
    assert(one.types.fast[1] == 1 and one.types.slow[2] == 70)
    assert(two.wave == 2 and two.enemies == 1 and two.max_hp == 90 and two.final and two.victory == false)
end)
case("an enemy without its Humanoid yet is taken at the next look", function()
    local m = match({ waves = "act1" })
    local e = enemy("x")
    m.units = { e }
    m.spawned(e) m.tick()
    e.hum = { MaxHealth = 33 }
    m.tick()
    m.finished({})
    assert(m.lines[1].enemies == 1 and m.lines[1].sum_hp == 33)
end)

local failed = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then failed += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n        " .. tostring(err)))
end
print(("%d cases, %d failed"):format(#cases, failed))
if failed > 0 then process.exit(1) end
print("smartlog_test ok")

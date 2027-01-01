-- Smart Play step 1 (docs/features/smart-play-research.md): an observer that only writes data, it never acts.
-- One JSON line per wave in Data/smartlog/<UserName>.jsonl: what the wave really looked like (enemy hp / speed / flying, base hp, money,
-- own units) next to what the game's static Waves data says, so the forecast model can be fitted from real numbers before any planner exists.
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local HttpService = game:GetService("HttpService")
local CS = game:GetService("CollectionService")
local LP = game:GetService("Players").LocalPlayer

local SmartLog = {}
if Hub.mode ~= "match" or not Hub.dev then
    return SmartLog
end -- research data for this machine only, 62 MB in five weeks

local dir = Core.paths.data .. "/smartlog"
if not isfolder(dir) then
    makefolder(dir)
end
SmartLog.file = ("%s/%s_%s.jsonl"):format(dir, LP.Name, os.date("%Y-%m")) -- one file a month; the old single files stay readable
local function write(rec)
    rec.user, rec.at = LP.Name, os.time()
    local ok, line = pcall(HttpService.JSONEncode, HttpService, rec)
    if not ok then
        return
    end
    line ..= "\n"
    pcall(function()
        if isfile(SmartLog.file) then
            appendfile(SmartLog.file, line)
        else
            writefile(SmartLog.file, line)
        end
    end)
end

-- Static side: what the game's Waves data lists for wave n. An entry borrows enemies (and often waves) from `template`, but its own `override_waves`
-- or `waves` win: reading the template's waves there compared 138 stages with another act. Event stages carry the entry in LevelData._override_waves.
-- Infinite entries draw their enemies on the server, so only the template's name is logged (the roster).
local function staticWave(ld, n)
    local ok, res = pcall(function()
        local all = Game.data("Waves")
        local entry = ld._override_waves or type(ld.waves) == "string" and all[ld.waves]
        if not entry then
            return nil
        end
        local tpl = entry.template and all[entry.template] or {}
        if entry.infinite then
            return { inf = true, tpl = entry.template }
        end
        local w
        if entry.wave_generator then -- Heaven's Arena Survival: the game computes the wave from its number
            w = entry.wave_generator(n)
        else
            local list = entry.override_waves or entry.waves or tpl.waves or {}
            w = list[n] or list[tostring(n)]
        end
        if not w then
            return nil
        end
        local out = { diff = w.wave_diff_scale, boss = w.boss_wave, entries = {} }
        for _, e in w.wave or {} do
            local cfg = entry.initial_unit_configs and entry.initial_unit_configs[e.unit]
                or tpl.initial_unit_configs and tpl.initial_unit_configs[e.unit]
            local ov = cfg and cfg.override_stats -- VERIFIED 2026-11-21: a list holding one table { speed, health, resource_reward }
            local hp = ov and (ov.health or ov[1] and ov[1].health)
            table.insert(out.entries, { u = e.unit, id = cfg and cfg.unit_id, a = e.amount, boss = e.is_boss, hp = hp })
        end
        return out
    end)
    return ok and res or nil
end

-- What may scale the enemies' hp, same on every line of a match (fields read live 2027-01-01).
local function matchInfo(ld)
    local mods = {}
    for _, m in ld._levelmodifiers or {} do
        table.insert(mods, m.id)
    end
    return {
        mode = ld._gamemode,
        difficulty = ld._difficulty,
        scale = ld._lobby_difficulty_scale,
        depth = ld._portal_depth,
        floor = ld.floor_num,
        players = ld._number_of_lobby_players,
        mods = mods,
    }
end

local function baseHp()
    local s = Game.state()
    return s.hp, s.max_hp
end

-- An enemy counts only in the wave it first appears in; waves overlap (a boss still alive next wave must not be counted again).
local seenAll = setmetatable({}, { __mode = "k" })
local cur -- the wave being watched: { n, t0, types = { [enemy id] = { count, top hp } }, count, sumHp, maxHp, maxSpeed, flying, reward, minBase, money }
local function begin(n)
    local hp = baseHp()
    cur = {
        n = n,
        t0 = os.clock(),
        types = {},
        count = 0,
        sumHp = 0,
        maxHp = 0,
        maxSpeed = 0,
        flying = 0,
        reward = 0,
        startBase = hp,
        minBase = hp,
        money = Game.state().money,
    }
end

local function see(e)
    local st = e:FindFirstChild("_stats")
    local owner = st and st:FindFirstChild("player")
    local h = e:FindFirstChildOfClass("Humanoid")
    if seenAll[e] or not owner or owner.Value ~= nil or not h or not CS:HasTag(e, "pve_units") then
        return
    end
    seenAll[e] = true
    local hp = h.MaxHealth
    local sp, rw, id = st:FindFirstChild("speed"), st:FindFirstChild("resource_reward"), st:FindFirstChild("id")
    cur.count += 1
    cur.sumHp += hp
    cur.maxHp = math.max(cur.maxHp, hp)
    local key = id and tostring(id.Value) or e.Name
    local t = cur.types[key] or { 0, 0 }
    cur.types[key] = { t[1] + 1, math.max(t[2], hp) }
    if sp and tonumber(sp.Value) and sp.Value > cur.maxSpeed then
        cur.maxSpeed = sp.Value
    end
    if rw and tonumber(rw.Value) then
        cur.reward += rw.Value
    end
    if CS:HasTag(e, "units_with_passive__Flying") then
        cur.flying += 1
    end
end

local function sample()
    local s = Game.state()
    if s.hp and (not cur.minBase or s.hp < cur.minBase) then
        cur.minBase = s.hp
    end
    local folder = workspace:FindFirstChild("_UNITS")
    for _, e in folder and folder:GetChildren() or {} do
        see(e)
    end
end

-- Own units now: id -> { n, sum of upgrade levels }.
local function ownUnits()
    local out = {}
    local folder = workspace:FindFirstChild("_UNITS")
    for _, u in folder and folder:GetChildren() or {} do
        local st = u:FindFirstChild("_stats")
        local owner, id, up = st and st:FindFirstChild("player"), st and st:FindFirstChild("id"), st and st:FindFirstChild("upgrade")
        if owner and owner.Value == LP and id then
            local o = out[id.Value] or { 0, 0 }
            out[id.Value] = { o[1] + 1, o[2] + (up and tonumber(up.Value) or 0) }
        end
    end
    return out
end

local function finish(extra)
    if not cur or cur.count == 0 and not extra then
        cur = nil
        return
    end
    local ok, ld = pcall(function()
        return Game.loader().LevelData
    end)
    ld = ok and ld or {}
    local hp, maxHp = baseHp()
    local rec = {
        type = "wave",
        level = ld.id,
        name = ld.name,
        key = type(ld.waves) == "string" and ld.waves or nil,
        wave = cur.n,
        secs = math.floor((os.clock() - cur.t0) * 10) / 10,
        enemies = cur.count,
        sum_hp = cur.sumHp,
        max_hp = cur.maxHp,
        max_speed = cur.maxSpeed,
        flying = cur.flying,
        reward = cur.reward,
        base_start = cur.startBase,
        base_min = cur.minBase,
        base_end = hp,
        base_max = maxHp,
        money = cur.money,
        units = ownUnits(),
        types = cur.types,
        static = staticWave(ld, cur.n),
        match = matchInfo(ld),
    }
    for k, v in extra or {} do
        rec[k] = v
    end
    write(rec)
    cur = nil
end

local unsub = Core.on("game_finished", function(result)
    pcall(finish, { final = true, victory = type(result) == "table" and result.victory == true })
end)
table.insert(Hub.connections, { Disconnect = unsub })

-- Closes the old wave and opens the new one; true while a wave is running.
local function roll()
    local n = Game.state().wave
    if type(n) ~= "number" or n < 1 then
        return false
    end
    if cur and cur.n ~= n then
        finish()
    end
    if not cur then
        begin(n)
    end
    return true
end
local failed
local function guarded(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok and not failed then
        failed = true
        Core.log("smartlog:", tostring(err))
    end -- once, a bad read must not flood the log
end

-- An enemy that dies between two looks was never counted: take it the moment it spawns too. The loop below catches what was not complete yet.
table.insert(
    Hub.connections,
    CS:GetInstanceAddedSignal("pve_units"):Connect(function(e)
        guarded(function()
            if roll() then
                see(e)
            end
        end)
    end)
)

task.spawn(function()
    while getgenv().ZenoHub == Hub do
        guarded(function()
            if roll() then
                sample()
            end
        end)
        task.wait(0.5)
    end
end)

return SmartLog

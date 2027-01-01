-- Infinity Mansion Auto Team (docs/features/mansion.md): the strongest team for each room, from what the room resists.
-- A room is fixed: the server gives its seed, the game's own InfiniteTowerServiceCore makes map, weaknesses, resistances, modifiers and weather from it.
-- From room 100 on a room resists physical or magic by about its number minus 75; 100 halves the damage. True damage (Toji) is never resisted.
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local Mansion = {}
local cfg = Core.config.joiner.mansion
local TEAMS = 4 -- after a loss the next best team is tried, then the best again

local function short(damageType)
    return (tostring(damageType):gsub("_damage$", ""))
end
-- What src/roompower.lua needs to know about a room.
function Mansion.make(floor, weak, strong, mods, weather)
    local Modifiers, resist, cost = Game.data("LevelModifiers"), {}, 0
    local speed, range, flying, ids = 1, 1, 0, {}
    local function add(list)
        for _, r in list or {} do
            local kind = short(r.damage_type)
            resist[kind] = (resist[kind] or 0) + (r.resistance or 0)
        end
    end
    add(strong)
    for _, m in mods or {} do
        table.insert(ids, m.id)
        local d = Modifiers[m.id] or {}
        add(d._strong_against_add)
        cost += (d.game_mods and d.game_mods.player_cost_scale or 1) - 1
        speed *= d.scaled_stats_mod and d.scaled_stats_mod.speed or 1
        range *= d.base_stat_mul and d.base_stat_mul.range or 1
        flying = d.add_enemy_modifiers and d.add_enemy_modifiers.Flying and 1 or flying
    end
    weak = table.clone(weak or {})
    -- the weather takes the place of one resistance (texts of src.Data.Weather)
    if weather == "mana" then
        resist.physical = (resist.physical or 0) + 150
        table.insert(weak, { damage_type = "magic", amplification = 0.25 })
    elseif weather == "sandstorm" then
        resist.magic = (resist.magic or 0) + 75
        table.insert(weak, { damage_type = "physical", amplification = 0.25 })
    elseif weather == "fire" then
        speed *= 1.5
    elseif weather == "rain" then
        speed *= 1.2
    elseif weather == "windy" then
        speed, flying = speed * 1.3, math.max(flying, 0.2) -- "up to 75% faster" with the wind: 1.3 is an estimate
    elseif weather == "downpour" then
        range *= 0.7
    end
    return {
        id = "mansion" .. floor,
        type = "mansion",
        floor = floor,
        weak_against = weak,
        resist = resist,
        cost = cost,
        weather = weather,
        mods = ids,
        speed = speed,
        range = range,
        flying = flying,
        nostun = weather == "fire", -- immune to slows and stuns
        money = 0.7, -- room 265 gave the damage units 105,000 yen, a dungeon room 150,000
    }
end
local function core()
    return Game.loader().load_core_service(script, "InfiniteTowerServiceCore")
end
local seeds = {}
function Mansion.room(floor)
    if not seeds[floor] then
        local ok, seed = pcall(Game.invoke, "request_infinite_tower_room_seed", floor) -- what the game's own room list asks
        if not ok or type(seed) ~= "number" then
            return nil
        end
        seeds[floor] = seed
    end
    local _, _, _, _, weak, strong, mods, weather = core().get_world_for_floor(floor, seeds[floor])
    return Mansion.make(floor, weak, strong, mods, weather)
end
-- The shortest lane of this map against the usual 345 studs (middle of 57 lanes): on a short one a freeze is worth more.
local function length()
    local lanes, short = workspace:FindFirstChild("_BASES") and workspace._BASES.pve:FindFirstChild("LANES"), nil
    for _, lane in lanes and lanes:GetChildren() or {} do
        local i, at, n = 1, lane:FindFirstChild("spawn"), 0
        while at do
            local to = lane:FindFirstChild(tostring(i)) or lane:FindFirstChild("final")
            if not to or to == at then
                break
            end
            n, at, i = n + (to.Position - at.Position).Magnitude, to, i + 1
        end
        short = n > 0 and math.min(short or n, n) or short
    end
    return short and math.clamp(short / 345, 0.4, 2) or 1
end
-- The room of this match, nil outside the Mansion.
local here
local function thisRoom()
    local ld = Hub.mode == "match" and Game.loader().LevelData or nil
    local floor = ld and ld._gamemode == "infinite_tower" and ld._infinite_tower_floor
    if not floor then
        return nil
    end
    if not here or here.floor ~= floor then
        here = Mansion.make(floor, ld._weak_against, ld._strong_against, ld._levelmodifiers, ld._weather)
    end
    return here
end
-- The same for Auto Team, Auto Play and the strengths: nil while Auto Team is off.
function Mansion.here()
    return cfg.auto and thisRoom() or nil
end
local function lost(floor)
    return cfg.lost and cfg.lost.floor == floor and cfg.lost.n or 0
end
-- The team for a room, its kind, and the room as it was judged.
local function pick(room, col)
    local again = lost(room.floor)
    if again > 0 and cfg.lost.early then -- a loss in the first waves: teams that are strong with little yen, from the best one on
        room, again = table.clone(room), again - 1
        room.early = true
    end
    local t, kind = Hub.Dungeon.teamIn(room, col.owned_units, again % TEAMS)
    return t, kind, room
end
-- Puts the team for a room on the hotbar. True = it is on, or there is nothing to change.
function Mansion.equip(floor)
    Mansion.swapped = false
    if not cfg.auto then
        return true
    end
    local col, room = Game.collection(), Hub.mode == "match" and Mansion.here() or Mansion.room(floor) -- a match gets no seeds
    if room and Hub.mode == "match" then
        room = table.clone(room)
        room.length = length()
    end
    local t, kind = nil, nil
    if col and room then
        t, kind, room = pick(room, col)
    end
    if not t then
        Core.log("mansion: no team for room", floor, "the hotbar stays")
        return true
    end
    local names, same = {}, true
    for slot = 1, 6 do
        local uuid = t[slot]
        same = same and (col.equipped_units[tostring(slot)] or col.equipped_units[slot]) == uuid
        table.insert(names, uuid and col.owned_units[uuid].unit_id or "-")
    end
    Mansion.swapped = true -- src/joiner.lua: no saved team slot over it
    local r = room.resist
    Core.log(
        ("mansion room %d: resists physical %d magic %d, cost +%d%%, speed x%.2f, range x%.2f, length x%.2f, flying %.1f, weather %s, losses %d%s, team %s (%s)"):format(
            floor,
            r.physical or 0,
            r.magic or 0,
            room.cost * 100,
            room.speed,
            room.range,
            room.length or 1,
            room.flying,
            tostring(room.weather),
            lost(floor),
            room.early and " (early)" or "",
            table.concat(names, ", "),
            tostring(kind)
        )
    )
    if same then
        return true
    end
    t.clear = true
    return Hub.Summer.apply(t, "mansion " .. floor, "mansion")
end
-- Start of a room, also after Next Room or a retry in place (src/autoplay.lua, before it reads the hotbar): the game lets unused units be swapped in a match.
function Mansion.prepare()
    local room = Hub.mode == "match" and Mansion.here()
    if not room then
        return
    end
    local me = game:GetService("Players").LocalPlayer
    for _, u in workspace._UNITS:GetChildren() do
        local s = u:FindFirstChild("_stats")
        if s and s:FindFirstChild("player") and s.player.Value == me then
            return -- loaded halfway through a room
        end
    end
    if not Mansion.equip(room.floor) then
        Core.log("ERROR mansion: the team is not complete")
    end
end
-- Smart Skip (user, 2027-01-01): its own switch, for every Mansion room, whatever Auto Skip Wave says. Auto Skip sends a wave every 8 to 13 s, on top of each other
-- (room 265 lost at wave 6 five times).
function Mansion.smartSkip()
    local ld = cfg.skip and Hub.mode == "match" and Game.loader().LevelData
    return ld and ld._gamemode == "infinite_tower" or false
end
-- The first two waves at once (each pays about 4,000 yen and walks 45 s), later ones once the field is nearly clear.
-- hp, most = health of the enemies on the field now and the most it was in this wave.
function Mansion.maySkip(wave, hp, most)
    return wave <= 2 or most > 0 and hp <= most * 0.15
end
-- The level the first damage unit should have in this wave before the yen goes into the farms: one upgrade per wave, and one more for each loss in this room
-- (3 at most). nil outside a Mansion room. Farms alone lost room 267 in wave 7 and 4, the unit alone starved the farms in 266 (user, 2027-01-01).
function Mansion.pace(wave)
    local room = Mansion.here()
    return room and wave - 1 + math.min(lost(room.floor), 3) or nil
end
-- ---- the log: one small entry per finished room, newest first, in its own file per account (src/mansionpage.lua shows it) ----
local LOG_MAX = 200 -- about 350 bytes each
local HttpService, user = game:GetService("HttpService"), game:GetService("Players").LocalPlayer
local history
local function logPath()
    return ("%s/mansion_%s.json"):format(Core.paths.data, user.Name)
end
function Mansion.history()
    if not history then
        local ok, saved = pcall(function()
            return isfile(logPath()) and HttpService:JSONDecode(readfile(logPath())) or {}
        end)
        if not ok then
            Core.log("ERROR mansion log is unreadable, it starts again", saved)
        end
        history = ok and saved or {}
    end
    return history
end
-- dealt = what Dungeon.learnRoom counted: { id, damage, level } per unit, spawns already added to their summoner.
local function addLog(room, result, won, dealt)
    local col, units, byId = Game.collection(), {}, {}
    for slot = 1, 6 do
        local uuid = col and (col.equipped_units[tostring(slot)] or col.equipped_units[slot])
        local o = uuid and col.owned_units[uuid]
        if o then
            byId[o.unit_id] = { id = o.unit_id }
            table.insert(units, byId[o.unit_id])
        end
    end
    for _, e in dealt or {} do
        if e.damage > 0 and not byId[e.id] then -- Vegito
            byId[e.id] = { id = e.id }
            table.insert(units, byId[e.id])
        end
        if byId[e.id] then
            byId[e.id].dmg, byId[e.id].lvl = math.floor(e.damage), e.level
        end
    end
    local log = Mansion.history()
    table.insert(log, 1, {
        at = os.time(),
        floor = room.floor,
        won = won,
        wave = workspace._wave_num.Value,
        time = type(result) == "table" and result.stats and math.floor(result.stats.time_taken or 0) or nil,
        hard = Game.loader().LevelData._difficulty == "Hard",
        auto = cfg.auto == true,
        resist = { physical = math.floor(room.resist.physical or 0), magic = math.floor(room.resist.magic or 0) },
        mods = room.mods,
        weather = room.weather,
        units = units,
    })
    log[LOG_MAX + 1] = nil
    writefile(logPath(), HttpService:JSONEncode(log))
end
-- What each unit did over the logged rooms: { id, rooms, won, share = its average part of the damage (nil: deals none), best }, strongest first; and the rooms won.
function Mansion.results(log)
    local by, rows, won = {}, {}, 0
    for _, e in log do
        won += e.won and 1 or 0
        local sum = 0
        for _, u in e.units do
            sum += u.dmg or 0
        end
        for _, u in e.units do
            local r = by[u.id]
            if not r then
                r = { id = u.id, rooms = 0, won = 0, best = 0, shares = 0, counted = 0 }
                by[u.id] = r
                table.insert(rows, r)
            end
            r.rooms += 1
            r.won += e.won and 1 or 0
            r.best = math.max(r.best, u.dmg or 0)
            if sum > 0 then
                r.counted += 1
                r.shares += (u.dmg or 0) / sum
            end
        end
    end
    for _, r in rows do
        r.share = r.best > 0 and r.shares / r.counted or nil
    end
    table.sort(rows, function(a, b)
        if (a.share or 0) ~= (b.share or 0) then
            return (a.share or 0) > (b.share or 0)
        end
        return a.id < b.id
    end)
    return rows, won
end
Mansion.cfg, Mansion.losses = cfg, lost
-- The room being played, else the next one, with the unit ids of its team per slot. Waits for the server once per room in the lobby.
local planned
function Mansion.preview()
    local room, col = thisRoom(), Game.collection()
    if room or Hub.mode == "match" then
        local team = {}
        for slot = 1, 6 do
            local uuid = col and (col.equipped_units[tostring(slot)] or col.equipped_units[slot])
            local o = uuid and col.owned_units[uuid]
            team[slot] = o and o.unit_id
        end
        return room, room and team, true
    end
    local pd = Game.profile()
    local t = pd and pd.level_data and pd.level_data.infinite_tower
    room = t and t.floor_reached and Mansion.room(t.floor_reached)
    if not (room and col) then
        return nil
    end
    local key = ("%d %d %s"):format(room.floor, lost(room.floor), tostring(cfg.auto))
    if not planned or planned.key ~= key then
        local picked, team = cfg.auto and pick(room, col) or nil, {}
        for slot = 1, 6 do
            local uuid = picked and picked[slot] or not picked and (col.equipped_units[tostring(slot)] or col.equipped_units[slot])
            local o = uuid and col.owned_units[uuid]
            team[slot] = o and o.unit_id
        end
        planned = { key = key, team = team }
    end
    return room, planned.team, false
end
function Mansion.keepsHotbar()
    return cfg.auto and cfg.enable
end

if Hub.mode == "match" then
    table.insert(
        Hub.connections,
        game:GetService("ReplicatedStorage").endpoints.server_to_client:WaitForChild("game_finished").OnClientEvent:Connect(function(result)
            local room = thisRoom()
            if not room then
                return
            end
            local won = type(result) == "table" and result.victory == true
            if cfg.auto then
                cfg.lost = not won and { floor = room.floor, n = lost(room.floor) + 1, early = workspace._wave_num.Value <= 9 } or nil
                if cfg.lost and cfg.lost.early then
                    cfg.slow = math.min(cfg.slow or math.huge, room.floor)
                end
                Core.save_config()
            end
            local ok, dealt = pcall(Hub.Dungeon.learnRoom, room, not cfg.auto)
            if not ok then
                Core.log("ERROR mansion damage", dealt)
            end
            local logged, err = pcall(addLog, room, result, won, ok and dealt or nil)
            if not logged then
                Core.log("ERROR mansion log", err)
            end
        end)
    )
end
return Mansion

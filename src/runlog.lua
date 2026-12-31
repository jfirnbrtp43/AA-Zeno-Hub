-- Run log: one JSON line per match in Data/runs/<UserName>.jsonl, built from game_finished; emits run_finished.
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local HttpService = game:GetService("HttpService")
local user = game:GetService("Players").LocalPlayer.Name

local RunLog = {}
local dir = Core.paths.data .. "/runs"
if not isfolder(dir) then
    makefolder(dir)
end
RunLog.file = ("%s/%s.jsonl"):format(dir, user)

-- The account's profile: the lobby service, in a match the unit service (a copy from when the server loaded).
function RunLog.profile()
    local ok, pd = pcall(Game.profile)
    if ok and pd then
        return pd
    end
    local ok2, svc = pcall(function()
        return Game.loader().load_client_service(script, "UnitServiceClient")
    end)
    return ok2 and svc and svc.session and svc.session.profile_data or nil
end

-- Proper names for ids, from the game's own data; unknown ids are made readable (star_remnant -> Star Remnant).
local cache = {}
local function data(name)
    if cache[name] == nil then
        local ok, d = pcall(Game.data, name)
        cache[name] = ok and type(d) == "table" and d or false
    end
    return cache[name] or {}
end
local CURRENCY = {
    gems = "Gems",
    gold = "Gold",
    units = "Units",
    GemsLegacy = "Legacy Gems",
    AprilCoins = "April Coins",
    HalloweenCandies = "Halloween Candies",
} -- not in the Items data
local function readable(id)
    id = tostring(id):gsub("^_+", ""):gsub("__.*$", ""):gsub("_", " "):gsub("(%l)(%u)", "%1 %2")
    return (id:gsub("(%a)([%w']*)", function(a, b)
        return a:upper() .. b
    end))
end
local function itemName(id)
    id = tostring(id)
    local d = not CURRENCY[id] and data("Items")[id]
    return CURRENCY[id] or (d and d.name) or readable(id)
end
local function unitName(id)
    local d = data("Units")[tostring(id)]
    return d and d.name or readable(id)
end
RunLog.data, RunLog.readable, RunLog.itemName, RunLog.unitName = data, readable, itemName, unitName

-- Drop payload shapes are not verified; keep them as sent, minus anything JSON cannot hold (Instances, functions).
local function plain(v, depth)
    local t = type(v)
    if t == "number" or t == "string" or t == "boolean" then
        return v
    end
    if v == nil then
        return nil
    end
    if t ~= "table" or depth > 6 then
        return tostring(v)
    end
    local out = {}
    -- keep number keys so lists stay JSON arrays
    for k, x in v do
        out[type(k) == "number" and k or tostring(k)] = plain(x, depth + 1)
    end
    return out
end

-- new_units holds unit uuids; keep the matching unit ids beside them so the log and the webhook can name the unit.
local function unit_ids(list)
    if type(list) ~= "table" then
        return nil
    end
    local out = {}
    for _, uuid in list do
        out[#out + 1] = type(uuid) == "string" and Game.unit_id(uuid) or false
    end
    return out
end

-- Portal / dungeon details come from the joiner and dungeon modules (loaded after this one, so looked up at call time); a failure leaves the field out.
local function details(mod, fn)
    local ok, r = pcall(function()
        return Hub[mod] and Hub[mod][fn]()
    end)
    return ok and plain(r, 0) or nil
end

function RunLog.record(result)
    local stats = result.stats or {}
    local ok, ld = pcall(function()
        return Game.loader().LevelData
    end)
    ld = ok and ld or {}
    local sok, stage = pcall(Game.stage, ld)
    return {
        stage = sok and stage or nil, -- Story, Raid, Challenge ... (Game.stage)
        date = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        user = user,
        mode = ld._gamemode,
        map = ld.map,
        level = ld.id,
        name = ld.name,
        difficulty = ld._difficulty,
        victory = result.victory == true,
        waves = stats.waves_completed,
        num_waves = stats.num_waves,
        time = stats.time_taken,
        kills = stats.kills,
        damage = stats.damage_dealt,
        gems = result.gem_reward,
        gold = result.gold_reward,
        xp = result.xp_reward,
        resources = plain(result.resource_reward, 0),
        item_reward = plain(result.item_reward, 0), -- id -> amount of every item the match gave (Misty Village: Scarlet Ore, Dawn Coins)
        new_units = plain(result.new_units, 0),
        new_unit_ids = unit_ids(result.new_units),
        new_items = plain(result.new_items, 0),
        first_completion = result.first_completion,
        portal = details("Joiner", "portal_info"),
        dungeon = details("Dungeon", "info"),
        -- Heaven's Stadium: Fight and Climb share the level id heavens_arena_climb; the real mode and floor are separate fields.
        arena = ld._heavens_arena_mode and { mode = ld._heavens_arena_mode, floor = ld._heavens_arena_floor } or nil,
    }
end

local unsub = Core.on("game_finished", function(result)
    if type(result) ~= "table" then
        return Core.log("runlog: game_finished without a table")
    end
    local rec = RunLog.record(result)
    local line = HttpService:JSONEncode(rec) .. "\n"
    if isfile(RunLog.file) then
        appendfile(RunLog.file, line)
    else
        writefile(RunLog.file, line)
    end
    local what = rec.arena and ("heavens_arena %s floor %s"):format(tostring(rec.arena.mode), tostring(rec.arena.floor))
        or rec.level
        or ("%s %s"):format(tostring(rec.stage), tostring(rec.map))
    Core.log("runlog:", what, rec.victory and "win" or "loss", "waves", rec.waves)
    Core.emit("run_finished", rec)
end)
table.insert(Hub.connections, { Disconnect = unsub })

return RunLog

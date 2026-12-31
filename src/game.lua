-- Game: read access to verified game data and remotes (docs/remotes.md). No actions are taken here.
local Hub = ...
local RS = game:GetService("ReplicatedStorage")
local LP = game:GetService("Players").LocalPlayer

local Game = {}

local Loader
-- Right after a teleport the game's own scripts have not required Loader yet; requiring it first
-- from our thread fails ("Cannot require a non-RobloxScript module"), so retry for up to 30 s.
function Game.loader()
    for _ = 1, 30 do
        if Loader then
            break
        end
        local ok, res = pcall(require, RS:WaitForChild("src"):WaitForChild("Loader"))
        if ok then
            Loader = res
        else
            task.wait(1)
        end
    end
    return assert(Loader, "Loader not available")
end

-- Units, Levels, Worlds, Maps, Items, Traits, Buffs, ...
-- Same early-teleport require error as Game.loader for data modules the game has not loaded yet.
function Game.data(name)
    local L = Game.loader()
    for _ = 1, 29 do
        local ok, res = pcall(L.load_data, script, name)
        if ok then
            return res
        end
        task.wait(1)
    end
    return L.load_data(script, name)
end

-- World ids of a kind ("story", "legend", "raid") in the in-game order (WorldLevelOrder, the same lists
-- Nousigi shows); worlds missing from it go last, A to Z by display name.
local ORDER_LISTS = { story = "WORLD_ORDER", legend = "LEGEND_WORLD_ORDER", raid = "RAID_WORLD_ORDER" }
function Game.world_kind(w)
    return w.legend_stage and "legend" or w.raid_world and "raid" or (w.levels and w.levels["1"] and "story") or nil
end
function Game.worlds(kind)
    local Worlds = Game.data("Worlds")
    local out, seen = {}, {}
    local ok, lists = pcall(Game.data, "WorldLevelOrder")
    for _, id in ok and lists[ORDER_LISTS[kind]] or {} do
        if Worlds[id] and Game.world_kind(Worlds[id]) == kind and not seen[id] then
            seen[id] = true
            table.insert(out, id)
        end
    end
    local rest = {}
    for id, w in Worlds do
        if not seen[id] and Game.world_kind(w) == kind then
            table.insert(rest, id)
        end
    end
    table.sort(rest, function(a, b)
        return Worlds[a].name < Worlds[b].name
    end)
    for _, id in rest do
        table.insert(out, id)
    end
    return out
end

-- Weekly Artifact stage (verified 2026-11-04: raid world with `_artifact_stage`, this week artifact_usopp_ts). Only the live week is in Worlds.
-- This week's Artifact stages, bonus stage first (update 21.5, 2026-11-22: two a week, Puppet Island is the bonus one with a guaranteed drop at 5 clears).
-- get_current_artifacts = { world_ids, bonus_world_ids, ends_at } (read live). Fallback: every world flagged _artifact_stage (all four, not only this week's).
function Game.artifact_worlds(all)
    local out, seen = {}, {}
    local ok, cur = false, nil
    if not all then
        ok, cur = pcall(Game.invoke, "get_current_artifacts")
    end
    if ok and type(cur) == "table" then
        for _, list in { cur.bonus_world_ids or {}, cur.world_ids or {} } do
            for _, id in list do
                if not seen[id] then
                    seen[id] = true
                    table.insert(out, id)
                end
            end
        end
    end
    if #out == 0 then
        for id, w in Game.data("Worlds") do
            if w._artifact_stage then
                table.insert(out, id)
            end
        end
        table.sort(out)
    end
    return out
end

-- Stage type (Nousigi's list) and map display name of a match's LevelData.
-- Verified: Story, Legend, Raid, Challenge, Daily Challenge, Infinity Mansion. From flags only (UNVERIFIED):
-- Infinite (id suffix), Portal, Dungeon Run.
Game.STAGE_TYPES = {
    "Story",
    "Infinite",
    "Legend",
    "Raid",
    "Artifact",
    "Infinity Mansion",
    "Challenge",
    "Daily Challenge",
    "Portal",
    "Dungeon Run",
    "Event",
}
function Game.stage(ld)
    if not ld then
        return
    end
    local Worlds, Maps = Game.data("Worlds"), Game.data("Maps")
    local w = ld.world and Worlds[ld.world]
    local mapName = Maps[ld.map or ""] and Maps[ld.map].name or ld._location_name
    local id = tostring(ld.id or "")
    if id == "__DAILY_CHALLENGE" then
        return "Daily Challenge", mapName
    end
    if ld._gamemode == "infinite_tower" then
        return "Infinity Mansion", mapName
    end
    if ld._gamemode == "challenge" then
        return "Challenge", w and w.name or mapName
    end
    if ld._dungeon_run then
        return "Dungeon Run", mapName
    end
    if ld._is_map_or_portal_level then
        return "Portal", mapName
    end
    if w and w.legend_stage then
        return "Legend", w.name
    end
    if w and w._artifact_stage then
        return "Artifact", w.name
    end
    if w and w._event_tower then
        return "Event", w.name
    end -- Misty Tower (update 21.5); it read as "Story" before (live log: "autoplay start Story | Misty Tower")
    if w and w.raid_world then
        return "Raid", w.name
    end
    if w then
        return id:find("_infinite$") and "Infinite" or "Story", w.name
    end
    -- No world: the current event (verified: april2_event, _gamemode "raid", Future City).
    return "Event", mapName
end

function Game.profile()
    local ok, svc = pcall(Game.loader().load_client_service, script, "LobbyServiceClient")
    return ok and svc and svc.session and svc.session.profile_data or nil
end

-- { owned_units, equipped_units } of the lobby or the match, nil while the session is not built yet.
function Game.collection()
    if Hub.mode ~= "match" then
        local pd = Game.profile()
        return pd and pd.collection
    end
    local ok, col = pcall(function()
        return Game.loader().load_client_service(script, "GUIService").session.collection.collection_profile_data
    end)
    return ok and col or nil
end

-- unit_id of an owned unit by uuid (what the end screen does with result.new_units). Lobby profile first; in a match the
-- unit service holds the same collection. nil when the unit is not (or no longer) in the collection.
function Game.unit_id(uuid)
    local pd = Game.profile()
    if not pd then
        local ok, svc = pcall(Game.loader().load_client_service, script, "UnitServiceClient")
        pd = ok and svc and svc.session and svc.session.profile_data or nil
    end
    local owned = pd and pd.collection and pd.collection.owned_units
    local u = type(owned) == "table" and owned[uuid]
    return type(u) == "table" and u.unit_id or nil
end

-- Modes that only end when the base falls: the game reports every run as a loss. r = a run log record.
function Game.endless(r)
    return r.stage == "Infinite" or r.mode == "infinite" or type(r.arena) == "table" and r.arena.mode == "survival"
end

-- Takedowns made in this match server, per unit uuid: every finished round plus the running one. The profile copy in a match never moves, not even over
-- seamless replays (live 2026-11-29). A finished round's units stand until the next one starts, so they are banked once.
local banked, isBanked, live, liveAt = {}, false, {}, -1
local function roundTakedowns()
    if os.clock() - liveAt < 0.9 then
        return live
    end
    live, liveAt = {}, os.clock()
    local folder = workspace:FindFirstChild("_UNITS")
    for _, m in folder and folder:GetChildren() or {} do
        local st = m:FindFirstChild("_stats")
        local id, td = st and st:FindFirstChild("uuid"), st and st:FindFirstChild("takedown_count")
        if id and td then
            live[id.Value] = (live[id.Value] or 0) + (tonumber(td.Value) or 0)
        end
    end
    return live
end
function Game.takedowns(uuid)
    if Hub.mode ~= "match" or not uuid then
        return 0
    end
    return (banked[uuid] or 0) + (isBanked and 0 or roundTakedowns()[uuid] or 0)
end
if Hub.mode == "match" then
    table.insert(
        Hub.connections,
        {
            Disconnect = Hub.Core.on("game_finished", function()
                if isBanked then
                    return
                end
                liveAt = -1
                for id, n in roundTakedowns() do
                    banked[id] = (banked[id] or 0) + n
                end
                isBanked = true
            end),
        }
    )
    task.spawn(function()
        local d = workspace:WaitForChild("_DATA", 60)
        local fin = d and d:WaitForChild("GameFinished", 60)
        if fin then
            table.insert(
                Hub.connections,
                fin.Changed:Connect(function(v)
                    if v then
                        return
                    end
                    isBanked = false
                    -- Seamless replay: the match restarts in place and nothing reloads. Per-match state is reset on this event.
                    Hub.Core.emit("match_restarted")
                end)
            )
        end
    end)
end

function Game.remote(name)
    -- Endpoints replicate a moment after the match place loads.
    return RS:WaitForChild("endpoints"):WaitForChild("client_to_server"):WaitForChild(name, 30)
end

function Game.invoke(name, ...)
    return Game.remote(name):InvokeServer(...)
end

local function value(parent, name)
    local v = parent and parent:FindFirstChild(name)
    return v and v.Value
end

-- Match-only values are nil in the lobby.
function Game.state()
    local base = workspace:FindFirstChild("_BASES")
    local hum = base
        and base:FindFirstChild("player")
        and base.player:FindFirstChild("base")
        and base.player.base:FindFirstChild("fake_unit")
        and base.player.base.fake_unit:FindFirstChild("Humanoid")
    local level = Hub.mode == "match" and Game.loader().LevelData
    return {
        money = value(LP:FindFirstChild("_stats"), "resource"),
        wave = value(workspace, "_wave_num"),
        wave_time = value(workspace, "_wave_time"),
        last_wave = value(workspace, "_is_last_wave"),
        hp = hum and hum.Health,
        max_hp = hum and hum.MaxHealth,
        level = level and level.id,
    }
end

-- Prices and ranges, the game's own formulas (UnitServiceCore.calculate_spawn_cost_multiplier / calculate_upgrade_cost_multiplier). The scales are in
-- _DATA.GameModifiers; _DATA.LevelModifiers has the same names but stayed 1 while the real cost scale was 0.7 (read live 2026-12-23).
function Game.modifier(name)
    local d = workspace:FindFirstChild("_DATA")
    return value(d and d:FindFirstChild("GameModifiers"), name) or 1
end
-- Idol standing: the game sets this on the player and no cost scale goes above 1 (High Cost negated).
local function negated()
    return (LP:GetAttribute("_negate_high_cost") or 0) > 0
end
local function costScale(mul)
    local v = Game.modifier("player_cost_scale") * mul
    return math.max(0, negated() and math.min(v, 1) or v)
end
function Game.spawnScale()
    return costScale(1)
end
function Game.upgradeScale(u)
    return costScale(value(u:FindFirstChild("_stats"), "upgrade_cost_multiplier") or 1)
end -- per unit: Idol's upgrade discount is in it
function Game.highCost()
    return Game.spawnScale() > 1
end -- costs are raised right now (false once Idol stands)

return Game

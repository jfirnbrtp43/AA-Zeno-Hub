-- Stadium Charms Automation: Auto Equip Best Charms (respecting MAX_EQUIPPED = 3, unique_equip, max_equip, roll quality & team elements)
-- + safe Auto Delete low-rarity Stadium charms (never equipped, never locked, never Secret/Mythic).
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local Charms = {}

local cfg = Core.config.charms or {}
Core.config.charms = cfg
if cfg.autoEquip == nil then
    cfg.autoEquip = false
end
if cfg.preset == nil then
    cfg.preset = "Farm" -- "Farm" | "Survival"
end
if cfg.autoDelete == nil then
    cfg.autoDelete = false
end
cfg.deleteRarities = cfg.deleteRarities or { Rare = true }

Charms.cfg = cfg
Charms.status = "Ready"

local MAX_SLOTS_FALLBACK = 3

-- Base priority weights per preset (higher = better). Roll quality r (0..1) scales each by (0.85 + 0.30 * r).
local WEIGHTS = {
    Farm = {
        arena_scarlet_thread = 100, -- +Phantom Page & Zombified Boss Portal chance + Crit
        arena_black_cat_anklet = 86, -- up to -24% SPA (max_equip = 2)
        arena_divination_glass = 80, -- +32-48% DMG & Range (boosted +25 if element matches team!)
        arena_thief_bookmark = 78, -- revives killed elites to fight
        arena_overripe_fruit = 72, -- +32-48% Boss & Elite DMG
        arena_clockwork_round = 68, -- active 6-9s freeze
        arena_soulcatcher_lantern = 62, -- explosive zombie every 7s
        arena_joker_card = 56, -- +2 shield pop + Armored DMG
        arena_floor_badge = 50, -- starting & clean-wave cash
        arena_last_stand_round = 44, -- revive at 15-25% HP
        arena_vip_card = 36, -- upgrade discount
        arena_threadstitch_gloves = 28, -- wall/decoy HP
        arena_gilded_clock_hand = 20, -- heal on elite kill
    },
    Survival = {
        arena_black_cat_anklet = 100, -- -24% SPA (max_equip = 2)
        arena_clockwork_round = 94, -- active global freeze
        arena_scarlet_thread = 90, -- +Crit Chance & Crit DMG + Portal chance
        arena_overripe_fruit = 86, -- +Boss & Elite DMG
        arena_divination_glass = 82, -- +DMG & Range (boosted +25 if element matches team!)
        arena_last_stand_round = 78, -- revive + stun
        arena_thief_bookmark = 74, -- revived elite
        arena_soulcatcher_lantern = 68,
        arena_joker_card = 60,
        arena_threadstitch_gloves = 52, -- wall/decoy HP matters in Survival
        arena_floor_badge = 42,
        arena_vip_card = 34,
        arena_gilded_clock_hand = 24,
    },
}

local SAFE_DELETE_RARITIES = { Rare = true, Epic = true, Legendary = true }

local function getService(kind, name)
    local ok, L = pcall(Game.loader)
    if not (ok and L) then
        return nil
    end
    local fn = kind == "core" and L.load_core_service or L.load_client_service
    local ok2, svc = pcall(fn, script, name)
    return ok2 and svc or nil
end

local function getData(name)
    local ok, d = pcall(Game.data, name)
    return ok and d or {}
end

local function getSession()
    local gui = getService("client", "GUIService")
    return gui and gui.session or nil
end

function Charms.maxSlots()
    local hac = getService("core", "HeavensArenaCore")
    return (hac and hac.MAX_EQUIPPED) or MAX_SLOTS_FALLBACK
end

function Charms.equippedUuids()
    local pd = Game.profile and Game.profile()
    if not pd then
        local s = getSession()
        pd = s and s.profile_data
    end
    local ha = pd and pd._heavens_arena
    return (ha and ha.e) or {}
end

function Charms.ownedCharms()
    local s = getSession()
    local inv = (Game.profile and Game.profile() and Game.profile().inventory)
        or (s and s.inventory and s.inventory.inventory_profile_data)
    local Items = getData("Items")
    local out = {}
    if not (inv and inv.unique_items) then
        return out
    end
    for _, it in inv.unique_items do
        local def = Items[it.item_id]
        if def and def.item_group == "Arena Charms" then
            local cd = it._unique_item_data and it._unique_item_data._arena_charm or {}
            table.insert(out, {
                uuid = it.uuid,
                item_id = it.item_id,
                name = def.name or it.item_id,
                rarity = def.rarity or "Rare",
                unique_equip = def.unique_equip == true,
                max_equip = def.max_equip,
                locked = it._locked == true,
                roll = type(cd.r) == "number" and cd.r or 0.5,
                element = cd.el or cd.element,
            })
        end
    end
    return out
end

-- Score one Arena Charm given preset and team elements set (e.g. { fire_damage = true })
function Charms.score(charm, preset, teamElements)
    local tbl = WEIGHTS[preset or cfg.preset] or WEIGHTS.Farm
    local base = tbl[charm.item_id] or 15
    if charm.item_id == "arena_divination_glass" and charm.element and teamElements then
        local elKey = tostring(charm.element):lower()
        local match = teamElements[elKey] or teamElements[elKey .. "_damage"]
        base += match and 25 or -25
    end
    local r = math.clamp(charm.roll or 0.5, 0, 1)
    return base * (0.85 + 0.30 * r)
end

-- Plan optimal Stadium Charm loadout across maxSlots (3), enforcing unique_equip (max 1) and max_equip (e.g. 2).
function Charms.planEquip(owned, currentSlots, opts)
    opts = opts or {}
    local maxSlots = opts.maxSlots or Charms.maxSlots()
    local preset = opts.preset or cfg.preset
    local teamElems = opts.teamElements

    local eqSet = {}
    for _, uuid in currentSlots or {} do
        if uuid then
            eqSet[uuid] = true
        end
    end

    local scored = {}
    for _, c in owned do
        local sc = Charms.score(c, preset, teamElems) + (eqSet[c.uuid] and 1e-4 or 0)
        table.insert(scored, { charm = c, score = sc })
    end
    table.sort(scored, function(a, b)
        return a.score > b.score
    end)

    local picks, countById = {}, {}
    for _, entry in scored do
        if #picks >= maxSlots then
            break
        end
        local c = entry.charm
        local used = countById[c.item_id] or 0
        local cap = c.unique_equip and 1 or c.max_equip
        if not cap or used < cap then
            countById[c.item_id] = used + 1
            table.insert(picks, c)
        end
    end

    -- Preserve slot positions for charms that stay equipped so we minimize remote calls
    local wantByUuid = {}
    for _, c in picks do
        wantByUuid[c.uuid] = c
    end
    local target = {} -- [slot] = charm
    local placed = {}
    for slot = 1, maxSlots do
        local cur = currentSlots and currentSlots[slot]
        if cur and wantByUuid[cur] then
            target[slot] = wantByUuid[cur]
            placed[cur] = true
        end
    end
    for _, c in picks do
        if not placed[c.uuid] then
            for slot = 1, maxSlots do
                if not target[slot] then
                    target[slot] = c
                    placed[c.uuid] = true
                    break
                end
            end
        end
    end

    local actions = {}
    for slot = 1, maxSlots do
        local cur = currentSlots and currentSlots[slot]
        local want = target[slot] and target[slot].uuid or nil
        if cur ~= want then
            table.insert(actions, { slot = slot, uuid = want, name = target[slot] and target[slot].name or "None" })
        end
    end

    return { picks = picks, target = target, actions = actions, maxSlots = maxSlots }
end

-- Plan safe deletions: only rarities enabled in deleteRarities (never Secret/Mythic), never equipped, never locked.
function Charms.planDelete(owned, currentSlots, opts)
    opts = opts or {}
    local rarities = opts.deleteRarities or cfg.deleteRarities or {}
    local eqSet = {}
    for _, uuid in currentSlots or {} do
        if uuid then
            eqSet[uuid] = true
        end
    end
    local out = {}
    for _, c in owned do
        if SAFE_DELETE_RARITIES[c.rarity] and rarities[c.rarity] and not eqSet[c.uuid] and not c.locked then
            table.insert(out, c)
        end
    end
    return out
end

local busy = false
function Charms.applyEquip(opts)
    if busy then
        return false, "busy"
    end
    busy = true
    local ok, n = pcall(function()
        local owned = Charms.ownedCharms()
        local cur = Charms.equippedUuids()
        local teamElems
        if Hub.Gameplay and Hub.Gameplay.analyzeTeam then
            local okT, prof = pcall(Hub.Gameplay.analyzeTeam)
            if okT and prof then
                teamElems = prof.elements
            end
        end
        local plan = Charms.planEquip(owned, cur, { preset = opts and opts.preset or cfg.preset, teamElements = teamElems })
        if #plan.actions == 0 then
            Charms.status = "Charms optimal"
            return 0
        end
        for _, a in plan.actions do
            Charms.status = string.format("Slot %d -> %s", a.slot, a.name)
            Core.log("charms: equip slot", a.slot, a.name, tostring(a.uuid))
            pcall(Game.invoke, "arena_charm_equip", a.slot, a.uuid)
            task.wait(0.35)
        end
        Charms.status = string.format("Equipped %d charm(s)", #plan.actions)
        return #plan.actions
    end)
    busy = false
    if not ok then
        Charms.status = "Error: " .. tostring(n)
        Core.log("ERROR charms applyEquip:", n)
        return false, n
    end
    return true, n
end

function Charms.applyDelete()
    if busy then
        return false, "busy"
    end
    busy = true
    local ok, n = pcall(function()
        local owned = Charms.ownedCharms()
        local cur = Charms.equippedUuids()
        local toDel = Charms.planDelete(owned, cur)
        if #toDel == 0 then
            return 0
        end
        local uuids = {}
        for _, c in toDel do
            table.insert(uuids, c.uuid)
        end
        Core.log("charms: deleting", #uuids, "low-rarity charms")
        pcall(Game.invoke, "delete_unique_items", uuids)
        Charms.status = string.format("Deleted %d weak charm(s)", #uuids)
        return #uuids
    end)
    busy = false
    if not ok then
        Core.log("ERROR charms applyDelete:", n)
        return false, n
    end
    return true, n
end

-- ---- UI controls (attached to Stadium tab so eventpages.lua can place them in a card) ------------------------------
local Tabs = Hub.UI and Hub.UI.Tabs
if Tabs and Tabs.Stadium then
    local box = Tabs.Stadium:AddRightGroupbox("Stadium Charms", "sparkles")
    box:AddToggle("StadiumAutoCharms", {
        Text = "Auto Equip Best Charms",
        Tooltip = "Automatically equips your best 3 Stadium Charms (respecting Secret unique_equip and max_equip limits).",
        Default = cfg.autoEquip,
        Callback = function(v)
            cfg.autoEquip = v
            Core.save_config()
        end,
    })
    box:AddDropdown("StadiumCharmPreset", {
        Text = "Charm Priority",
        Tooltip = "Farm prioritizes Scarlet Fate Thread + Black Cat Anklet; Survival prioritizes SPA + Clockwork Round + Boss DMG.",
        Values = { "Farm", "Survival" },
        Default = cfg.preset,
        Callback = function(v)
            cfg.preset = v
            Core.save_config()
        end,
    })
    box:AddToggle("StadiumDelCharms", {
        Text = "Auto Delete Weak Charms",
        Tooltip = "Deletes unequipped, unlocked Stadium Charms of the selected rarities in the lobby (never Secret or Mythic).",
        Default = cfg.autoDelete,
        Callback = function(v)
            cfg.autoDelete = v
            Core.save_config()
        end,
    })
    box:AddDropdown("StadiumDelRarity", {
        Text = "Delete Charm Rarities",
        Tooltip = "Rarities that Auto Delete Weak Charms may remove (Secret and Mythic are always protected).",
        Values = { "Rare", "Epic", "Legendary" },
        Multi = true,
        Default = cfg.deleteRarities,
        Callback = function(map)
            cfg.deleteRarities = {}
            for k, v in map do
                if v and SAFE_DELETE_RARITIES[k] then
                    cfg.deleteRarities[k] = true
                end
            end
            Core.save_config()
        end,
    })
    box:AddButton("Equip Best Charms Now", function()
        task.spawn(function()
            Charms.applyEquip()
        end)
    end)
end

-- Background lobby loop
if Hub.mode == "lobby" then
    task.spawn(function()
        task.wait(6)
        while getgenv().ZenoHub == Hub do
            if cfg.autoEquip then
                Charms.applyEquip()
            end
            if cfg.autoDelete then
                Charms.applyDelete()
            end
            task.wait(12)
        end
    end)
end

return Charms

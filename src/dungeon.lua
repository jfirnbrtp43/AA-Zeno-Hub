-- Dungeon Run after the 2026-12-31 rework (docs/features/dungeon-rework.md): 3 floors, each a map of rooms, a boss ends a floor.
-- Everything is remotes on the "view" the server pushes. Dungeon.decide(view) says what to do next and touches nothing (tested offline);
-- Dungeon.next_room() carries it out until a fight has to be entered. Lobby: the joiner calls it. Match: this module does, after game_finished.
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local env = getgenv()
local function alive()
    return env.ZenoHub == Hub
end
local function set(list)
    local s = {}
    for _, v in list do
        s[v] = true
    end
    return s
end

local joiner = Core.config.joiner or {}
Core.config.joiner = joiner
local cfg = joiner.dungeon or {}
joiner.dungeon = cfg
-- settings of the old dungeon (20 depths, room flags, shop presets): nothing reads them any more
for _, k in
    {
        "rooms",
        "room_preset",
        "buy",
        "buy_order",
        "preset",
        "decline",
        "shrine",
        "chest_depth",
        "chest_end",
        "depth",
        "run_lost",
        "run_spent",
        "run_loot_spent",
        "pending_chests",
    }
do
    cfg[k] = nil
end
local DEPTHS = "Depths Run" -- a run built for the leaderboard: damage only, no curse that is felt in a fight
local STYLES = { "Luck First", "Power First", DEPTHS }
local defaults = {
    enable = false,
    start = false,
    need_key = true,
    style = STYLES[1],
    depths = false, -- plays the saved Depths run before any other
    skip = {}, -- room type -> true
    tries = 3, -- losses before an optional room is left out
    -- curses that take units, traits or buffs away, or triple the enemies' health
    avoid = set({
        "_curse_adaptation",
        "_curse_solitude",
        "_curse_isolation",
        "_curse_super_banishment",
        "_curse_super_exhaustion",
        "_curse_super_purity",
        "_curse_super_warding",
        "_curse_super_health",
        "_curse_repulsion",
        "_curse_lost", -- hides room types: shops are left too early, cursed rooms cannot be seen
    }),
    losses = {}, -- "floor:room" -> losses of this run
    swap = false, -- a team per room, from the ranked choices below
    auto = true, -- the damage units and the buffer are worked out per room (src/roompower.lua); off = the element lists below
    log = {}, -- finished rooms, newest first (Room Log page)
    -- list -> { 1st, 2nd, 3rd unit id }, "" = none
    picks = { physical = { "erwin", "", "" }, magic = { "leafa_evolved", "wendy", "" } },
}
for k, v in defaults do
    if cfg[k] == nil then
        cfg[k] = type(v) == "table" and table.clone(v) or v
    end
end
if not cfg.repulsion then -- added to the avoided curses after it cost a run (2026-12-31); saved lists get it once
    cfg.repulsion, cfg.avoid._curse_repulsion = true, true
end
if not cfg.lost then -- the same for Curse of the Lost
    cfg.lost, cfg.avoid._curse_lost = true, true
end
-- cfg.cycle: this run was entered by a Cycle Farmer step, which ignores the mode's own switch; the lobby load clears it.
if Hub.mode == "lobby" then
    cfg.cycle = nil
end
local function running()
    return cfg.enable or cfg.cycle == true
end

local Dungeon = {}
local MUST_TRIES = 10 -- losses in the same room before the run waits for the user (a boss or the way to it)

-- ---- what a treasure is worth -----------------------------------------------------------------------------------------------------------------------------
local RARITY = { Rare = 1, Epic = 2, Legendary = 4, Mythic = 7, Secret = 9 }
local LUCK = { hook = 0.2, hook2 = 0.4, genie_lamp = 0.75 } -- the client data has the amounts only as text
local LUCK_MAX = 2.3
local LOOT = { genie_lamp = 20, philospher_stone = 18, hook2 = 16, moon_fragment = 14, hook = 12 }
local SPECIAL = { golden_key = 19, extra_keys = 9, stolen_page = 9, soul_orb = 8, fortune_slips = 6, gold_branch = 0.5, periapt = 0.5 }
-- only useful to a team that burns, bleeds, poisons, stuns, summons, stands on hills or crits
local NICHE = set({
    "oil_flask",
    "salt_pouch",
    "gas_canister",
    "demon_horn",
    "summon_scroll",
    "binding_chains",
    "war_banner",
    "axe",
    "axe_legendary",
    "tango_bead",
})

local Items
local function items()
    Items = Items or Game.data("DungeonRunItems")
    return Items
end
function Dungeon.value(id, owned)
    local it = items()[id]
    if not it then
        return 1 -- "?": hidden by the Curse of Blindness
    end
    if it.no_copies and table.find(owned, id) then
        return 0
    end
    local loot = LOOT[id]
    if LUCK[id] then
        local luck = 0
        for _, o in owned do
            luck += LUCK[o] or 0
        end
        if luck >= LUCK_MAX then
            return 0
        end
    end
    if loot then
        return cfg.style == DEPTHS and loot / 100 or cfg.style == "Power First" and loot / 4 or loot
    end
    return SPECIAL[id] or Dungeon.gain(id, owned) or (RARITY[it.rarity] or 1) * (NICHE[id] and 0.4 or 1)
end
local function best(ids, owned, allowed)
    local at, top
    for i, id in ids do
        if type(id) == "table" then
            id = id.id or id.item
        end
        local v = (not allowed or allowed(i)) and Dungeon.value(id, owned)
        if v and (not top or v > top) then
            at, top = i, v
        end
    end
    return at, top
end

-- ---- which room is next -----------------------------------------------------------------------------------------------------------------------------------
-- Lower goes first. Rooms that make the team stronger come early, curses late, so fewer fights carry them. The shop closes for good when it is left
-- (first live run: entered with 0 coins), so it waits until no other open room is left; then the locked rooms, whose keys it sells; then the boss.
local RANK = {
    crossroads = 1,
    star = 2,
    treasure = 10,
    coin_room = 11,
    key_room = 11,
    fight = 12,
    rare_chest_room = 13,
    chest_room = 14,
    lost = 15,
    forge = 16,
    secret = 18,
    shop = 50,
    vault = 21,
    lotus = 22,
    shrine = 40,
    cursed = 45,
    boss = 999,
}
local LOCKED = 50 -- added while a room needs keys: after the shop
local ROOM_NAME = {
    treasure = "Treasure Room",
    coin_room = "Coin Room",
    key_room = "Key Room",
    fight = "Battle Room",
    rare_chest_room = "Rare Chest Room",
    chest_room = "Normal Chest Room",
    forge = "Forge",
    secret = "Secret Room",
    shop = "Shop",
    vault = "Vault",
    lotus = "Lotus Garden",
    shrine = "Shrine",
    cursed = "Cursed Room",
    star = "Star Room",
    boss = "Floor Boss",
    crossroads = "Crossroads",
    lost = "Hidden Room",
}
local function lossKey(v, room)
    return v.floor .. ":" .. tostring(room.id)
end
local function fights(room)
    return room.difficulty ~= nil or room.type == "lost"
end
local function lootScore(room)
    local l = room.loot or {}
    local chests = cfg.style == DEPTHS and 0.1 or 1
    return ((l.rare or 0) * 5 + (l.treasure or 0) * 3) * chests
        + (l.keys or 0) * 2
        + (l.coins or 0) / 150
        + ((l.item or l.items) and 4 or 0)
end
-- Crossroads: the side with the better loot. The other one locks, a Room Key opens it later.
local function betterSides(v)
    local sum, pickSide = {}, {}
    for _, r in v.rooms do
        if r.path == "open" and r.side and not r.cleared then
            sum[r.crossroads] = sum[r.crossroads] or {}
            local s = sum[r.crossroads]
            s[r.side] = (s[r.side] or 0) + lootScore(r)
        end
    end
    for c, sides in sum do
        for side, n in sides do
            local cur = pickSide[c]
            if not cur or n > sides[cur] or n == sides[cur] and tostring(side) < tostring(cur) then
                pickSide[c] = side
            end
        end
    end
    return pickSide
end
local HALVES = { _curse_mage = "_curse_warrior", _curse_warrior = "_curse_mage" } -- both together: no attack type is left at full damage
local function curseOk(id, active)
    if id and cfg.style == DEPTHS then
        local c = Game.data("DungeonRunCurses")[id]
        if not c or c.kind ~= "meta" or id == "_curse_blindness" then
            return false
        end
    end
    return id == nil or not cfg.avoid[id] and not (HALVES[id] and table.find(active or {}, HALVES[id]))
end

-- Next step for a view: { call = { remote, args... } } | { enter = room } | { stop = reason }. `blocked`: steps the server just refused.
function Dungeon.decide(v, blocked)
    blocked = blocked or {}
    local owned, coins, keys = v.items or {}, v.coins or 0, v.keys or 0
    local function step(...)
        local key = table.concat({ tostring((...)), tostring((select(2, ...))), tostring((select(3, ...))) }, " ")
        return not blocked[key] and { call = { ... }, key = key } or nil
    end
    if v.depths and not cfg.depths then
        return { stop = "in the depths" }
    end
    if v.treasury then -- Key of Babylon: two of the Mythic treasures
        local top, id
        for _, r in v.rooms do
            local it = r.type == "treasury" and not r.cleared and r.loot and r.loot.item
            local n = it and Dungeon.value(it, owned)
            if n and (not top or n > top) then
                top, id = n, it
            end
        end
        return id and step("dungeon_run_choose", id) or { stop = "treasury" }
    end
    if v.choose then
        local i = v.choose.offers and best(v.choose.offers, owned)
        return i and step("dungeon_run_choose", i) or { stop = "a treasure choice is open" }
    end
    for _, r in v.rooms do
        if r.shop then
            local n, list, top = #(r.shop.items or {}), {}, nil
            for i, it in r.shop.items or {} do
                table.insert(list, { row = i, price = it.price, bought = it.bought, value = Dungeon.value(it.id, owned) })
            end
            local need = 0
            for _, o in v.rooms do
                if o.locked and not o.free and not o.cleared and not cfg.skip[o.type] then
                    need += o.keys or 1
                end
            end
            for i, k in r.shop.keys or {} do
                table.insert(list, { row = n + i, price = k.price, bought = k.bought, value = need > keys and 11 or 0 })
            end
            -- the set of offers worth the most for the coins; the best one of it is bought first. Coins are worth nothing after the last floor.
            local least, open = v.floor >= v.floors and 0.01 or 1, {}
            for _, o in list do
                o.step = not o.bought and o.price <= coins and o.value >= least and step("dungeon_run_buy", r.id, o.row)
                if o.step then
                    table.insert(open, o)
                end
            end
            local most, spent = 0, 0
            for mask = 1, 2 ^ #open - 1 do
                local value, price, first = 0, 0, nil
                for i, o in open do
                    if bit32.btest(mask, 2 ^ (i - 1)) then
                        value += o.value
                        price += o.price
                        first = (not first or o.value > first.value) and o or first
                    end
                end
                if price <= coins and (value > most or value == most and price < spent) then
                    most, spent, top = value, price, first
                end
            end
            return top and top.step or step("dungeon_run_leave_shop") or { stop = "shop" }
        end
    end
    -- treasures won, still to be picked (a shrine's deal waits for its turn below)
    for _, r in v.rooms do
        if r.pick and r.type ~= "shrine" then
            local s = step("dungeon_run_pick", r.id, (best(r.pick, owned)))
            if s then
                return s
            end
        end
    end
    if v.boss_cleared then
        if v.floor < v.floors or v.depths then
            return step("dungeon_run_next_floor") or { stop = "next floor refused" }
        end
        local c = v.chests or {}
        for _, rare in { true, false } do
            if (rare and c.rare or not rare and c.treasure or 0) > 0 then
                return { call = { "dungeon_run_open_chest", rare or nil }, key = "chest", chest = true }
            end
        end
        return step("dungeon_run_leave") or { stop = "leave refused" }
    end
    -- treasures that are used by hand
    if table.find(owned, "golden_key") then
        local s = step("dungeon_run_use", "golden_key")
        if s then
            return s
        end
    end
    if table.find(owned, "stolen_page") then
        local copy = {}
        for _, id in owned do
            local it = items()[id]
            if it and it.rarity ~= "Secret" and not it.no_copies then
                table.insert(copy, id)
            end
        end
        local i, top = best(copy, owned)
        local s = i and top >= 4 and step("dungeon_run_use", "stolen_page", copy[i])
        if s then
            return s
        end
    end
    if table.find(owned, "soul_orb") then -- below Mythic only; not while it would swallow luck treasures
        local low, luck = 0, 0
        for _, id in owned do
            local it = items()[id]
            if it and it.rarity ~= "Mythic" and it.rarity ~= "Secret" then
                low += 1
                luck += LOOT[id] and 1 or 0
            end
        end
        local s = low >= 4 and (luck == 0 or cfg.style ~= STYLES[1]) and step("dungeon_run_use", "soul_orb")
        if s then
            return s
        end
    end

    local sides = betterSides(v)
    local list = {}
    for _, r in v.rooms do
        local rank = RANK[r.type]
        local lockedPath = r.type == "empty" and r.locked
        if r.type == "unknown" or r.cleared and not lockedPath or not (rank or lockedPath) then
            continue
        end
        if cfg.skip[r.type] and r.type ~= "boss" and r.type ~= "crossroads" then
            -- a skipped shrine still has to be turned down: it can stand on the way to the boss
            if r.type ~= "shrine" then
                continue
            end
        end
        if r.path == "open" and r.side ~= sides[r.crossroads] then
            continue
        end
        if r.type == "forge" and r.loot and r.loot.upgrades == 0 then
            continue
        end
        if r.type == "cursed" and not curseOk(r.curses and r.curses[1], v.curses) then
            continue
        end
        if r.locked then
            if not r.free and keys < (r.keys or 1) then
                continue
            end
            rank = (rank or 15) + LOCKED
        end
        local lost = cfg.losses[lossKey(v, r)] or 0
        -- a Depths floor is three bosses of the same difficulty, one is enough: the one our best team is strongest in, a lost one a little later
        local score = v.depths and Dungeon.strengthIn(v, r) - 0.3 * lost or lootScore(r)
        table.insert(list, { room = r, rank = rank, score = score, hard = r.difficulty or 0, lost = lost })
    end
    table.sort(list, function(a, b)
        if a.rank ~= b.rank then
            return a.rank < b.rank
        end
        if a.score ~= b.score then
            return a.score > b.score
        end
        if a.hard ~= b.hard then
            return a.hard < b.hard
        end
        return tostring(a.room.id) < tostring(b.room.id)
    end)
    -- rooms lost too often are left out; the way to the boss is tried on when nothing else is left
    for _, limit in { cfg.tries, MUST_TRIES } do
        for _, c in list do
            local r = c.room
            if c.lost >= (r.type == "boss" and MUST_TRIES or limit) then
                continue
            end
            local s
            if r.locked then
                s = step("dungeon_run_unlock", r.id)
            elseif r.type == "shrine" and r.pick then
                local i = not cfg.skip.shrine
                    and best(r.pick, owned, function(n)
                        return curseOk(r.curses and r.curses[n], v.curses)
                    end)
                s = i and step("dungeon_run_pick", r.id, i) or step("dungeon_run_skip", r.id)
            elseif fights(r) then
                s = not blocked["enter " .. tostring(r.id)] and { enter = r } or nil
            else
                s = step("dungeon_run_enter", r.id)
            end
            if s then
                return s
            end
        end
    end
    return { stop = #list > 0 and "lost too often" or "no room to enter" }
end

-- ---- the team for a room ----------------------------------------------------------------------------------------------------------------------------------
-- User (2026-12-31): Bulby, C.E.O., two damage units for the boosted elements, a support and the buffer that fits their attack type. Every slot has
-- ranked choices; a banned or missing unit is replaced by the next one. Farm units are exempt from bans (UnitServiceCore.is_type_blocked).
local ELEMENTS = { "fire", "water", "lightning", "air", "ice", "light", "dark" }
local SHOWN = { water = "aqua", lightning = "storm", ice = "rose" } -- the names players see
local BULBY, CEO = "bulma", "speedwagon"
local function short(damageType)
    return (tostring(damageType):gsub("_damage$", ""))
end
local function boosts(room)
    local out = {}
    for i, w in room.weak_against or {} do
        table.insert(out, { element = short(w.damage_type), amp = w.amplification or 1, i = tonumber(i) or 0 })
    end
    table.sort(out, function(a, b)
        if a.amp ~= b.amp then
            return a.amp > b.amp
        end
        return a.i < b.i
    end)
    return out
end
local function hasElement(u, element)
    return (u._secondary_damage_types or {})[element .. "_damage"] == true
end
local view -- the run as the server last sent it
local kept = { at = -math.huge } -- Auto Team's last answer
-- The run's curses as a set, with the one a Cursed Room brings itself.
local function cursesIn(room)
    local s = set(view and view.curses or {})
    if room.type == "cursed" and room.curses and room.curses[1] then
        s[room.curses[1]] = true
    end
    return s
end
-- ---- how much stronger a treasure makes the user's own teams ----------------------------------------------------------------------------------------------
-- Treasures that help all units alike, as the logarithm of the team's damage: gains add up, so two offers can be compared with one.
-- The weights for range, bosses, abilities and the outer range are estimates.
local FLAT = {
    damage = true,
    attack_cooldown = true,
    range = true,
    active_attack_cooldown = true,
    _dmg_core_mul_bosses = true,
    _dmg_core_mul_far = true,
    enemy_speedup = true,
    _HIT_POISON = true,
    _HIT_BLEED = true,
}
local TEAM = { summon_boost = true, unit_cost = true, hill_stat = true } -- counted by Power.carry, like the damage types and crits
local function effects(id)
    local core = Game.loader().load_core_service(script, "DungeonServiceCore")
    local it = core and core.run_item and core.run_item(id)
    return it, it and it.effects or {}
end
local function flat(ids)
    local n, curses = {}, #(view and view.curses or {})
    for _, id in ids do
        local it, list = effects(id)
        for _, e in list do
            local k = e.type == "enemy_speedup" and e.type or e.total or e.stat
            if FLAT[k] and e.type ~= "hill_stat" then
                n[k] = (n[k] or 0) + (e.amount or 0)
            end
        end
        if id == "cursed_relic" and it then
            n.damage = (n.damage or 0) + (it.amount or 0) * curses
        elseif id == "weak_scroll" and it then
            n.boost = (n.boost or 0) + (it.amount or 0)
        end
    end
    local function up(k, w)
        return math.log(1 + (n[k] or 0) * (w or 1))
    end
    local function less(k, most, w) -- a cooldown or speed that is cut, up to the game's limit
        return -math.log(1 - math.min(-(n[k] or 0), most)) * (w or 1)
    end
    return up("damage")
        + up("range", 0.25)
        + up("boost")
        + up("_dmg_core_mul_bosses", cfg.style == DEPTHS and 0.6 or 0.3)
        + up("_dmg_core_mul_far", 0.5)
        + up("_HIT_POISON")
        + up("_HIT_BLEED")
        + less("attack_cooldown", 0.6)
        + less("active_attack_cooldown", 0.6, 0.25)
        + less("enemy_speedup", 0.5)
end
-- Logarithm of the best team's strength in a room, for a run other than the shown one too; nil without Auto Team.
local function teamScore(v, room)
    if not (cfg.auto and Hub.RoomPower) then
        return nil
    end
    local realView, realKept = view, kept
    view = v
    local ok, _, _, score = pcall(function()
        return Dungeon.team(room, Game.collection().owned_units)
    end)
    view, kept = realView, realKept
    return ok and score and score > 0 and math.log(score) or nil
end
-- The best team's strength with these treasures: without a boost and in up to 3 of the floor's open fights.
local strengths = { at = -math.huge }
local function strengthWith(ids)
    if os.clock() - strengths.at > 60 then
        strengths = { at = os.clock() }
    end
    local rooms, names = { {} }, {}
    for _, r in view.rooms or {} do
        if #rooms < 4 and not r.cleared and #(r.weak_against or {}) > 0 then
            table.insert(rooms, r)
            table.insert(names, tostring(r.id))
        end
    end
    local sorted = table.clone(ids)
    table.sort(sorted)
    local key = table.concat(
        { tostring(view.floor), table.concat(names, ","), table.concat(view.curses or {}, ","), table.concat(sorted, ",") },
        "|"
    )
    if strengths[key] == nil then
        local with, sum, n = table.clone(view), 0, 0
        with.items = ids
        for _, r in rooms do
            local score = teamScore(with, r)
            if score then
                sum, n = sum + score, n + 1
            end
        end
        strengths[key] = n > 0 and sum / n or false
    end
    return strengths[key]
end
-- A Depths boss for our best team; without Auto Team only the size of the room's boost.
local bosses = { at = -math.huge }
function Dungeon.strengthIn(v, r)
    if os.clock() - bosses.at > 60 then
        bosses = { at = os.clock() }
    end
    local key = lossKey(v, r) .. ":" .. tostring(cfg.losses[lossKey(v, r)] or 0)
    if not bosses[key] then
        local amp = 1
        for _, w in r.weak_against or {} do
            amp = math.max(amp, w.amplification or 1)
        end
        bosses[key] = teamScore(v, r) or math.log(amp)
    end
    return bosses[key]
end
-- A saved Depths run as a whole: { items, curses }.
local function runStrength(run)
    local v = { items = run.items or {}, curses = run.curses or {}, rooms = {}, floor = 0 }
    local realView = view
    view = v
    local ok, n = pcall(flat, v.items)
    view = realView
    return (ok and n or 0) + (teamScore(v, {}) or 0)
end
-- nil = cannot be told from the numbers (burns, bleeds, extra placements): its rarity decides. Kunai (+8%) is about 1, as in the rarity scale;
-- the lid keeps the luck treasures first under Luck First.
function Dungeon.gain(id, owned)
    local _, list = effects(id)
    local known, team = id == "cursed_relic" or id == "weak_scroll", id == "warlord_wheel"
    for _, e in list do
        local stat = e.stat or ""
        team = team or TEAM[e.type] or e.type == "stat_add" and stat:find("_crit_") ~= nil or false
        team = team
            or stat:match("^_dmg_core_mul_(.+)$") ~= nil and (stat:find("magic") or stat:find("physical") or stat:find("held")) ~= nil
        team = team or stat:find("^_dmg_hit_mul_") ~= nil
        known = known or FLAT[e.type == "enemy_speedup" and e.type or e.total or stat] == true
    end
    if not known and not team then
        return nil
    end
    local with = table.clone(owned)
    table.insert(with, id)
    local n = flat(with) - flat(owned)
    if team then
        local after = view and cfg.auto and Hub.RoomPower and strengthWith(with)
        local before = after and strengthWith(owned)
        if not before then
            return nil
        end
        n += after - before
    end
    return math.clamp(14 * n, 0, cfg.style == STYLES[1] and 11 or math.huge)
end
-- { slot -> uuid }, kind of buffer, strength (Auto Team only); nil when no damage unit is chosen (or all are banned): the hotbar stays as it is.
function Dungeon.team(room, owned)
    local Units, Skins = Game.data("Units"), Hub.Skins
    local banned, taken = {}, {}
    for _, b in room.banned or {} do
        banned[short(b)] = true
    end
    local function resting(id) -- Curse of Exhaustion: the view lists the unevolved ids of the units that won the last room
        local list = view and view.resting or {}
        for _ = 1, 5 do
            if table.find(list, id) then
                return true
            end
            local from = Units[id] and Units[id].evolved and Units[id].evolved.from
            if not from then
                return false
            end
            id = from
        end
        return false
    end
    local function copyOf(id)
        local exact, evolved
        for uuid, o in owned do
            if taken[uuid] then
                continue
            end
            if o.unit_id == id then
                exact = (not exact or Skins.score(o) > Skins.score(owned[exact])) and uuid or exact
            elseif Skins.fits({ for_unit = id }, o.unit_id) then -- chosen before it was evolved
                evolved = (not evolved or Skins.score(o) > Skins.score(owned[evolved])) and uuid or evolved
            end
        end
        return exact or evolved
    end
    local function allowed(unitId)
        local u = Units[unitId]
        if not u or banned[short(u._base_damage_type or "physical")] or resting(unitId) then
            return false
        end
        for _, e in ELEMENTS do
            if banned[e] and hasElement(u, e) then
                return false
            end
        end
        return true
    end
    local usedIds = {}
    local pick
    -- Bulby and C.E.O.; one that rests (Curse of Exhaustion counts farms too) is replaced by the best other farm, else a damage unit takes the slot.
    local farms = {}
    for _, id in { BULBY, CEO } do
        local uuid = not resting(id) and copyOf(id)
        if not uuid and resting(id) then
            for other, o in owned do
                local u = Units[o.unit_id]
                local fits = u and (u.farm_amount or 0) > 0 and o.unit_id ~= BULBY and o.unit_id ~= CEO and not resting(o.unit_id)
                if fits and not taken[other] and not usedIds[o.unit_id] and (not uuid or Skins.score(o) > Skins.score(owned[uuid])) then
                    uuid = other
                end
            end
        end
        if uuid then
            taken[uuid], usedIds[owned[uuid].unit_id] = true, true
            table.insert(farms, uuid)
        end
    end
    -- Auto Team: the strongest team this room allows. Every 2 losses in the room the next best damage units are tried.
    local function auto()
        local Power, curses = Hub.RoomPower, cursesIn(room)
        -- High Cost: Idol (Star) takes a place, every price is normal once she stands (user, 2027-01-01). Not owned = the room is played at its prices.
        local idol
        for uuid, o in (room.cost or 0) > 0 and owned or {} do
            if (o.unit_id == "hoshino_evolved" or o.unit_id == "hoshino_2_evolved") and allowed(o.unit_id) then
                idol = (not idol or uuid < idol) and uuid or idol
            end
        end
        if idol then
            taken[idol], usedIds[owned[idol].unit_id] = true, true
            room = table.clone(room)
            room.cost = 0
        end
        Power.carry(view and view.items or {}, curses, room)
        local again = math.floor((view and cfg.losses[lossKey(view, room)] or 0) / 2)
        -- the last three slots are locked: one farm and the two best
        local short3 = curses._curse_super_banishment
        local helpers, buffers, isBuffer = {}, {}, {}
        if not short3 and not curses._curse_isolation then
            for uuid, o in owned do
                if o.unit_id == Power.SPAWNER and uuid == copyOf(o.unit_id) and allowed(o.unit_id) then
                    local blessing, copies = Power.blessing(o, curses)
                    if copies == 0 then
                        continue
                    end
                    table.insert(helpers, {
                        uuid = uuid,
                        spawns = blessing,
                        strikes = Power.charges(o, copies),
                        price = copies * (Units[o.unit_id].cost or 0),
                    })
                end
            end
        end
        local support = not short3 and not curses._curse_resolve and pick("support")
        if support and owned[support].unit_id ~= Power.SPAWNER then
            table.insert(helpers, { uuid = support, all = true })
        end
        for _, kind in { "physical", "magic" } do
            for _, id in cfg.picks[kind] or {} do
                isBuffer[id] = true
            end
            if not short3 and not curses._curse_isolation then
                buffers[kind] = pick(kind)
            end
        end
        local best = {} -- unit id -> its strongest copy (a team has no unit twice)
        for uuid, o in owned do
            if
                not taken[uuid]
                and not usedIds[o.unit_id]
                and not isBuffer[o.unit_id]
                and not Power.TRAPS[o.unit_id]
                and allowed(o.unit_id)
            then
                local unit = Power.unit(uuid, o, room, curses)
                local cur = best[o.unit_id]
                if unit and (not cur or unit.power > cur.power) then
                    best[o.unit_id] = unit
                end
            end
        end
        local list = {}
        for _, unit in best do
            table.insert(list, unit)
        end
        local seen, n, t = {}, 0, nil
        for _, team in
            Power.teams(list, short3 and 3 - math.min(#farms, 1) or 6 - #farms - (idol and 1 or 0), buffers, helpers, room, curses)
        do
            local ids = table.clone(team.units)
            table.sort(ids)
            local key = table.concat(ids, ",")
            if not seen[key] then -- a retry changes the damage units, not only the buffer
                seen[key], n, t = true, n + 1, team
                if n > again then
                    break
                end
            end
        end
        if not t then
            return nil
        end
        local u = t.units
        if short3 then
            local out = { farms[1] }
            table.move(u, 1, #u, #out + 1, out)
            return out, nil, t.score
        end
        local out = table.clone(farms)
        for _, uuid in
            {
                u[1] or false,
                u[2] or false,
                t.helper or false,
                u[3] or false,
                u[4] or false,
                u[5] or false,
                u[6] or false,
                t.kind and buffers[t.kind] or false,
                idol or false,
            }
        do
            if uuid then
                table.insert(out, uuid)
            end
        end
        return out, t.kind, t.score
    end
    function pick(list)
        for _, id in cfg.picks[list] or {} do
            local uuid = id ~= "" and not usedIds[id] and copyOf(id)
            if uuid and allowed(owned[uuid].unit_id) then
                taken[uuid], usedIds[id] = true, true
                return uuid
            end
        end
    end
    if cfg.auto and Hub.RoomPower then
        -- a few hundred teams are compared and the open tab asks every 2 s: the answer is kept for 15 s
        local parts = { room.id or 0, view and cfg.losses[lossKey(view, room)] or 0 }
        for _, l in
            {
                view and view.curses or {},
                view and view.items or {},
                view and view.resting or {},
                room.banned or {},
                cfg.picks.support or {},
                cfg.picks.physical or {},
                cfg.picks.magic or {},
            }
        do
            table.insert(parts, table.concat(l, ","))
        end
        local key = table.concat(parts, "|")
        if key ~= kept.key or kept.owned ~= owned or os.clock() - kept.at > 15 then
            kept = { key = key, owned = owned, at = os.clock(), team = table.pack(auto()) }
        end
        local team = kept.team[1]
        return team and table.clone(team), kept.team[2], kept.team[3]
    end
    local order = {}
    for _, b in boosts(room) do
        table.insert(order, b.element)
    end
    local boosted = #order
    table.insert(order, "any")
    for _, e in ELEMENTS do
        if not table.find(order, e) then
            table.insert(order, e)
        end
    end
    -- one unit per boosted element first, then further choices of the boosted ones, then the rest
    local function damage()
        for i, list in order do
            local uuid = pick(list)
            if uuid then
                if i <= boosted then
                    table.insert(order, boosted, table.remove(order, i))
                end
                return uuid
            end
        end
    end
    local d1 = damage()
    if not d1 then
        return nil
    end
    local d2 = damage()
    local kinds = {}
    for _, uuid in { d1, d2 } do
        local kind = Units[owned[uuid].unit_id]._base_damage_type or "physical"
        if kind ~= "true_damage" and not table.find(kinds, kind) then -- true damage takes neither buff
            table.insert(kinds, kind)
        end
    end
    if #kinds == 2 and Skins.score(owned[d2]) > Skins.score(owned[d1]) then
        kinds[1], kinds[2] = kinds[2], kinds[1] -- mixed: the better unit gets its buffer
    end
    local support = pick("support")
    local buffer = kinds[1] and pick(kinds[1]) or kinds[2] and pick(kinds[2])
    local out = table.clone(farms)
    for _, uuid in { d1, d2 or false, support or damage() or false, buffer or damage() or false } do
        if uuid then
            table.insert(out, uuid)
        end
    end
    while #out < 6 do
        local more = damage()
        if not more then
            break
        end
        table.insert(out, more)
    end
    return out, kinds[1]
end
-- Auto Team for a room outside the dungeon (src/mansion.lua): no run, no treasures, no curses; `nth` skips that many teams.
function Dungeon.teamIn(room, owned, nth)
    local realView, realAuto, realLosses = view, cfg.auto, cfg.losses
    view, cfg.auto = { items = {}, curses = {}, resting = {}, rooms = {}, floor = 0 }, true
    cfg.losses = { [lossKey(view, room)] = (nth or 0) * 2 }
    local ok, t, kind, n = pcall(Dungeon.team, room, owned)
    view, cfg.auto, cfg.losses = realView, realAuto, realLosses
    if not ok then
        Core.log("ERROR room team", t)
        return nil
    end
    return t, kind, n
end
local lastPick -- UI label, set below
local function roomOf(id)
    for _, r in view and view.rooms or {} do
        if r.id == id then
            return r
        end
    end
end
local function teamFor(id)
    local col = cfg.swap and Game.collection()
    local room = col and roomOf(id)
    if not room then
        return nil
    end
    local ok, t, kind = pcall(Dungeon.team, room, col.owned_units)
    if not ok then
        Core.log("ERROR dungeon team", t)
        return nil
    end
    if not t then
        Core.log("dungeon: no unit chosen for this room, the hotbar stays")
        return nil
    end
    local same, text = true, {}
    for slot = 1, 6 do
        local uuid = t[slot]
        same = same and (col.equipped_units[tostring(slot)] or col.equipped_units[slot]) == uuid
        table.insert(text, uuid and col.owned_units[uuid].unit_id or "-")
    end
    return t, same, table.concat(text, ", ") .. " (" .. tostring(kind) .. ")"
end
-- True when the room can be entered with what is on the hotbar now.
function Dungeon.equip(id)
    local t, same, text = teamFor(id)
    Dungeon.swapped = t ~= nil -- src/joiner.lua: no saved team slot over it
    if not t or same then
        return true
    end
    t.clear = true
    local ok, res = pcall(Hub.Summer.apply, t, "dungeon: " .. text, "dungeon")
    if not ok then
        Core.log("ERROR dungeon equip", res)
    end
    return ok and res
end
-- Puts a unit on a slot of a list (nil = take it off). One that is already in the list swaps places; there are never gaps.
function Dungeon.setPick(list, slot, id)
    local p = {}
    for _, v in cfg.picks[list] or {} do
        if v ~= "" then
            table.insert(p, v)
        end
    end
    local at = id and table.find(p, id)
    if at then
        slot = math.min(slot, #p)
        p[at], p[slot] = p[slot], p[at]
    elseif id then
        p[math.min(slot, #p + 1)] = id
    elseif p[slot] then
        table.remove(p, slot)
    end
    for i = #p + 1, 3 do
        p[i] = ""
    end
    cfg.picks[list] = p
    Core.save_config()
end
-- Damage units of the collection, best first: leveled ones, then evolved, traits, xp. element nil = every element.
local LEVELED = 300000 -- xp; an evolved unit at level 1 does no damage
function Dungeon.rank(owned, element)
    local Units, best, ids = Game.data("Units"), {}, {}
    for _, o in owned do
        local u = Units[o.unit_id]
        if u and not (u.farm_amount or u._show_as_farm_unit or u._show_as_buff_unit) and (not element or hasElement(u, element)) then
            local n = Hub.Skins.score(o) + ((o.xp or 0) >= LEVELED and 1e12 or 0)
            if not best[o.unit_id] then
                table.insert(ids, o.unit_id)
            end
            best[o.unit_id] = math.max(best[o.unit_id] or 0, n)
        end
    end
    table.sort(ids, function(a, b)
        if best[a] ~= best[b] then
            return best[a] > best[b]
        end
        return a < b
    end)
    return ids, best
end
-- Fills the empty slots of the damage lists with leveled units; what the user chose stays.
function Dungeon.autofill(owned)
    for _, list in { "any", table.unpack(ELEMENTS) } do
        local ids, best = Dungeon.rank(owned, list ~= "any" and list or nil)
        for _, id in ids do
            local p = cfg.picks[list] or {}
            if #p == 3 and p[3] ~= "" or best[id] < 1e12 then
                break
            end
            if not table.find(p, id) and not (Hub.RoomPower and Hub.RoomPower.TRAPS[id]) then -- a trap unit only when the user picks it
                Dungeon.setPick(list, 3, id)
            end
        end
    end
end
-- src/summer.lua keeps the borrowed hotbar while this holds
function Dungeon.keepsHotbar()
    return cfg.swap and running()
end

-- ---- the live run -----------------------------------------------------------------------------------------------------------------------------------------
local s2c = game:GetService("ReplicatedStorage"):WaitForChild("endpoints"):WaitForChild("server_to_client")
local HS = game:GetService("HttpService")
local saved -- the Depths run: { step (nil = none), lives, best, old_run, new_run }
local function fetch()
    local ok, v, _, _, _, d = pcall(Game.invoke, "dungeon_run_get")
    if not ok then
        Core.log("ERROR dungeon view", v)
        return false
    end
    view, saved = v, d
    return true
end
table.insert(
    Hub.connections,
    s2c:WaitForChild("dungeon_run_changed").OnClientEvent:Connect(function(v, _, _, _, d)
        view, saved = v, d or saved
    end)
)
local function sig()
    return view and HS:JSONEncode(view) or "none"
end
-- The server can answer true when nothing happened: only a changed view counts.
local function call(args)
    local before = sig()
    local ok, res = pcall(Game.invoke, table.unpack(args))
    local changed = false
    for i = 1, 12 do
        if sig() ~= before then
            changed = true
            break
        end
        task.wait(0.25)
        if i == 6 or i == 12 then
            fetch()
        end
    end
    Core.log("dungeon", args[1], args[2], args[3], "->", ok and tostring(res) or ("ERROR " .. tostring(res)), changed and "" or "NO CHANGE")
    return changed
end
local function keyCount()
    local pd = Game.profile()
    return pd and pd.inventory and pd.inventory.normal_items and pd.inventory.normal_items.dungeon_key
end
local function names(ids, data)
    local out = {}
    for _, id in ids or {} do
        table.insert(out, data[id] and data[id].name or tostring(id))
    end
    return out
end
local function trace(tag)
    local v = view
    if not v then
        return Core.log("dungeon", tag, "no run")
    end
    Core.log(
        "dungeon",
        tag,
        "floor",
        v.floor,
        "coins",
        v.coins,
        "keys",
        v.keys,
        "chests",
        v.chests and v.chests.treasure,
        "rare",
        v.chests and v.chests.rare,
        "luck",
        v.luck,
        "treasures",
        table.concat(v.items or {}, ","),
        "curses",
        table.concat(v.curses or {}, ",")
    )
end

-- Chests of a finished run: opened one by one while the server's reward events are added up; one record goes to the chest log and the webhook.
local function writeChestLog(rec)
    local path = Core.paths.data .. "/dungeon_chests.log"
    pcall(function()
        local f = isfile(path) and appendfile or writefile
        f(path, HS:JSONEncode(rec) .. "\n")
    end)
end
local function openChests()
    local v = view
    local got, units, messages = {}, {}, {}
    local function add(id, n)
        got[id] = (got[id] or 0) + (n or 1)
    end
    local conns = {
        s2c:WaitForChild("show_unit_and_item_rewards").OnClientEvent:Connect(function(newItems, newUnits, ...)
            local rest = table.pack(...)
            pcall(function()
                for _, it in newItems or {} do
                    if type(it) == "table" and it.item_id then
                        add(it.item_id, it.amount)
                    end
                end
                for _, u in newUnits or {} do
                    table.insert(units, type(u) == "table" and tostring(u.unit_id or u.id) or tostring(u))
                end
                for _, r in rest[4] and rest[4].new_resources or {} do
                    add(r.resource, r.amount)
                end
            end)
        end),
        s2c:WaitForChild("show_message").OnClientEvent:Connect(function(m)
            table.insert(messages, tostring(m))
        end),
    }
    local rec = {
        kind = "opened",
        date = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        user = game:GetService("Players").LocalPlayer.Name,
        floor = v.floor,
        normal = v.chests.treasure,
        rare = v.chests.rare,
        luck = v.luck,
        coins_left = v.coins,
        items = names(v.items, items()),
        curses = names(v.curses, Game.data("DungeonRunCurses")),
    }
    trace("opening chests")
    local fails = 0
    while alive() and fails < 5 do
        local s = view and Dungeon.decide(view)
        if not (s and s.chest) then
            break
        end
        fails = call(s.call) and 0 or fails + 1
    end
    task.wait(2) -- the last rewards
    for _, c in conns do
        c:Disconnect()
    end
    local lines = {}
    for id, n in got do
        table.insert(lines, ("%s x%d"):format(id, n))
    end
    for _, u in units do
        table.insert(lines, "unit " .. u)
    end
    table.sort(lines)
    rec.rewards, rec.messages = lines, messages
    if fails >= 5 then
        rec.kind, rec.normal, rec.rare = "stuck", view.chests.treasure, view.chests.rare
    end
    Core.log("dungeon chest rewards:", table.concat(lines, ", "), "|", table.concat(messages, " | "))
    writeChestLog(rec)
    Core.emit("dungeon_chests", rec)
    return fails < 5
end

-- What a shop sold, once per shop: the prices are only known from here.
local shopSeen
local function logShop(v)
    for _, r in v.rooms do
        local key = r.shop and tostring(v.expires) .. " " .. tostring(v.floor) .. " " .. tostring(r.id)
        if key and key ~= shopSeen then
            shopSeen = key
            local out = {}
            for _, it in r.shop.items or {} do
                table.insert(
                    out,
                    ("%s %s (worth %s)"):format(tostring(it.id), tostring(it.price), tostring(Dungeon.value(it.id, v.items or {})))
                )
            end
            for _, k in r.shop.keys or {} do
                table.insert(out, "key " .. tostring(k.price))
            end
            Core.log("dungeon shop: floor", v.floor, "coins", v.coins, "sells", table.concat(out, ", "))
        end
    end
end

-- Changes to the saved Depths run when needed: opens it, or closes one we opened. True = the view is another one now.
local depthsWait = 0
local function switchDepths()
    local d, inside = saved or {}, view and view.depths
    local function ask(what)
        local ok, res = pcall(Game.invoke, "dungeon_run_depths", what)
        task.wait(1)
        fetch()
        Core.log("dungeon depths", what, "->", ok, tostring(res), "lives", saved and saved.lives, "best", saved and saved.best)
    end
    if not cfg.depths then
        if inside and cfg.opened then
            cfg.opened = nil
            ask("close")
            return not (view and view.depths)
        end
        if view then
            return false
        end
    end
    if os.clock() < depthsWait or view and view.treasury then
        return false
    end
    -- also without Play Depths: the game starts no new run while this choice is open
    if d.new_run and d.old_run then -- another run was won: the stronger one is played on, the old one when they are equal
        local old, new = runStrength(d.old_run), runStrength(d.new_run)
        Core.log("dungeon depths: old run", old, "lives", d.old_run.lives, "new run", new, "lives", d.new_run.lives)
        ask(new > old and "new" or "keep")
        if saved and saved.new_run then
            depthsWait = os.clock() + 300
            return false
        end
        d = saved or {}
    end
    if not cfg.depths or inside or not d.step or (d.lives or 1) < 1 then
        return false
    end
    ask("enter")
    if view and view.depths then
        cfg.opened = true
        Core.save_config()
        return true
    end
    depthsWait = os.clock() + 300 -- the normal run goes on meanwhile
    return false
end

local backoff = 0
local function rest(why, s)
    backoff = os.clock() + (s or 15)
    return nil, why
end
-- Does everything that is no fight, then returns the room id to enter, or nil + reason. noStart: never begins a new run (from a match).
function Dungeon.next_room(noStart)
    if os.clock() < backoff then
        return nil, "cooling down"
    end
    if not fetch() then
        return rest("no dungeon data")
    end
    local refused = {}
    for _ = 1, 80 do
        if not alive() then
            return nil, "stopped"
        end
        if switchDepths() then
            refused = {}
        end
        local v = view
        if not v then
            if noStart then
                return nil, "run finished"
            end
            if not cfg.start then
                return nil, "not started"
            end
            if cfg.need_key ~= false and (keyCount() or 0) < 1 and Game.profile() then
                return rest("no key", 30)
            end
            cfg.losses = {}
            Core.save_config()
            if not call({ "dungeon_run_start" }) then
                return rest("start refused", 60)
            end
            continue
        end
        local s = Dungeon.decide(v, refused)
        if s.stop then
            if s.stop == "lost too often" and lastPick then
                lastPick:SetText(
                    "Stopped: a needed room was lost "
                        .. MUST_TRIES
                        .. " times. Change your team, then switch Auto Join Dungeon Run off and on."
                )
            end
            trace("stop: " .. s.stop)
            return rest(s.stop, 60)
        end
        if s.enter then
            local r = s.enter
            if Hub.mode == "lobby" then
                cfg.cycle = Hub.Cycle ~= nil and Hub.Cycle.active() == "dungeon" or nil
            end
            local boost, shown = {}, {}
            for _, b in boosts(r) do
                table.insert(boost, b.element)
                table.insert(shown, SHOWN[b.element] or b.element)
            end
            local text = v.depths and ("Depths %d, %d lives: Boss"):format(v.floor - v.floors, v.lives or 0)
                or ("Floor %d: %s"):format(v.floor, ROOM_NAME[r.type] or r.type)
            trace(
                "enter "
                    .. tostring(r.id)
                    .. " "
                    .. r.type
                    .. " map "
                    .. tostring(r.map)
                    .. " x"
                    .. tostring(r.difficulty)
                    .. " boosted "
                    .. table.concat(boost, ",")
                    .. " banned "
                    .. table.concat(r.banned or {}, ",")
            )
            if lastPick then
                lastPick:SetText("Last pick: " .. text .. (#boost > 0 and " (boosts " .. table.concat(shown, ", ") .. ")" or ""))
            end
            return r.id
        end
        if s.chest then
            if not openChests() then
                return rest("chests will not open")
            end
        else
            if s.call[1] == "dungeon_run_leave" or s.call[1] == "dungeon_run_next_floor" then
                cfg.losses = {}
                Core.save_config()
            end
            if s.call[1] == "dungeon_run_buy" or s.call[1] == "dungeon_run_leave_shop" then
                logShop(v)
            end
            if not call(s.call) and not (s.call[1] == "dungeon_run_buy" and call(s.call)) then -- a purchase right after another one can be refused
                refused[s.key] = true
            end
        end
    end
    return rest("stuck")
end

-- The Plan tab and the joiner list drive the mode through these.
function Dungeon.getEnabled()
    return cfg.enable == true
end
function Dungeon.setEnabled(v)
    if v and not cfg.enable then
        cfg.losses = {}
    end
    cfg.enable = v == true
    Core.save_config()
    pcall(function()
        Hub.UI.Library.Toggles.JoinDungeonRun:SetValue(cfg.enable)
    end)
end

-- { floor, room, curses, ... } of this match, read every time: the next room starts on the same server and the hub is not loaded again.
local function current()
    return Hub.mode == "match" and (Game.loader().LevelData or {})._dungeon_run or nil
end
function Dungeon.inDepths() -- leaving this match costs a life
    local run = current()
    return run ~= nil and (run.floor or 0) > 3
end
function Dungeon.owns_finish()
    return current() ~= nil and running()
end
-- The room being fought, else the one that is entered next, with the team the choices give (nil: no run, or no fight is next).
function Dungeon.preview()
    local col, run = view and Game.collection(), current()
    local room = col and run and roomOf(run.room)
    local now = room ~= nil and room ~= false and not room.cleared
    if not col then
        return nil
    end
    if not now then
        room = Dungeon.decide(view).enter
    end
    if not room then
        return nil
    end
    local t, kind = Dungeon.team(room, col.owned_units)
    return { now = now, name = ROOM_NAME[room.type] or room.type, boosts = boosts(room), banned = room.banned or {}, team = t, kind = kind }
end
function Dungeon.view()
    return view
end
-- A unit of the user's Support list (src/autoplay.lua keeps it off the buffers' spots under Curse of Repulsion).
function Dungeon.isSupport(id)
    return table.find(cfg.picks.support or {}, id) ~= nil
end
function Dungeon.refresh()
    return fetch()
end
-- One line of the Room Log: what was fought, with which units, how it ended.
local LOG_MAX = 30
local function addLog(run, result)
    local room, col = roomOf(run.room) or {}, Game.collection()
    local team, boosted = {}, {}
    for slot = 1, 6 do
        local uuid = col and (col.equipped_units[tostring(slot)] or col.equipped_units[slot])
        local o = uuid and col.owned_units[uuid]
        table.insert(team, o and o.unit_id or "")
    end
    for _, b in boosts(room) do
        table.insert(boosted, b.element)
    end
    table.insert(cfg.log, 1, {
        at = os.time(),
        floor = run.floor,
        name = ROOM_NAME[room.type] or "Room",
        boosts = boosted,
        team = team,
        won = result.victory == true,
        time = result.stats and result.stats.time_taken,
    })
    cfg.log[LOG_MAX + 1] = nil
end
-- What our units dealt in this room, for the strengths Auto Team works with. `gone` = the ones that left before the end: Elyssia's eels run down the track and
-- vanish, Megumi is sacrificed (until 2027-01-01 only what stood at the end was counted, and Elyssia was rated at a quarter).
local gone = {}
local function tally(into, u, col)
    local s = u:FindFirstChild("_stats")
    local owner, uuid, dealt = s and s:FindFirstChild("player"), s and s:FindFirstChild("uuid"), s and s:FindFirstChild("total_damage")
    local id = s and s:FindFirstChild("id")
    if not (id and (dealt or id.Value == "elyssia_evolved") and owner and owner.Value == game:GetService("Players").LocalPlayer) then
        return
    end
    local o = uuid and col.owned_units[uuid.Value]
    local e = into[id.Value] or { id = id.Value, damage = 0, spent = 0 }
    e.o = e.o or o and o.unit_id == id.Value and o or nil -- a spawn or Vegito can carry the uuid of the unit it came from
    e.damage += dealt and dealt.Value or 0
    e.level = math.max(e.level or 0, s:FindFirstChild("upgrade") and tonumber(s.upgrade.Value) or 0)
    e.spent += s:FindFirstChild("total_spent") and s.total_spent.Value or 0
    into[id.Value] = e
    return e
end
-- Returns the units with their damage. logOnly = the strengths stay as they are.
function Dungeon.learnRoom(room, logOnly)
    local col, units = Game.collection(), gone
    gone = {}
    local folder = workspace:FindFirstChild("_UNITS")
    if not (Hub.RoomPower and room and col and folder) then
        return
    end
    for _, u in folder:GetChildren() do
        local e = tally(units, u, col)
        if e then
            local learn = cfg.learn or {}
            cfg.learn, learn.air = learn, learn.air or {}
            learn.air[e.id] = u:GetAttribute("_anti_air") == true or (u:GetAttribute("_anti_air_upgrades") or ""):find("%d") ~= nil
        end
    end
    local list = {}
    for _, e in units do
        table.insert(list, e)
    end
    local dungeon = room.type ~= "mansion" -- the view can still hold a run that waits
    local curses = dungeon and cursesIn(room) or {}
    Hub.RoomPower.carry(dungeon and view and view.items or {}, curses, room)
    return Hub.RoomPower.learn(list, room, curses, logOnly)
end
-- Auto Play's buying order in a dungeon room while Auto Team is on: a function(unit id, level, highest level allowed, yen left) -> damage per yen, "support" for buffers and
-- supports, nil when nothing is worth it. nil outside such a room.
function Dungeon.upgradeRates(hotbar)
    local run = cfg.auto and Hub.RoomPower and view and current()
    local mansion = not run and Hub.Mansion and Hub.Mansion.here() or nil
    local room = run and roomOf(run.room) or mansion
    if not room then
        return nil
    end
    local curses, Units, helps = mansion and {} or cursesIn(room), Game.data("Units"), { [Hub.RoomPower.SPAWNER] = true }
    for _, list in { "support", "physical", "magic" } do
        for _, id in cfg.picks[list] or {} do
            helps[id] = true
        end
    end
    if mansion and room.cost > 0 and not Game.highCost() then -- Idol stands
        room = table.clone(room)
        room.cost = 0
    end
    Hub.RoomPower.carry(not mansion and view.items or {}, curses, room)
    return function(id, lvl, goal, yen, scoreDamage)
        local u = Units[id]
        if (helps[id] and not scoreDamage) or not u or (u.damage or 0) <= 0 then
            return "support"
        end
        return Hub.RoomPower.rate(id, lvl, goal, yen, hotbar, room, curses)
    end
end
-- For the run log and the result webhook (nil outside a dungeon match).
function Dungeon.info()
    local run = current()
    local v = run and view
    if not v then
        return nil
    end
    local kind
    for _, r in v.rooms do
        if r.id == run.room then
            kind = ROOM_NAME[r.type] or r.type
        end
    end
    return {
        floor = run.floor,
        floors = v.floors,
        room = kind,
        coins = v.coins,
        keys = v.keys,
        luck = v.luck,
        chests = v.chests and v.chests.treasure,
        rare_chests = v.chests and v.chests.rare,
        curses = names(v.curses, Game.data("DungeonRunCurses")),
        items = names(v.items, items()),
    }
end

if Hub.mode == "match" then
    task.spawn(function()
        local folder, over = workspace:WaitForChild("_UNITS", 60), workspace:WaitForChild("_DATA", 60)
        over = over and over:WaitForChild("GameFinished", 60)
        if not folder or not over then
            return
        end
        table.insert(
            Hub.connections,
            folder.ChildRemoved:Connect(function(u)
                local col = not over.Value and (workspace._wave_num.Value > 0) and Game.collection()
                if col then
                    tally(gone, u, col)
                end
            end)
        )
        table.insert(
            Hub.connections,
            workspace._wave_num.Changed:Connect(function(n)
                if n <= 1 then -- a restart in place clears the field
                    gone = {}
                end
            end)
        )
    end)
    task.spawn(function() -- LevelData can be missing for a moment after the teleport
        for _ = 1, 30 do
            if Game.loader().LevelData then
                break
            end
            task.wait(1)
        end
        if current() then
            fetch()
        end
    end)
    table.insert(
        Hub.connections,
        s2c:WaitForChild("game_finished").OnClientEvent:Connect(function(result)
            local run = current()
            if not run then
                return
            end
            local won = type(result) == "table" and result.victory == true
            local key = run.floor .. ":" .. tostring(run.room)
            local logged, err = pcall(addLog, run, result)
            if not logged then
                Core.log("ERROR dungeon log", err)
            end
            local learned, why2 = pcall(Dungeon.learnRoom, roomOf(run.room))
            if not learned then
                Core.log("ERROR dungeon damage", why2)
            end
            cfg.losses[key] = not won and (cfg.losses[key] or 0) + 1 or nil
            Core.save_config()
            if not running() then
                return
            end
            task.wait((Core.config.auto and Core.config.auto.finish_delay) or 3)
            Core.log("dungeon room", run.floor, run.room, won and "won" or "lost", "losses", cfg.losses[key] or 0)
            local leave = Hub.Cycle and Hub.Cycle.want_lobby() -- Cycle Farmer: this step has its wins, the run goes on in its next turn
            local tries = leave and 0 or 6
            while tries > 0 do
                tries -= 1
                if not alive() then
                    return
                end
                local id, why = Dungeon.next_room(true)
                if id and not Dungeon.equip(id) then
                    Core.log("dungeon: team not equipped here, the lobby does it", id)
                    break
                elseif id then
                    Core.save_config()
                    -- the same room again is the end screen's Retry button, which sends true with it
                    local ok, res = pcall(Game.invoke, "dungeon_run_enter", id, id == run.room or nil)
                    Core.log("dungeon enter", id, "from match ->", ok, tostring(res))
                    if ok and not res then
                        task.wait(3) -- refused right after another call (seen live, every time a free room was opened first)
                        continue
                    end
                    -- the room starts in place: GameFinished drops, this match is over for us
                    local data = workspace:FindFirstChild("_DATA")
                    local finished = data and data:FindFirstChild("GameFinished")
                    for _ = 1, 40 do
                        task.wait(0.5)
                        if not alive() then
                            return
                        end
                        local now = current()
                        if finished and not finished.Value and now and now.room == id then
                            -- another map in place: lanes, stage and macro were read for the old one (Auto Play found no spot at all)
                            Core.log("dungeon: room", id, "started in place, hub loads again")
                            return Hub.reload()
                        end
                    end
                elseif why == "cooling down" or why == "no dungeon data" then
                    task.wait(16)
                else
                    Core.log("dungeon: nothing to enter:", why)
                    break
                end
            end
            -- still here: the lobby is where the joiner goes on with the run or starts the next one
            if alive() then
                Core.log("dungeon: back to lobby")
                Core.save_config()
                pcall(Game.invoke, "teleport_back_to_lobby")
            end
        end)
    )
end

-- ---- UI (own tab; "Dungeon Run" is also a mode in the Joiner tab's priority list) -------------------------------------------------------------------------
local T = Hub.UI and Hub.UI.Tabs and Hub.UI.Tabs.Dungeon
if T then
    local function set1(key)
        return function(v)
            cfg[key] = v
            Core.save_config()
        end
    end
    local box = T:AddLeftGroupbox("Dungeon Run", "skull")
    box:AddToggle("JoinDungeonRun", {
        Text = "Auto Join Dungeon Run",
        Tooltip = "Clears every room worth it, then the boss, floor by floor.",
        Default = cfg.enable,
        Callback = function(v)
            if v and not cfg.enable then
                cfg.losses = {}
            end
            cfg.enable = v
            Core.save_config()
        end,
    })
    box:AddToggle(
        "DungeonStart",
        { Text = "Auto Start Dungeon", Tooltip = "Starts a new run with a Dungeon Run Key.", Default = cfg.start, Callback = set1("start") }
    )
    box:AddToggle("DungeonNeedKey", {
        Text = "Only Start With a Key",
        Tooltip = "Skips starting a run while you own no Dungeon Run Key.",
        Default = cfg.need_key ~= false,
        Callback = set1("need_key"),
    })
    box:AddToggle("DungeonDepths", {
        Text = "Play Depths",
        Tooltip = "Plays your saved Depths run first, until its 3 lives are gone.",
        Default = cfg.depths,
        Callback = set1("depths"),
    })
    lastPick = box:AddLabel("Last pick: -", true)

    -- a multi dropdown over ids shown by name; cfg[key] is a set of ids
    local function multi(b, uiId, key, text, tip, label)
        local values, idOf, on = {}, {}, {}
        for id, name in label do
            table.insert(values, name)
            idOf[name] = id
            if cfg[key][id] then
                table.insert(on, name)
            end
        end
        table.sort(values)
        b:AddDropdown(uiId, {
            Text = text,
            Tooltip = tip,
            Values = values,
            Multi = true,
            Default = on,
            Callback = function(v)
                local out = {}
                for name, sel in v do
                    if sel and idOf[name] then
                        out[idOf[name]] = true
                    end
                end
                cfg[key] = out
                Core.save_config()
            end,
        })
    end
    local rooms = T:AddRightGroupbox("Rooms", "landmark")
    local skippable = table.clone(ROOM_NAME)
    skippable.boss, skippable.crossroads, skippable.lost = nil, nil, nil
    multi(rooms, "DungeonSkip", "skip", "Skip Rooms", "Room types that are never entered.", skippable)
    rooms:AddSlider("DungeonTries", {
        Text = "Skip After Losses",
        Tooltip = "Leaves an optional room out after losing it this often.",
        Default = cfg.tries,
        Min = 1,
        Max = 10,
        Rounding = 0,
        Callback = set1("tries"),
    })
    local power = T:AddLeftGroupbox("Treasures and Curses", "gem")
    power:AddDropdown("DungeonStyle", {
        Text = "Treasure Choice",
        Tooltip = "Which treasures are picked first. Depths Run also turns down curses.",
        Values = STYLES,
        Default = cfg.style,
        Callback = set1("style"),
    })
    local ok, curses = pcall(Game.data, "DungeonRunCurses")
    if ok and curses then
        local label = {}
        for id, c in curses do
            label[id] = c.name
        end
        multi(power, "DungeonAvoid", "avoid", "Avoid Curses", "Cursed Rooms and Shrine deals with these are turned down.", label)
    end
end

Dungeon.cfg, Dungeon.ELEMENTS = cfg, ELEMENTS
return Dungeon

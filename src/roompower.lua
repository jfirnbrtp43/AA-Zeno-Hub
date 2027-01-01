-- The strongest team for one dungeon room (user, 2026-12-31). Used by Dungeon.team while Auto Team is on.
-- A room has 15 waves and gives the damage units about 150,000 yen, so what counts is the damage that money buys: one Unique copy beats three copies of
-- anything else. Damage per second per upgrade x the game's own multipliers (level, stat rolls, trait, curse, relic) x the room's boost x the run's curses,
-- within the user's own Auto Play caps, corrected by the damage units really dealt (learn).
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local Power = {}

-- { cost, damage per second gained } per upgrade, from Auto Play's upgrade log (cost scale 1). The lobby has no upgrades for newer units and a match only has
-- them for the units brought along, so: the unit data, then what this account has seen (store.curve), then these, then a guess.
local CURVES = {
    aqua_evolved = { 1300, 106, 1900, 119, 2800, 145, 3800, 241, 5000, 270, 8500, 298, 11000, 481, 14000, 559 },
    elyssia_evolved = { 5000, 1050, 10000, 1750, 35000, 1750, 70000, 5250 },
    enel_evolved = { 1600, 159, 2400, 192, 3400, 553, 4600, 456, 6000, 442, 7800, 1074, 17000, 516, 22000, 1190, 29000, 1253 }, -- read live, 2027-01-01
    feitan_evolved = { 2200, 327, 3000, 350, 4000, 467, 5000, 382, 7500, 764, 21000, -1321, 25000, 375, 30000, 501 },
    giselle_evolved = { 2000, 125, 2500, 286, 4000, 234, 6000, 481, 9000, 481, 16000, 1394, 29000, 2082 },
    goku_ssj3_evolved = { 1500, 135, 2500, 152, 3500, 253, 5000, 225, 7500, 360, 9000, -45, 12000, 586, 17500, 900 },
    guts_berserker = { 2000, 102, 3500, 188, 4500, 125, 6000, 143, 7000, 107, 9000, 204, 12500, 395, 20000, -10, 25000, 217, 35000, 637 },
    heathcliff_evolved = { 2700, 261, 3800, 267, 5000, 250, 7000, 200, 8000, 300, 10000, 500, 11000, 200, 13000, 400, 14000, 601 },
    homura_evolved = { 2000, 120, 2500, 180, 3500, 100, 4500, 200, 6000, 300, 8000, 283, 11000, -219 },
    ishmael_evolved = { 1500, 115, 2000, 117, 3500, 307, 5500, 289, 6000, 377, 13000, 800, 15000, 1596, 25000, 2665 },
    judar_evolved = { 2400, 279, 4500, 618, 6000, 721, 7500, 325, 11000, 1014, 15000, 1500, 18000, -1822 },
    megumi2_evolved = { 2000, 110, 3000, 140, 5000, 162, 8000, 310, 11000, 397, 21000, 607, 25000, 748, 30000, 996 },
    megumin_evolved = { 2500, 133, 3750, 184, 5500, 338, 8000, 400, 12000, 400, 20000, 620, 32500, 1404, 45000, 4478 },
    muichiro_evolved = { 1500, 8, 2250, 246, 3500, 457, 5000, 350, 7000, 515, 17750, 1477, 24250, 1642, 30500, 1781 },
    nagumo_evolved = { 2000, 200, 2500, 225, 3500, 180, 4000, 180, 5000, 326, 8000, 429, 12000, 1178, 18000, 1107, 22000, 1318 },
    osaragi_evolved = { 1800, 185, 2500, 185, 4000, 92, 5000, 198, 6500, 238, 8000, 188, 15000, 454, 24000, 586 },
    rukia_bankai_evolved = { 2200, 258, 2600, 237, 3200, 172, 6000, 443, 10000, 350, 16000, -34, 25000, 770, 30000, 1077 },
    sakamoto_evolved = { 1500, 138, 2700, 250, 4000, 308, 7000, 322, 10000, 583, 12000, 389, 17000, 568, 30000, 654, 35000, 1029 },
    toji = { 1600, 193, 2000, 240, 2800, 267, 3600, 305, 6000, 543, 8000, 571, 12000, 1142 },
    toji_evolved = { 2000, 290, 2500, 424, 3500, 429, 4500, 499, 7500, 877, 10000, 923, 15000, 1846, 24000, 1385, 28000, 2308 }, -- wiki, 2027-01-01
    usopp_ts_evolved = { 1500, 214, 2500, 379, 4000, 346, 6500, 721, 8000, 852, 10000, 1473, 35000, 4798 },
    vegeta_majin_evolved = { 2500, 310, 4000, 469, 5500, 538, 7500, 592, 11000, 816, 16000, -741, 22000, 741, 30000, 903 },
    vegito = { 5000, 546, 9000, -166, 12500, 595, 25000, 880, 50000, 1860, 80000, 2496 },
}
-- an unknown unit: the usual prices, and gains in multiples of its first level (15 times as strong at the end, a careful guess: the known ones 7 to 56)
local GUESS = { 2000, 0.6, 3000, 0.8, 4000, 1, 6000, 1.3, 8000, 1.6, 14000, 2.2, 22000, 3, 30000, 3.5 }
local EARLY = { 15000, 30000, 75000 } -- instead of BUDGETS after a loss in the first waves
local BUDGETS = { 30000, 75000, 150000 } -- yen for damage units early, halfway and at the boss (measured in 25 rooms: 125,000 to 180,000 at the end)
-- how much of a room's damage is dealt around each budget: the Warlord stands from wave 11 to 13 of 15 on and still dealt 63 to 85% of it (4 rooms, 2027-01-01)
local WEIGHTS, EVEN = { 0.15, 0.25, 0.6 }, { 1 / 3, 1 / 3, 1 / 3 }
local COPIES = 3 -- the game's own default cap
local BUFF = 0.6 -- a buffer's average gain over a room: up to +100% once its chain runs, nothing before that
local SPAWNER, BLESSING = "giselle_evolved", 0.25 -- the game's text (Undead Blessing): each Zombie on the field gives a minion summoned after her +25% attack
local SUPPORT = 0.3 -- what the user's support (Snow Reaper: slows and freezes) is worth to the whole team; an estimate
-- A freeze adds the same seconds however fast the enemy is, so it is worth more the shorter enemies are in range (fast enemies, short range), and little to
-- the Warlord: his Attack mode reaches 90 studs against Megumi's own 36 (measured 2026-12-26) and he walks after them.
local WARLORD_REACH = 2.5
local CARROT, VEGO, VEGITO, FUSE_AT = "goku_ssj3_evolved", "vegeta_majin_evolved", "vegito", 7
-- Vegito from two Uniques, against the better one's multiplier: 3.88M per 3.99 s at level 2 (5,833 base damage per second) = x167, Carrot has x69.
-- One measurement, 2026-11-01, on this account. Any other pair is taken as the better one's.
local DOUBLE = 2.4
-- Megumi's Warlord (free, at his last upgrade): 1,632k per 2.48 s against Megumi's own 1,024k per 4.55 s, measured 2026-12-26 in Boss mode
local RITUAL, WARLORD = "megumi2_evolved", 2.9
-- Enel's Storm Ark (texts and hits read live, 2027-01-01): every 5 attacks of our storm units it fires a bolt for 140% of one hit of Enel, and 40% of all storm damage
-- is dealt again by its cloud (10% a second, and the cloud shrinks as fast, so it does not pile up). One Ark per player.
local ENEL, STORM, BOLT, CLOUD = "enel_evolved", "lightning_damage", 1.4 / 5, 0.4
local ENEL_HIT = 10 -- seconds of his damage in one hit, at his last upgrade
-- user, 2026-12-31: Captain puts traps on the track, only what walks over them is hit; half is an estimate. Auto Team and Auto Fill never pick him
local TRAPS = { usopp_ts_evolved = 0.5 }
-- user, 2027-01-01: nothing weakens true damage (Toji), so a team with him is taken when it scores this close to the best; the scores are no more exact than that
local NEAR = 0.95
local TOP = 9 -- units that are combined into teams
local HELD = 0.5 -- how much of the time the support keeps enemies slowed or frozen (Freezing Rapier); an estimate

local gear =
    { physical = 0, magic = 0, ["true"] = 0, chance = {}, crit = {}, summons = 0, cost = 0, held = 0, hill = 0, wheel = 0, room = {} }

local function short(damageType)
    return (tostring(damageType):gsub("_damage$", ""))
end
local function store()
    local cfg = Hub.Dungeon.cfg
    cfg.learn = cfg.learn or {}
    if (cfg.learn.version or 0) < 3 and cfg.learn.fix then
        if cfg.learn.version ~= 2 then
            cfg.learn.fix.megumi2_evolved = nil
        end
        cfg.learn.fix.elyssia_evolved = nil
    end
    cfg.learn.version = 3
    cfg.learn.curve, cfg.learn.fix, cfg.learn.air = cfg.learn.curve or {}, cfg.learn.fix or {}, cfg.learn.air or {}
    return cfg.learn
end
local function perSecond(t)
    return (t.damage or 0) / math.max(t.attack_cooldown or 1, 0.1)
end
local function readCurve(u)
    local out, damage, cooldown = {}, u.damage, u.attack_cooldown
    local last = perSecond(u)
    for _, l in u.upgrade do
        damage, cooldown = l.damage or damage, l.attack_cooldown or cooldown
        local now = perSecond({ damage = damage, attack_cooldown = cooldown })
        table.insert(out, l.cost or 0)
        table.insert(out, now - last)
        last = now
    end
    return out
end
local function curveOf(id, u)
    if u.upgrade and #u.upgrade > 0 then
        return readCurve(u)
    end
    local known = store().curve[id] or CURVES[id]
    if known then
        return known
    end
    local out, first = {}, perSecond(u)
    for i = 1, #GUESS, 2 do
        table.insert(out, GUESS[i])
        table.insert(out, GUESS[i + 1] * first)
    end
    return out
end
-- One copy as purchases with falling value per yen ({ cost, gain }); a level that gains little is bought together with the better one behind it.
local function purchases(u, curve, levels, mult, placeCost)
    local cost, dps = { placeCost }, { perSecond(u) * mult }
    for i = 1, math.min(levels, #curve / 2) do
        cost[i + 1] = cost[i] + curve[i * 2 - 1]
        dps[i + 1] = dps[i] + curve[i * 2] * mult
    end
    local out, at, haveCost, haveDps = {}, 0, 0, 0
    while at < #cost do
        local pick, best
        for i = at + 1, #cost do
            local n = (dps[i] - haveDps) / math.max(cost[i] - haveCost, 1)
            if n > 0 and (not best or n >= best) then
                pick, best = i, n
            end
        end
        if not pick then
            break
        end
        local steps = {}
        for i = at + 1, pick - 1 do
            table.insert(steps, { cost = cost[i] - haveCost, gain = dps[i] - haveDps })
        end
        table.insert(out, { cost = cost[pick] - haveCost, gain = dps[pick] - haveDps, rate = best, steps = steps, first = at == 0 })
        at, haveCost, haveDps = pick, cost[pick], dps[pick]
    end
    return out
end

-- The treasures of the run that favour some units over others, with their Forge levels. Called before anything else here.
-- What helps every unit alike (attack, cooldown, range, bosses, enemy speed) changes no choice. Power Scouter is taken to be in the boost the room shows
-- (x2.6 with it, x1.5 to x1.65 without, UNVERIFIED), so it is not added again.
-- room = what its modifiers do (src/mansion.lua): cost (added to every price), speed, range and length of the map (times), flying (share of the enemies), nostun, early, money (times BUDGETS).
function Power.carry(items, curses, room)
    room = room or {}
    gear = {
        physical = 0,
        magic = 0,
        ["true"] = 0,
        chance = {},
        crit = {},
        summons = 0,
        cost = room.cost or 0,
        held = 0,
        hill = 0,
        wheel = 0,
        room = room,
    }
    local dungeon = #items > 0 and Game.loader().load_core_service(script, "DungeonServiceCore")
    for _, id in items do
        local item = dungeon.run_item(id)
        for _, e in item and item.effects or {} do
            local stat, n = e.stat or "", e.amount or 0
            local kind = e.type == "stat_attr_add" and (stat:match("^_dmg_core_mul_(.+)$") or stat:match("^_dmg_hit_mul_(.+)_damage$"))
            local critKind, critStat = stat:match("^(%a+)_crit_(%a+)$")
            if kind and gear[kind] and type(gear[kind]) == "number" then -- physical, magic, true, held
                gear[kind] += n
            elseif e.type == "stat_add" and critKind then
                local t = critStat == "chance" and gear.chance or gear.crit
                t[critKind] = (t[critKind] or 0) + n
            elseif e.type == "summon_boost" then
                gear.summons += n
            elseif e.type == "unit_cost" then
                gear.cost += n
            elseif e.type == "hill_stat" and stat == "damage" then
                gear.hill += n
            end
        end
        if id == "warlord_wheel" and item then
            gear.wheel += item.amount or 0
        end
    end
    gear.cost = math.max(gear.cost, -0.5) -- the game's own limit
    if curses._curse_misfortune then -- no crits
        gear.chance = {}
    end
end
local function gearFactor(u, summons)
    local kind = short(u._base_damage_type or "physical")
    local crit = 1 + math.min(gear.chance[kind] or 0, 1) * (0.5 + (gear.crit[kind] or 0)) -- a crit is taken as +50% before treasures, UNVERIFIED
    return (1 + (gear[kind] or 0)) * crit * (summons and 1 + gear.summons or 1) * (u.hill_unit and 1 + gear.hill or 1)
end

local core
local function multiplier(o, stat)
    core = core or Game.loader().load_core_service(script, "UnitServiceCore")
    return core.calculate_static_stat_multiplier(o, o.xp or 0, stat)
end
local function strength(o, curses)
    if curses._curse_super_purity then -- traits do nothing
        o = table.clone(o)
        o.traits = {}
    end
    return multiplier(o, "damage") / math.max(multiplier(o, "attack_cooldown"), 0.1)
end
local function unique(o)
    for _, t in o.traits or {} do
        if t.trait == "unique" then
            return true
        end
    end
    return false
end
-- The room's boost and the curses on this attack type.
local function roomFactor(u, room, curses)
    local kind, boost = u._base_damage_type or "physical", 1
    if room.immune and short(room.immune) == short(kind) then
        return 0
    end
    for _, w in room.weak_against or {} do
        if (u._secondary_damage_types or {})[short(w.damage_type) .. "_damage"] or short(w.damage_type) == short(kind) then
            boost = math.max(boost, 1 + (w.amplification or 0)) -- 1.57 is the game's "x2.6" (format_weakness adds the 1)
        end
    end
    if kind == "magic" and curses._curse_mage or kind == "physical" and curses._curse_warrior then
        boost /= 2
    end
    -- Mansion: 100 halves the damage; true damage is never resisted
    for name, n in room.resist or {} do
        if short(kind) == name or (u._secondary_damage_types or {})[name .. "_damage"] then
            boost *= 100 / (100 + n)
        end
    end
    return boost
end
local function auto()
    return Core.config.autoplay or {}
end
-- How often one copy attacks per second, for the Ark's charges.
local function strikes(u, o)
    return 1 / math.max((u.attack_cooldown or 1) * (o and multiplier(o, "attack_cooldown") or 1), 0.5)
end
-- Attacks per second that charge the Ark, from all copies of the Zombie: she is a storm unit too. The Ark's own attack is 0, it hits with Enel's damage
-- (`_enel_owner_damage`, read live 2027-01-01), so her blessing is not counted for it.
function Power.charges(o, copies)
    local u = Game.data("Units")[o.unit_id]
    return (u._secondary_damage_types or {})[STORM] and strikes(u, o) * copies or 0
end
-- What a unit's damage is multiplied by in this room, besides its own stats.
local function worth(id, u, room, curses)
    local summons = u.attributes ~= nil and u.attributes.Summon == true
    local lost = summons and curses._curse_summoner
    return roomFactor(u, room, curses)
        * gearFactor(u, summons and not lost)
        * (store().fix[id] or 1)
        * (lost and 0.5 or 1)
        * (TRAPS[id] or 1)
        -- flying enemies take half from ground units without Anti-Air (the game's text); what is not known yet counts as without
        * (1 - 0.5 * ((u.hill_unit or u.hybrid_placement or store().air[id]) and 0 or room.flying or 0))
end
-- Megumi's last upgrade brings his Warlord.
local function ritual(id, u, curve, curses, blessing)
    if id ~= RITUAL or curses._curse_summoner then
        return curve
    end
    local own = perSecond(u)
    for i = 2, #curve, 2 do
        own += curve[i]
    end
    curve = table.clone(curve)
    curve[#curve] += own * WARLORD * (1 + (blessing or 0))
    return curve
end

local function copyCount(id, u, o, curses)
    local limit = ((auto().unit or {})[id] or {}).limit or 0
    if limit == -1 then
        return 0
    end
    if unique(o) or curses and curses._curse_solitude then
        return 1
    end
    local cap = id == SPAWNER and 4 or COPIES
    return math.min(u.spawn_cap or cap, cap, limit > 0 and limit or cap)
end
function Power.blessing(o, curses)
    local copies = copyCount(SPAWNER, Game.data("Units")[SPAWNER] or {}, o, curses)
    return BLESSING * copies, copies
end

-- One owned unit in one room, nil when it deals no damage there. curses = set of curse ids.
function Power.unit(uuid, o, room, curses)
    local Units = Game.data("Units")
    local id, u = o.unit_id, Units[o.unit_id]
    if not u or u.farm_amount or u._show_as_farm_unit or (u.damage or 0) <= 0 then
        return nil
    end
    local mine = (auto().unit or {})[id] or {}
    local copies = copyCount(id, u, o, curses)
    local power = strength(o, curses)
    local summons = u.attributes ~= nil and u.attributes.Summon == true
    local factor = worth(id, u, room, curses)
    if copies == 0 or factor <= 0 or power <= 0 then
        return nil
    end
    local cap = mine.ulimit or 0 -- the user's Upgrade Cap: 0 = maximum, -1 = last, -2 = never
    local c = {
        uuid = uuid,
        id = id,
        kind = short(u._base_damage_type or "physical"),
        summons = summons and not curses._curse_summoner,
        elements = u._secondary_damage_types or {},
        strikes = strikes(u, o) * copies,
        copies = copies,
        power = power,
        unique = unique(o) and not curses._curse_super_purity,
        buys = {},
        toFuse = u.cost or 0,
    }
    local curve = curveOf(id, u)
    local one = purchases(u, curve, cap == -2 and 0 or cap > 0 and cap or math.huge, power * factor, u.cost or 0)
    for _ = 1, copies do
        for _, b in one do
            table.insert(c.buys, b)
        end
    end
    -- The Warlord comes with Megumi's last upgrade and not a yen earlier: one purchase of everything up to him. Zombies strengthen only him.
    c.warlord = id == RITUAL
        and cap <= 0
        and cap > -1
        and not curses._curse_summoner
        and function(blessing)
            local cost, dps = u.cost or 0, perSecond(u)
            local full = ritual(id, u, curve, curses, blessing)
            for i = 1, #full, 2 do
                cost += full[i]
                dps += full[i + 1]
            end
            return cost, dps * power * factor
        end
    for i = 1, FUSE_AT do
        c.toFuse += curve[i * 2 - 1] or 0
    end
    c.fuses = (id == CARROT or id == VEGO) and auto().fuse ~= false and (cap == 0 or cap >= FUSE_AT)
    return c
end

-- Damage per second that `yen` buys, best value first.
local function spend(buys, yen)
    if yen < 0 then
        return 0
    end
    local n, blocked = 0, {}
    for _, b in buys do
        if not blocked[b.chain] then
            local buy = b
            if b.cost > yen then
                -- An unfinished bundle can buy real levels, but cannot unlock its successor.
                blocked[b.chain] = true
                buy = nil
                for _, step in b.steps or {} do
                    if step.cost <= yen and step.gain > (buy and buy.gain or 0) then
                        buy = step
                    end
                end
            end
            if buy then
                n += buy.gain * b.factor
                yen -= buy.cost
            end
        end
    end
    return n
end
local function shopping(parts) -- { { buys, factor }... } -> one list, best value first
    local out = {}
    for _, p in parts do
        local chain = #out + 1
        for _, b in p.buys do
            if b.first then
                chain = #out + 1
            end
            table.insert(
                out,
                {
                    cost = b.cost,
                    gain = b.gain,
                    factor = p.factor,
                    rate = b.rate * p.factor,
                    chain = chain,
                    steps = b.steps,
                    order = #out + 1,
                }
            )
        end
    end
    table.sort(out, function(a, b)
        if a.rate == b.rate then
            return a.order < b.order
        end
        return a.rate > b.rate
    end)
    return out
end
-- The two that fuse, as Vegito: both elements, both Uniques.
local function vegito(a, b, room, curses)
    local u = Game.data("Units")[VEGITO]
    if not u then
        return nil
    end
    return purchases(
        u,
        CURVES[VEGITO],
        math.huge,
        math.max(a.power, b.power) * (a.unique and b.unique and DOUBLE or 1) * worth(VEGITO, u, room, curses),
        0
    )
end
local function score(chosen, kind, helper, fused)
    local parts, carrot, vego, lord = {}, nil, nil, nil
    -- Warlord's Wheel: the element most of the damage units have
    local wheel, most, count = {}, 0, {}
    if gear.wheel > 0 then
        for _, c in chosen do
            for e in c.elements do
                count[e] = (count[e] or 0) + 1
                most = math.max(most, count[e])
            end
        end
        local names = {}
        for e, n in count do
            if n == most then
                table.insert(names, e)
            end
        end
        table.sort(names)
        for _, c in chosen do
            wheel[c] = names[1] and c.elements[names[1]] and 1 + gear.wheel or 1
        end
    end
    local room = gear.room
    local holds = helper.all and not room.nostun and 1 - (room.flying or 0) or 0 -- flying enemies are not slowed from the ground
    local function held(c)
        local reach = (c and c.id == RITUAL and WARLORD_REACH or 1) * (room.range or 1)
        return 1 + holds * ((1 + math.min(SUPPORT * (room.speed or 1) / reach / (room.length or 1), 1)) * (1 + gear.held * HELD) - 1)
    end
    local enel, storm = nil, helper.strikes or 0
    for _, c in chosen do
        enel = enel or c.id == ENEL and c
        storm += c.elements[STORM] and c.strikes or 0
    end
    -- the cloud for every storm unit, the bolts for Enel (one of his copies owns the Ark)
    local function ark(c, charges)
        if not enel then
            return 1
        end
        return ((not c or c.elements[STORM]) and 1 + CLOUD or 1) * (c == enel and 1 + BOLT * ENEL_HIT * charges / enel.copies or 1)
    end
    for _, c in chosen do
        local f = (c.kind == kind and 1 + BUFF or 1) * held(c) * (wheel[c] or 1)
        f *= ark(c, storm)
        local blessed = helper.spawns and c.summons and c.id ~= ENEL and not c.warlord and 1 + helper.spawns or 1
        table.insert(parts, { buys = c.buys, factor = f * blessed, c = c })
        if c.warlord then
            local cost, gain = c.warlord(helper.spawns)
            lord = { c = c, cost = cost, gain = gain * f }
        end
        carrot = carrot or c.fuses and c.id == CARROT and c
        vego = vego or c.fuses and c.id == VEGO and c
    end
    local list, total, after, price = shopping(parts), 0, nil, 0
    if carrot and vego and fused then
        price = carrot.toFuse + vego.toFuse
        local charges = storm - (carrot.strikes or 0) + strikes(Game.data("Units")[VEGITO])
        local rest = {
            {
                buys = fused,
                factor = (kind == "physical" and 1 + BUFF or 1) * held() * math.max(wheel[carrot] or 1, wheel[vego] or 1) * ark(
                    nil,
                    charges
                ),
            },
        }
        for _, p in parts do
            if p.c ~= carrot and p.c ~= vego then
                if p.c == enel then
                    p = { buys = p.buys, factor = p.factor / ark(enel, storm) * ark(enel, charges), c = p.c }
                end
                table.insert(rest, p)
            end
        end
        after = shopping(rest)
    end
    if lord then
        local others = {}
        for _, p in parts do
            if p.c ~= lord.c then
                table.insert(others, p)
            end
        end
        lord.rest = shopping(others)
    end
    local last = 0
    for i, yen in room.early and EARLY or BUDGETS do
        yen = yen * (room.money or 1) / (1 + gear.cost) - (helper.price or 0)
        local n = spend(list, yen)
        if after and yen > price then
            -- Vegito only fights from the moment both halves are paid (about 112,000 yen), not for the whole last part of the room
            local share = math.min((yen - price) / (yen - last), 1)
            n += math.max(spend(after, yen - price) - n, 0) * share
        end
        last = yen
        if lord and yen >= lord.cost then
            n = math.max(n, lord.gain + spend(lord.rest, yen - lord.cost))
        end
        total += n * (room.early and EVEN or WEIGHTS)[i]
    end
    return total
end

-- Teams of `size` places, strongest first: { units = { uuid... }, kind = buffer kind or nil, helper = uuid or nil, score }.
-- buffers = { physical = uuid, magic = uuid }; helpers = { { uuid, spawns = Zombie's blessing, price, all = the user's support }... }
function Power.teams(list, size, buffers, helpers, room, curses)
    for _, c in list do
        c.alone = score({ c }, nil, {}, nil)
    end
    table.sort(list, function(a, b)
        if a.alone ~= b.alone then
            return a.alone > b.alone
        end
        return a.uuid < b.uuid
    end)
    local top, reserves, carrot, vego = {}, {}, nil, nil
    local enel, storms = false, 0
    for _, c in list do
        enel = enel or c.id == ENEL
    end
    for i, c in list do
        -- with Enel the two best storm units behind the others are tried too: weak ones still charge his Ark
        local charger = enel and i > TOP and c.elements[STORM] and c.id ~= ENEL and storms < 2
        storms += charger and 1 or 0
        if i <= TOP or c.fuses or c.id == ENEL or charger then
            table.insert(top, c)
        else
            table.insert(reserves, c)
        end
        carrot, vego = c.fuses and c.id == CARROT and c or carrot, c.fuses and c.id == VEGO and c or vego
    end
    local fused = carrot and vego and vegito(carrot, vego, room, curses) or nil
    local out = {}
    local function add(kind, helper)
        local slots = size - (kind and 1 or 0) - (helper.uuid and 1 or 0)
        if slots < 1 then
            return
        end
        -- Keep the original teams and admit one challenger scored with this exact support setup.
        local candidates = {}
        for _, c in top do
            if c.uuid ~= helper.uuid then
                table.insert(candidates, c)
            end
        end
        if kind or helper.uuid then
            local best, value = nil, 0
            for _, c in reserves do
                if c.uuid ~= helper.uuid then
                    local supported = score({ c }, kind, helper, nil)
                    if supported > value then
                        best, value = c, supported
                    end
                end
            end
            if best then
                table.insert(candidates, best)
            end
        end
        local places = math.min(slots, #candidates)
        if places == 0 then
            return
        end
        local function go(from, chosen)
            if #chosen == places then
                local ids, pure, alone = {}, false, 0
                for i, c in chosen do
                    ids[i] = c.uuid
                    alone += c.alone
                    pure = pure or c.kind == "true"
                end
                table.insert(
                    out,
                    {
                        units = ids,
                        kind = kind,
                        helper = helper.uuid,
                        pure = pure,
                        alone = alone,
                        score = score(chosen, kind, helper, fused),
                    }
                )
                return
            end
            for i = from, #candidates - (places - #chosen) + 1 do
                local nextOne = table.clone(chosen)
                table.insert(nextOne, candidates[i])
                go(i + 1, nextOne)
            end
        end
        go(1, {})
    end
    for _, helper in { {}, table.unpack(helpers) } do
        add(nil, helper)
        for _, kind in { "physical", "magic" } do
            if buffers[kind] then
                add(kind, helper)
            end
        end
    end
    table.sort(out, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        if a.alone ~= b.alone then -- one unit can take all the yen: then the stronger partner (room 272: nine teams tied, Captain came along and dealt 0)
            return a.alone > b.alone
        end
        return table.concat(a.units, ",") < table.concat(b.units, ",")
    end)
    for i, t in out do
        if t.score < out[1].score * NEAR then
            break
        end
        if t.pure then
            table.insert(out, 1, table.remove(out, i))
            break
        end
    end
    return out
end
Power.SPAWNER, Power.TRAPS = SPAWNER, TRAPS

-- Best damage per yen the next upgrades of a standing unit give, when `yen` more can be spent in this room; nil = nothing worth it.
-- A dear step counts together with the ones behind it only if the money reaches that far: Elyssia's 35,000 pays off through the 70,000 after it.
-- goal = the last level the user's Upgrade Cap allows; hotbar = the entries { id, owned } of the match.
function Power.rate(id, lvl, goal, yen, hotbar, room, curses)
    local u, o, pair, double = Game.data("Units")[id], nil, {}, not curses._curse_super_purity
    for _, h in hotbar do
        if h.id == CARROT or h.id == VEGO then
            pair[h.id] = strength(h.owned, curses)
            double = double and unique(h.owned)
        end
        o = h.id == id and h.owned or o
    end
    local both = pair[CARROT] and pair[VEGO] and math.max(pair[CARROT], pair[VEGO]) * (double and DOUBLE or 1)
    if not u or not o and not (id == VEGITO and both) then
        return nil
    end
    local mult = (o and strength(o, curses) or both) * worth(id, u, room, curses)
    local curve = ritual(id, u, curveOf(id, u), curses)
    local enel, charges = nil, 0
    for _, h in hotbar do
        local hu = Game.data("Units")[h.id]
        enel = enel or h.id == ENEL and h.owned
        if hu and (hu._secondary_damage_types or {})[STORM] then
            charges += strikes(hu, h.owned) * copyCount(h.id, hu, h.owned, curses)
        end
    end
    if enel then
        mult *= (u._secondary_damage_types or {})[STORM] and 1 + CLOUD or 1
        mult *= id == ENEL and 1 + BOLT * ENEL_HIT * charges / math.max(1, copyCount(ENEL, u, enel, curses)) or 1
    end
    local best, cost, gain, own = nil, 0, 0, perSecond(u) * mult
    local scale = 1 + gear.cost
    for i = 1, lvl do
        own += (curve[i * 2] or 0) * mult
    end
    for i = lvl + 1, math.min(goal, #curve / 2) do
        cost += curve[i * 2 - 1] * scale
        gain += curve[i * 2] * mult
        if i > lvl + 1 and cost > yen then
            break
        end
        best = math.max(best or -math.huge, gain / math.max(cost, 1))
        -- half of Vegito for each of the two, against what it does now
        if i == FUSE_AT and both and (id == CARROT or id == VEGO) and auto().fuse ~= false and cost <= yen then
            local v = Game.data("Units")[VEGITO]
            local half = v and perSecond(v) * both * worth(VEGITO, v, room, curses) / 2 or 0
            best = math.max(best, (half - own) / math.max(cost, 1))
        end
    end
    return best and best > 0 and best or nil
end

-- After a fight: the upgrade numbers of the units that were there, and how their damage compares with what was expected of them.
-- units = { { id, o = owned unit or nil (spawns, Vegito), damage = dealt by all its copies }... }
-- What a spawn deals is counted apart from its summoner (seen 2027-01-01: Warlord 16,613k, Megumi 280k), so it is added to it here.
local SPAWN_OF =
    { mahoraga = "megumi2_evolved", elyssia_eel = "elyssia_evolved", elyssia_jellyfish = "elyssia_evolved", enel_ship = "enel_evolved" }
local KIND_OF = { erwin = "physical", wendy = "magic", leafa_evolved = "magic" }
function Power.learn(units, room, curses, logOnly)
    local s, Units = store(), Game.data("Units")
    -- Until total_spent is verified under price modifiers, retain the observations without changing ratings.
    local dealt, expected, text, mixed = 0, 0, {}, logOnly == true or gear.cost ~= 0
    local byId, all, buff, helper = {}, units, nil, {}
    units = {}
    for _, e in all do
        byId[e.id] = e
        buff = buff or KIND_OF[e.id]
        helper.spawns = helper.spawns or e.id == SPAWNER and e.o and Power.blessing(e.o, curses) or nil
    end
    for _, e in all do
        local from = byId[SPAWN_OF[e.id] or ""]
        if from then
            from.spawned = (from.spawned or 0) + e.damage
        else
            table.insert(units, e)
        end
    end
    for _, e in units do
        local u = Units[e.id]
        if u and u.upgrade and #u.upgrade > 0 and (u.damage or 0) > 0 then
            s.curve[e.id] = readCurve(u)
        end
        -- Elyssia attacks through summons. A parent counter may already include their damage.
        if e.id == "elyssia_evolved" and e.spawned and e.spawned > 0 then
            e.damage = 0
        end
        if e.damage > 0 then
            table.insert(text, ("%s %.0fk"):format(e.id, e.damage / 1000))
        end
        if e.spawned then
            table.insert(text, ("%s spawns %.0fk"):format(e.id, e.spawned / 1000))
            e.damage += e.spawned
        end
        -- No hits or untracked minions give no reliable damage share for either side.
        local summon = u and u.attributes and u.attributes.Summon
        local measured = e.damage > 0 and e.id ~= "elyssia_evolved" and (not summon or (e.spawned or 0) > 0)
        local c = measured and e.o and Power.unit("", e.o, room, curses)
        e.power = c and score({ c }, buff, helper, nil) or 0
        if e.power > 0 and e.spent and not (c.warlord and e.spawned) then -- by the yen it really got
            local purchasesMade = shopping({ { buys = c.buys, factor = 1 } })
            e.power *= spend(purchasesMade, e.spent) / math.max(spend(purchasesMade, BUDGETS[3]), 1)
        end
        -- what a fused pair would have dealt apart is not known (Vegito is nobody's own unit): such a room is only logged
        mixed = mixed or not e.o or e.id == ENEL -- his Ark deals a part of every storm unit's damage
        if e.power > 0 then
            dealt += e.damage
            expected += e.power
        end
    end
    for _, e in mixed and {} or units do
        if e.power > 0 and dealt > 0 and e.power < expected then
            -- a small step each time: one room with a bad spot must not write a unit off
            local step = math.clamp((e.damage / dealt) / (e.power / expected), 0.25, 4) ^ 0.3
            s.fix[e.id] = math.clamp((s.fix[e.id] or 1) * step, 0.25, 4)
        end
    end
    Core.log("dungeon damage:", #text > 0 and table.concat(text, ", ") or "nothing measured", mixed and "(only logged)" or "")
    return units
end

return Power

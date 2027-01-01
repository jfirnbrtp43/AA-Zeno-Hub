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
local BUDGETS = { 30000, 75000, 150000 } -- yen for damage units early, halfway and at the boss (measured in 25 rooms: 125,000 to 180,000 at the end)
local COPIES = 3 -- the game's own default cap
local BUFF = 0.6 -- a buffer's average gain over a room: up to +100% once its chain runs, nothing before that
local SPAWNER, SPAWNS = "giselle_evolved", 0.7 -- user: Zombie about doubles the damage of Elyssia's and Megumi's spawns, while they are in her range
local SUPPORT = 0.3 -- what the user's support (Snow Reaper: slows and freezes) is worth to the whole team; an estimate
local CARROT, VEGO, VEGITO, FUSE_AT = "goku_ssj3_evolved", "vegeta_majin_evolved", "vegito", 7
-- Vegito from two Uniques, against the better one's multiplier: 3.88M per 3.99 s at level 2 (5,833 base damage per second) = x167, Carrot has x69.
-- One measurement, 2026-11-01, on this account. Any other pair is taken as the better one's.
local DOUBLE = 2.4
-- Megumi's Warlord (free, at his last upgrade): 1,632k per 2.48 s against Megumi's own 1,024k per 4.55 s, measured 2026-12-26 in Boss mode
local RITUAL, WARLORD = "megumi2_evolved", 2.9
-- user, 2026-12-31: Captain puts traps on the track, only what walks over them is hit; half is an estimate, learn corrects it
local TRAPS = { usopp_ts_evolved = 0.5 }
-- user, 2027-01-01: nothing weakens true damage (Toji), so a team with him is taken when it scores this close to the best; the scores are no more exact than that
local NEAR = 0.95
local TOP = 9 -- units that are combined into teams
local HELD = 0.5 -- how much of the time the support keeps enemies slowed or frozen (Freezing Rapier); an estimate

local gear = { physical = 0, magic = 0, ["true"] = 0, chance = {}, crit = {}, summons = 0, cost = 0, held = 0, hill = 0, wheel = 0 }

local function short(damageType)
    return (tostring(damageType):gsub("_damage$", ""))
end
local function store()
    local cfg = Hub.Dungeon.cfg
    cfg.learn = cfg.learn or {}
    cfg.learn.curve, cfg.learn.fix = cfg.learn.curve or {}, cfg.learn.fix or {}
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
        table.insert(out, { cost = cost[pick] - haveCost, gain = dps[pick] - haveDps, rate = best })
        at, haveCost, haveDps = pick, cost[pick], dps[pick]
    end
    return out
end

-- The treasures of the run that favour some units over others, with their Forge levels. Called before anything else here.
-- What helps every unit alike (attack, cooldown, range, bosses, enemy speed) changes no choice. Power Scouter is taken to be in the boost the room shows
-- (x2.6 with it, x1.5 to x1.65 without, UNVERIFIED), so it is not added again.
function Power.carry(items, curses)
    gear = { physical = 0, magic = 0, ["true"] = 0, chance = {}, crit = {}, summons = 0, cost = 0, held = 0, hill = 0, wheel = 0 }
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
            boost = math.max(boost, w.amplification or 1)
        end
    end
    if kind == "magic" and curses._curse_mage or kind == "physical" and curses._curse_warrior then
        boost /= 2
    end
    return boost
end
local function auto()
    return Core.config.autoplay or {}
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
end
-- Megumi's last upgrade brings his Warlord.
local function ritual(id, u, curve, curses)
    if id ~= RITUAL or curses._curse_summoner then
        return curve
    end
    local own = perSecond(u)
    for i = 2, #curve, 2 do
        own += curve[i]
    end
    curve = table.clone(curve)
    curve[#curve] += own * WARLORD
    return curve
end

-- One owned unit in one room, nil when it deals no damage there. curses = set of curse ids.
function Power.unit(uuid, o, room, curses)
    local Units = Game.data("Units")
    local id, u = o.unit_id, Units[o.unit_id]
    if not u or u.farm_amount or u._show_as_farm_unit or (u.damage or 0) <= 0 then
        return nil
    end
    local mine = (auto().unit or {})[id] or {}
    local copies = math.min(u.spawn_cap or COPIES, COPIES, (mine.limit or 0) > 0 and mine.limit or COPIES)
    if unique(o) then
        copies = 1
    end
    if curses._curse_solitude then
        copies = 1
    end
    local power = strength(o, curses)
    local summons = u.attributes ~= nil and u.attributes.Summon == true
    local factor = worth(id, u, room, curses)
    if mine.limit == -1 or factor <= 0 or power <= 0 then
        return nil
    end
    local cap = mine.ulimit or 0 -- the user's Upgrade Cap: 0 = maximum, -1 = last, -2 = never
    local c = {
        uuid = uuid,
        id = id,
        kind = short(u._base_damage_type or "physical"),
        summons = summons and not curses._curse_summoner,
        elements = u._secondary_damage_types or {},
        power = power,
        unique = unique(o) and not curses._curse_super_purity,
        buys = {},
        toFuse = u.cost or 0,
    }
    local curve = ritual(id, u, curveOf(id, u), curses)
    local one = purchases(u, curve, cap == -2 and 0 or cap > 0 and cap or math.huge, power * factor, u.cost or 0)
    for _ = 1, copies do
        for _, b in one do
            table.insert(c.buys, b)
        end
    end
    for i = 1, FUSE_AT do
        c.toFuse += curve[i * 2 - 1] or 0
    end
    c.fuses = (id == CARROT or id == VEGO) and auto().fuse ~= false and (cap == 0 or cap >= FUSE_AT)
    return c
end

-- Damage per second that `yen` buys, best value first.
local function spend(buys, yen)
    local n = 0
    for _, b in buys do
        if yen <= 0 then
            break
        end
        local part = math.min(1, yen / b.cost)
        n += b.gain * part * b.factor
        yen -= b.cost
    end
    return n
end
local function shopping(parts) -- { { buys, factor }... } -> one list, best value first
    local out = {}
    for _, p in parts do
        for _, b in p.buys do
            table.insert(out, { cost = b.cost, gain = b.gain, factor = p.factor, rate = b.rate * p.factor })
        end
    end
    table.sort(out, function(a, b)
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
    local parts, carrot, vego = {}, nil, nil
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
    local all = helper.all and (1 + SUPPORT) * (1 + gear.held * HELD) or 1
    for _, c in chosen do
        local f = (c.kind == kind and 1 + BUFF or 1) * (helper.spawns and c.summons and 1 + SPAWNS or 1) * all * (wheel[c] or 1)
        table.insert(parts, { buys = c.buys, factor = f, c = c })
        carrot = carrot or c.fuses and c.id == CARROT and c
        vego = vego or c.fuses and c.id == VEGO and c
    end
    local list, total, after, price = shopping(parts), 0, nil, 0
    if carrot and vego and fused then
        price = carrot.toFuse + vego.toFuse
        local rest =
            { { buys = fused, factor = (kind == "physical" and 1 + BUFF or 1) * all * math.max(wheel[carrot] or 1, wheel[vego] or 1) } }
        for _, p in parts do
            if p.c ~= carrot and p.c ~= vego then
                table.insert(rest, p)
            end
        end
        after = shopping(rest)
    end
    for _, yen in BUDGETS do
        yen /= 1 + gear.cost
        total += after and yen > price and spend(after, yen - price) or spend(list, yen)
    end
    return total / #BUDGETS
end

-- Teams of `size` places, strongest first: { units = { uuid... }, kind = buffer kind or nil, helper = uuid or nil, score }.
-- buffers = { physical = uuid, magic = uuid }; helpers = { { uuid, spawns = Zombie, all = the user's support }... }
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
    local top, carrot, vego = {}, nil, nil
    for i, c in list do
        if i <= TOP or c.fuses then
            table.insert(top, c)
        end
        carrot, vego = c.fuses and c.id == CARROT and c or carrot, c.fuses and c.id == VEGO and c or vego
    end
    local fused = carrot and vego and vegito(carrot, vego, room, curses) or nil
    local out = {}
    local function add(kind, helper)
        local places = math.min(size - (kind and 1 or 0) - (helper.uuid and 1 or 0), #top)
        if places < 1 then
            return
        end
        local function go(from, chosen)
            if #chosen == places then
                local ids, pure = {}, false
                for i, c in chosen do
                    ids[i] = c.uuid
                    pure = pure or c.kind == "true"
                end
                table.insert(
                    out,
                    { units = ids, kind = kind, helper = helper.uuid, pure = pure, score = score(chosen, kind, helper, fused) }
                )
                return
            end
            for i = from, #top do
                if top[i].uuid ~= helper.uuid then
                    local nextOne = table.clone(chosen)
                    table.insert(nextOne, top[i])
                    go(i + 1, nextOne)
                end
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
function Power.learn(units, room, curses)
    local s, Units = store(), Game.data("Units")
    local dealt, expected, text, mixed = 0, 0, {}, false
    for _, e in units do
        local u = Units[e.id]
        if u and u.upgrade and #u.upgrade > 0 and (u.damage or 0) > 0 then
            s.curve[e.id] = readCurve(u)
        end
        if e.damage > 0 then
            table.insert(text, ("%s %.0fk"):format(e.id, e.damage / 1000))
        end
        local c = e.o and Power.unit("", e.o, room, curses)
        e.power = c and score({ c }, nil, {}, nil) or 0
        -- whose total the damage of spawns and of a fused pair counts for is not known yet: such a room is only logged
        mixed = mixed or not e.o or c ~= nil and (c.summons or c.fuses)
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
end

return Power

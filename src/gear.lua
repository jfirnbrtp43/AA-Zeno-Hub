-- Curse Advisor, Relic Advisor & Auto Equip Relic (docs/features/curse-advisor.md).
-- Pure math + solver work offline in Lune regression tests; live actions (equip/unequip relics, roll curses) run in the lobby.
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local Gear = {}

local cfg = Core.config.gear or {}
Core.config.gear = cfg
if cfg.autoRelics == nil then
    cfg.autoRelics = false
end
if cfg.spiritTown == nil then
    cfg.spiritTown = false
end
if cfg.minGain == nil then
    cfg.minGain = 5 -- minimum net DPS % gain for Auto-Roll Curses to stop
end
if cfg.keepFingers == nil then
    cfg.keepFingers = 0 -- Cursed Tokens (sukuna_finger) to keep
end
if cfg.onlyBestCombo == nil then
    cfg.onlyBestCombo = true -- require the unit's recommended curse combo when auto-rolling
end

Gear.cfg = cfg
Gear.rolling = false
Gear.rollStatus = "Idle"
Gear.relicStatus = "Ready"

local MAX_EQUIPPED_FALLBACK = 6
local CURSE_MIN, CURSE_MAX = 0.04, 0.10 -- observed roll bounds (4% to 10%)
local BUFFERS = { erwin = true, wendy = true, leafa_evolved = true, kisuke_evolved = true }
local MEGUMINS = { megumin = true, megumin_evolved = true }
local STAT_LABEL = { damage = "DMG", attack_cooldown = "SPA", range = "RNG" }
local ALL_STATS = { "damage", "attack_cooldown", "range" }

-- ---- safe game service readers (work both live and with offline stubs) ---------------------------------------------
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

function Gear.maxEquipped()
    local gs = getData("GameplaySettings")
    return (gs and gs.MAX_EQUIPPED_RELICS) or MAX_EQUIPPED_FALLBACK
end

function Gear.collection()
    local pd = Game.profile and Game.profile()
    if pd and pd.collection then
        return pd.collection
    end
    local s = getSession()
    return s and s.collection and s.collection.collection_profile_data or nil
end

function Gear.inventory()
    local pd = Game.profile and Game.profile()
    if pd and pd.inventory then
        return pd.inventory
    end
    local s = getSession()
    return s and s.inventory and s.inventory.inventory_profile_data or nil
end

function Gear.ownedUnits()
    local col = Gear.collection()
    return (col and col.owned_units) or {}
end

function Gear.equippedTeam()
    local col = Gear.collection()
    if not col then
        return {}
    end
    local byUuid = {}
    for _, u in col.owned_units or {} do
        byUuid[u.uuid] = u
    end
    local out = {}
    for _, uuid in col.equipped_units or {} do
        if uuid and byUuid[uuid] then
            table.insert(out, byUuid[uuid])
        end
    end
    return out
end

function Gear.ownedRelics()
    local inv = Gear.inventory()
    local Items = getData("Items")
    local out = {}
    if not (inv and inv.unique_items) then
        return out
    end
    for _, it in inv.unique_items do
        local u = it._unique_item_data and it._unique_item_data._unique_relic_data
        local def = Items[it.item_id]
        if u and def and def.item_group == "Relics" then
            table.insert(out, {
                uuid = it.uuid,
                item_id = it.item_id,
                name = def.name or it.item_id,
                unique_equip = def.unique_equip == true,
                main_damage_type = def.main_damage_type,
                equipped_unit_uuid = u._equipped_unit_uuid,
                buffs = u._core_damage_type_buffs or {},
                effects = u._unique_relic_effects or {},
            })
        end
    end
    return out
end

function Gear.fingerCount()
    local s = getSession()
    if s and s.inventory and s.inventory.get_number_of_owned_item then
        local ok, n = pcall(s.inventory.get_number_of_owned_item, s.inventory, "sukuna_finger")
        if ok and type(n) == "number" then
            return n
        end
    end
    local inv = Gear.inventory()
    return (inv and inv.normal_items and inv.normal_items.sukuna_finger) or 0
end

-- ---- Curse Advisor (exact UnitServiceCore.calculate_static_stat_multiplier formula) --------------------------------
local function unitRole(u, uDef)
    local id = u.unit_id or ""
    if BUFFERS[id] or id:find("^hoshino") then
        return "buffer"
    end
    if MEGUMINS[id] then
        return "megumin"
    end
    if uDef and (uDef.farm_amount or (uDef.damage or 0) <= 0) then
        return "farm"
    end
    return "dps"
end

local function traitLabel(u)
    local t = u.traits and u.traits[1] and u.traits[1].trait or u.trait
    if not t or t == "" then
        return "None"
    end
    local Traits = getData("Traits")
    if Traits and Traits[t] and Traits[t].name then
        return Traits[t].name
    end
    return tostring(t):gsub("^%l", string.upper)
end

local function baseTraitAndStat(u, traitCore)
    if traitCore then
        local ok, td, sd, tc, sc, tr, sr = pcall(function()
            return traitCore.calculate_trait_multiplier(u, "damage"),
                traitCore.calculate_total_stat_multiplier(u, "damage"),
                traitCore.calculate_trait_multiplier(u, "cooldown"),
                traitCore.calculate_total_stat_multiplier(u, "cooldown"),
                traitCore.calculate_trait_multiplier(u, "range"),
                traitCore.calculate_total_stat_multiplier(u, "range")
        end)
        if ok and td and tc and tr then
            return td, sd or 1, tc, sc or 1, tr, sr or 1
        end
    end
    -- Offline / fallback defaults from trait name when TraitServiceCore is unavailable
    local raw = (u.traits and u.traits[1] and u.traits[1].trait) or u.trait or ""
    local trait = tostring(raw):lower()
    local td, tc, tr = 1, 1, 1
    if trait == "unique" then
        td, tc, tr = 4.0, 0.9, 1.1
    elseif trait == "golden" then
        td = 1.0
    elseif trait == "divine" then
        td, tc, tr = 1.2, 0.875, 1.2
    elseif trait == "celestial" then
        td, tc, tr = 1.1, 0.9, 1.1
    elseif trait == "reaper" then
        td = 1.15
    elseif trait == "godspeed" then
        tc = 0.8
    end
    return td, 1, tc, 1, tr, 1
end

-- Exact DPS % and Range % change of applying curse (posStat, posMod, negStat, negMod) relative to uncursed.
-- For attack_cooldown, a negative mod (e.g. -0.08) is the GOOD buff, and positive (+0.08) is the BAD debuff.
local function evalCurse(role, td, sd, tc, sc, tr, sr, posStat, posMod, negStat, negMod)
    local cd, cc, cr = 0, 0, 0
    local function add(st, mod)
        if st == "damage" then
            cd += mod
        elseif st == "attack_cooldown" then
            cc += mod
        elseif st == "range" then
            cr += mod
        end
    end
    if posStat then
        add(posStat, posMod)
    end
    if negStat then
        add(negStat, negMod)
    end

    if role == "farm" then
        return 0, 0
    end
    if role == "buffer" then
        -- Active ability cooldown ignores traits/stats (v128 = true in UnitServiceCore): active_cd = max(0.6, 1 + cc)
        local activeBase = 1
        local activeNew = math.max(0.6, 1 + cc)
        local cdGain = (activeBase / activeNew - 1) * 100
        local rngPct = ((tr + cr) / math.max(tr, 0.01) - 1) * 100
        return cdGain, rngPct
    end
    if role == "megumin" then
        -- UnitServiceCore lines 795-830: cooldown stays 1; negative cc adds to v140 for BOTH damage & range
        local function v140(cSpa)
            local negOnly = cSpa < 0 and cSpa or 0
            local tClamp = math.clamp(tc, 0, 1)
            local sClamp = math.clamp(sc, 0, 1)
            local v = 1 - sClamp * math.clamp(tClamp + negOnly, 0, 1)
            return math.max(0, v) + 1
        end
        local baseV140 = v140(0)
        local newV140 = v140(cc)
        local dmgRatio = ((td + cd) / math.max(td, 0.01)) * (newV140 / baseV140)
        local rngRatio = ((tr + cr) / math.max(tr, 0.01)) * (newV140 / baseV140)
        return (dmgRatio - 1) * 100, (rngRatio - 1) * 100
    end

    local dmgRatio = (td + cd) / math.max(td, 0.01)
    local spaBase = math.max(0.6, sc * tc)
    local spaNew = math.max(0.6, sc * (tc + cc))
    local spaRatio = spaBase / spaNew
    local rngRatio = (tr + cr) / math.max(tr, 0.01)
    return (dmgRatio * spaRatio - 1) * 100, (rngRatio - 1) * 100
end

local function signedMod(stat, mag, isPositive)
    if stat == "attack_cooldown" then
        return isPositive and -mag or mag
    end
    return isPositive and mag or -mag
end

local function comboName(posStat, negStat)
    local p = posStat == "attack_cooldown" and "-SPA" or ("+" .. (STAT_LABEL[posStat] or posStat))
    local n = negStat == "attack_cooldown" and "+SPA" or ("-" .. (STAT_LABEL[negStat] or negStat))
    return p .. " / " .. n
end

-- Evaluate a unit's current curse and determine the best combo, theoretical ceiling, break-even, and verdict.
-- opts: { traitCore = ..., units = ..., minGain = number }
function Gear.curseInfo(u, opts)
    opts = opts or {}
    local Units = opts.units or getData("Units")
    local uDef = Units[u.unit_id]
    local role = unitRole(u, uDef)
    local traitCore = opts.traitCore
    if traitCore == nil then
        traitCore = getService("core", "TraitServiceCore")
    end
    local td, sd, tc, sc, tr, sr = baseTraitAndStat(u, traitCore)

    -- Find the best combo across all 6 (pos, neg) pairs using typical roll (7% / 7%) + small range tiebreaker
    local bestPos, bestNeg, bestScore, bestMaxDps, bestTypicalDps = "attack_cooldown", "damage", -1e9, 0, 0
    if role ~= "farm" then
        for _, p in ALL_STATS do
            for _, n in ALL_STATS do
                if p ~= n then
                    local typDps, typRng = evalCurse(role, td, sd, tc, sc, tr, sr, p, signedMod(p, 0.07, true), n, signedMod(n, 0.07, false))
                    local maxDps = evalCurse(role, td, sd, tc, sc, tr, sr, p, signedMod(p, CURSE_MAX, true), n, signedMod(n, CURSE_MIN, false))
                    -- Value range (~0.35 weight for path coverage) so -DMG beats -RNG on Unique/buffers, while -RNG beats -DMG on non-Unique
                    local score = typDps + typRng * 0.35
                    if score > bestScore then
                        bestPos, bestNeg, bestScore, bestMaxDps, bestTypicalDps = p, n, score, maxDps, typDps
                    end
                end
            end
        end
    end

    local c = u.further_modifiers and u.further_modifiers.cursed
    local hasCurse = type(c) == "table" and type(c.positive_buff) == "table" and type(c.negative_buff) == "table"
    local curDps, curRng = 0, 0
    local curText = "No curse"
    local isBestCombo = false
    if hasCurse then
        local pb, nb = c.positive_buff, c.negative_buff
        curDps, curRng = evalCurse(role, td, sd, tc, sc, tr, sr, pb.stat_id, pb.stat_mod or 0, nb.stat_id, nb.stat_mod or 0)
        isBestCombo = (pb.stat_id == bestPos and nb.stat_id == bestNeg)
        local function fmt(b)
            local v = (b.stat_mod or 0) * 100
            return string.format("%s%.1f%% %s", v >= 0 and "+" or "", v, STAT_LABEL[b.stat_id] or b.stat_id)
        end
        curText = fmt(pb) .. " / " .. fmt(nb)
    end

    local quality = (bestMaxDps > 0.05) and math.clamp(curDps / bestMaxDps * 100, -100, 100) or 0
    local verdict, reason
    if role == "farm" then
        verdict, reason = "SKIP", "Farms don't benefit from curses"
    elseif not hasCurse then
        verdict = "NONE"
        reason = "Roll for " .. comboName(bestPos, bestNeg) .. string.format(" (up to +%.1f%%)", bestMaxDps)
    elseif curDps < -0.05 then
        verdict = "HURTS"
        reason = string.format("Net %.1f%% DPS — worse than no curse, reroll!", curDps)
    else
        local minKeep = opts.minGain or cfg.minGain or 5
        local floorPct = math.min(minKeep, bestMaxDps * 0.72)
        if isBestCombo and (curDps >= floorPct or quality >= 72) then
            verdict = "KEEP"
            reason = string.format("Strong roll (%.0f%% of max +%.1f%%)", quality, bestMaxDps)
        elseif curDps >= bestMaxDps * 0.50 then
            verdict = isBestCombo and "DECENT" or "REROLL"
            reason = isBestCombo
                    and string.format("Usable (%.0f%% of max), reroll for > +%.1f%%", quality, floorPct)
                or string.format("Wrong combo — want %s (up to +%.1f%%)", comboName(bestPos, bestNeg), bestMaxDps)
        else
            verdict = "REROLL"
            reason = string.format("Low net gain (+%.1f%% vs +%.1f%% max) — reroll", curDps, bestMaxDps)
        end
    end

    -- Break-even note: when negative is DMG on a normal DPS, tell the user what max -DMG breaks even with their SPA roll
    local breakEven
    if hasCurse and role == "dps" and c.positive_buff.stat_id == "attack_cooldown" and c.negative_buff.stat_id == "damage" then
        local spaBase = math.max(0.6, sc * tc)
        local spaNew = math.max(0.6, sc * (tc + (c.positive_buff.stat_mod or 0)))
        local spaRatio = spaBase / spaNew
        -- Break-even when (td + c_dmg) / td * spaRatio = 1  =>  -c_dmg = td * (1 - 1/spaRatio)
        local maxNegDmg = td * (1 - 1 / spaRatio) * 100
        breakEven = string.format("Break-even at this SPA: up to -%.1f%% DMG", math.min(maxNegDmg, 100))
    end

    return {
        unit_id = u.unit_id,
        uuid = u.uuid,
        name = (uDef and uDef.name) or u.unit_id,
        role = role,
        trait = traitLabel(u),
        hasCurse = hasCurse == true,
        curText = curText,
        curDps = curDps,
        curRng = curRng,
        bestPos = bestPos,
        bestNeg = bestNeg,
        bestCombo = role == "farm" and "None" or comboName(bestPos, bestNeg),
        bestMaxDps = bestMaxDps,
        bestTypicalDps = bestTypicalDps,
        isBestCombo = isBestCombo,
        quality = quality,
        verdict = verdict,
        reason = reason,
        breakEven = breakEven,
    }
end

-- ---- Relic Advisor & Optimal Team Assignment Solver ----------------------------------------------------------------
local function unitDamageTypes(uDef, unitCore)
    if unitCore and unitCore.get_all_damage_types then
        local ok, dt = pcall(unitCore.get_all_damage_types, uDef)
        if ok and type(dt) == "table" then
            return dt
        end
    end
    local dt = { [uDef._base_damage_type or "physical"] = true }
    for k, v in uDef._secondary_damage_types or {} do
        if type(k) == "string" then
            dt[k] = v
        elseif type(v) == "string" then
            dt[v] = true
        end
    end
    for k, v in uDef._show_secondary_damage_types or {} do
        if type(k) == "string" then
            dt[k] = v
        elseif type(v) == "string" then
            dt[v] = true
        end
    end
    return dt
end

local function hasBurn(uDef)
    local txt = tostring(uDef.passives or "") .. " " .. tostring(uDef.name or "")
    local dt = uDef._secondary_damage_types or {}
    return dt.fire_damage == true or txt:lower():find("burn") ~= nil
end

-- Score one relic on one unit. Returns fractional DPS gain (e.g. 0.145 = +14.5%) and a short reason string.
-- opts: { units, unitCore, traitCore, spiritTown, teamMagicCount }
function Gear.scoreRelic(u, relic, opts)
    opts = opts or {}
    local Units = opts.units or getData("Units")
    local uDef = Units[u.unit_id]
    if not uDef then
        return 0, "Unknown unit"
    end
    local role = unitRole(u, uDef)
    if role == "farm" or role == "buffer" then
        return 0, role == "farm" and "Farm unit" or "Buffer"
    end

    local dt = unitDamageTypes(uDef, opts.unitCore)
    local isMagic = dt.magic == true
    local isPhys = dt.physical == true
    local isTrue = dt.true_damage == true or (not isMagic and not isPhys)
    local spiritTown = opts.spiritTown == true

    -- 5-Leaf Clover disables all magic damage
    for _, ef in relic.effects or {} do
        if ef.id == "asta_clover" and isMagic then
            return 0, "Blocks magic damage"
        end
    end

    local score = 0
    local notes = {}

    -- 1. Rolled _core_damage_type_buffs
    if not isTrue then
        for _, b in relic.buffs or {} do
            if b.damage_type and dt[b.damage_type] then
                if b.mul and b.mul > 0 then
                    score += b.mul
                end
                if b.crit and b.crit > 0 then
                    score += b.crit * 0.5
                end
                if b.pen and b.pen > 0 then
                    score += b.pen * 0.0008
                end
                if b.add_upg and b.add_upg > 0 then
                    score += b.add_upg * 0.015
                end
            end
        end
    end

    -- 2. Unique relic effects (verified from ReplicatedStorage.src.Data.UniqueRelicEffects)
    local _, _, tc, sc = baseTraitAndStat(u, opts.traitCore)
    local spa = (uDef.attack_cooldown or 5) * math.max(0.6, tc * sc)
    if MEGUMINS[u.unit_id] then
        spa = uDef.attack_cooldown or 12
    end

    for _, ef in relic.effects or {} do
        local id, p = ef.id, ef.params or {}
        if id == "hourglass_relic" then
            if isMagic then
                local iv = math.max(p.time_interval or 38, 1)
                local gain = (p.extra_damage or 1.0) * math.min(spa / iv, 1)
                score += gain
                table.insert(notes, string.format("Final Hour +%.1f%%", gain * 100))
            end
        elseif id == "noelle_crown" then
            if dt.water_damage then
                local mCount = math.max(opts.teamMagicCount or (isMagic and 1 or 0), 1)
                local gain = (p.magic_res_decr or 2) * 0.035 * math.min(mCount, 3)
                score += gain
                table.insert(notes, "Water magic shred")
            end
        elseif id == "yuno_clover" then
            if isMagic then
                local gain = (p.dmg_buff or 0.12) * 0.35
                score += gain
                table.insert(notes, "vs Flying")
            end
        elseif id == "asta_clover" then
            if isPhys and not isMagic then
                local gain = (p.dmg_buff or 0.12) * 0.45
                score += gain
                table.insert(notes, "vs Magic Res")
            end
        elseif id == "nail" then
            if isPhys then
                local baseCrit = (uDef.physical_crit_chance or 0) + 0.05
                local gain = (p.dmg_buff or 0.2) * baseCrit
                score += gain
                table.insert(notes, "+Crit DMG")
            end
        elseif id == "lostvayne" then
            if isPhys then
                local gain = (1 / math.max(p.strikes or 5, 1)) * 0.5
                score += gain
                table.insert(notes, string.format("Crit every %d hits", p.strikes or 5))
            end
        elseif id == "switchblade" then
            if isPhys then
                local gain = 0.06 + (p.p or 0.5) * 0.04
                score += gain
                table.insert(notes, "Boss true DMG")
            end
        elseif id == "eternal_eye" then
            if hasBurn(uDef) then
                score += 0.08
                table.insert(notes, "2x Burn")
            end
        elseif id == "yamamoto_sword" then
            if not isTrue then
                local gain = (p.dmg_buff or 0.08) * 0.35
                score += gain
                table.insert(notes, "vs Burning")
            end
        elseif id == "increase_bleach_legend_damage" then
            if spiritTown then
                local gain = p.dmg_buff or 0.5
                score += gain
                table.insert(notes, "Spirit Town")
            end
        end
    end

    if isTrue and score <= 0 then
        return 0, "True damage (no relic applies)"
    end
    local reason = #notes > 0 and table.concat(notes, ", ") or (score > 0 and "Stat match" or "No matching stats")
    return score, reason
end

-- Weight a unit by relative DPS strength so carries get the best relics before supports.
Gear.baseTraitAndStat = baseTraitAndStat
local function unitWeight(u, uDef, traitCore)
    local td, sd, tc, sc = baseTraitAndStat(u, traitCore)
    local baseDps = (uDef and uDef.damage or 100) / math.max(uDef and uDef.attack_cooldown or 5, 0.5)
    local mult = (td * sd) / math.max(0.6, tc * sc)
    return math.max(baseDps * mult, 1)
end

-- Exact optimal relic assignment for a team (<= 6 units), enforcing:
-- 1. MAX_EQUIPPED_RELICS (6) total across the whole account
-- 2. unique_equip = true (at most 1 equipped of that item_id across the whole account)
-- 3. Unequipping from benched/other units first whenever needed
function Gear.planRelics(teamUnits, allRelics, opts)
    opts = opts or {}
    local Units = opts.units or getData("Units")
    local unitCore = opts.unitCore
    if unitCore == nil then
        unitCore = getService("core", "UnitServiceCore")
    end
    local traitCore = opts.traitCore
    if traitCore == nil then
        traitCore = getService("core", "TraitServiceCore")
    end
    local maxEq = opts.maxEquipped or Gear.maxEquipped()

    -- Count magic DPS on the team (for Mermaid Crown shred valuation)
    local magicCount = 0
    for _, u in teamUnits do
        local uDef = Units[u.unit_id]
        if uDef and unitRole(u, uDef) ~= "farm" and unitRole(u, uDef) ~= "buffer" then
            local dt = unitDamageTypes(uDef, unitCore)
            if dt.magic then
                magicCount += 1
            end
        end
    end

    local scoreOpts = {
        units = Units,
        unitCore = unitCore,
        traitCore = traitCore,
        spiritTown = opts.spiritTown ~= nil and opts.spiritTown or cfg.spiritTown,
        teamMagicCount = magicCount,
    }

    -- Precompute candidate relics per unit (only relics with score > 0)
    local unitInfo = {}
    for i, u in teamUnits do
        local uDef = Units[u.unit_id]
        local w = unitWeight(u, uDef, traitCore)
        local cands = {}
        for rIdx, r in allRelics do
            local sc, why = Gear.scoreRelic(u, r, scoreOpts)
            if sc > 0.0001 then
                -- Tiny tie-breaker (+1e-6) if already equipped on this unit so we don't thrash identical relics
                local bonus = (r.equipped_unit_uuid == u.uuid) and 1e-6 or 0
                table.insert(cands, { rIdx = rIdx, relic = r, score = sc, weighted = sc * w + bonus, why = why })
            end
        end
        table.sort(cands, function(a, b)
            return a.weighted > b.weighted
        end)
        -- Keep top 8 candidates per unit so exact search is instantaneous even with 50 relics
        while #cands > 8 do
            table.remove(cands)
        end
        unitInfo[i] = { unit = u, weight = w, cands = cands }
    end

    -- Exact branch-and-bound search for max total weighted score
    local n = #unitInfo
    local bestTotal, bestPick = -1, {}
    local usedRelic, usedUnique, curPick = {}, {}, {}

    -- Suffix upper bound for pruning
    local suffixMax = {}
    suffixMax[n + 1] = 0
    for i = n, 1, -1 do
        local top = unitInfo[i].cands[1]
        suffixMax[i] = suffixMax[i + 1] + (top and top.weighted or 0)
    end

    local function dfs(idx, total, count)
        if total + suffixMax[idx] <= bestTotal then
            return
        end
        if idx > n then
            bestTotal = total
            bestPick = {}
            for k, v in curPick do
                bestPick[k] = v
            end
            return
        end
        -- Try each valid candidate relic if under maxEq
        if count < maxEq then
            for _, c in unitInfo[idx].cands do
                local r = c.relic
                if not usedRelic[c.rIdx] and not (r.unique_equip and usedUnique[r.item_id]) then
                    usedRelic[c.rIdx] = true
                    if r.unique_equip then
                        usedUnique[r.item_id] = true
                    end
                    curPick[idx] = c
                    dfs(idx + 1, total + c.weighted, count + 1)
                    curPick[idx] = nil
                    if r.unique_equip then
                        usedUnique[r.item_id] = nil
                    end
                    usedRelic[c.rIdx] = nil
                end
            end
        end
        -- Also allow leaving this unit without a relic
        dfs(idx + 1, total, count)
    end
    dfs(1, 0, 0)

    -- Build assignment table and exact unequip / equip step lists
    local assign = {} -- [unit_uuid] = { relic, score, pct, why }
    local wantRelic = {} -- [relic_uuid] = unit_uuid
    local wantUnique = {} -- [item_id] = relic_uuid
    local inTeam = {}
    for i, info in unitInfo do
        local u = info.unit
        inTeam[u.uuid] = true
        local pick = bestPick[i]
        if pick then
            assign[u.uuid] = { relic = pick.relic, score = pick.score, pct = pick.score * 100, why = pick.why }
            wantRelic[pick.relic.uuid] = u.uuid
            if pick.relic.unique_equip then
                wantUnique[pick.relic.item_id] = pick.relic.uuid
            end
        end
    end

    -- Determine which currently equipped relics must be unequipped first:
    -- 1. Any relic on an active team unit that is NOT its target relic
    -- 2. Any relic on a benched unit that our team wants (by uuid) OR conflicts with a wanted unique_equip item_id
    -- 3. Any extra relics on benched units if (kept benched + newly equipped team) would exceed maxEq (6)
    local unequip, unequipSet = {}, {}
    local function markUnequip(r, why)
        if not unequipSet[r.uuid] then
            unequipSet[r.uuid] = true
            table.insert(unequip, { relic_uuid = r.uuid, item_id = r.item_id, name = r.name, from_unit = r.equipped_unit_uuid, why = why })
        end
    end

    local equippedAll = {}
    for _, r in allRelics do
        if r.equipped_unit_uuid then
            table.insert(equippedAll, r)
        end
    end

    -- Pass 1 & 2: direct conflicts
    for _, r in equippedAll do
        local owner = r.equipped_unit_uuid
        if inTeam[owner] then
            local target = assign[owner]
            if not target or target.relic.uuid ~= r.uuid then
                markUnequip(r, "replaced on team")
            end
        else
            if wantRelic[r.uuid] then
                markUnequip(r, "needed by team")
            elseif r.unique_equip and wantUnique[r.item_id] and wantUnique[r.item_id] ~= r.uuid then
                markUnequip(r, "unique relic limit (1)")
            end
        end
    end

    -- Pass 3: enforce global MAX_EQUIPPED_RELICS (6)
    local keptBenched = {}
    for _, r in equippedAll do
        if not inTeam[r.equipped_unit_uuid] and not unequipSet[r.uuid] then
            table.insert(keptBenched, r)
        end
    end
    local teamTargetCount = 0
    for _ in assign do
        teamTargetCount += 1
    end
    local overflow = (#keptBenched + teamTargetCount) - maxEq
    if overflow > 0 then
        for i = 1, math.min(overflow, #keptBenched) do
            markUnequip(keptBenched[i], "free global slot (max " .. maxEq .. ")")
        end
    end

    -- Build equip list (only units whose target relic is not already equipped on them)
    local equip = {}
    for _, info in unitInfo do
        local u = info.unit
        local target = assign[u.uuid]
        if target and target.relic.equipped_unit_uuid ~= u.uuid then
            table.insert(equip, { relic_uuid = target.relic.uuid, item_id = target.relic.item_id, name = target.relic.name, unit_uuid = u.uuid, unit_id = u.unit_id })
        end
    end

    return {
        assign = assign,
        unequip = unequip,
        equip = equip,
        equippedCount = #equippedAll,
        maxEquipped = maxEq,
        teamTargetCount = teamTargetCount,
    }
end

-- ---- Live actions (lobby only) -------------------------------------------------------------------------------------
local relicBusy = false
function Gear.applyRelics(opts)
    if Hub.mode ~= "lobby" then
        Gear.relicStatus = "Lobby only"
        return false, "lobby only"
    end
    if relicBusy then
        return false, "busy"
    end
    relicBusy = true
    local ok, changed, err = pcall(function()
        local team = Gear.equippedTeam()
        local relics = Gear.ownedRelics()
        if #team == 0 then
            Gear.relicStatus = "No team loaded"
            return 0, "no team"
        end
        local plan = Gear.planRelics(team, relics, opts)
        if #plan.unequip == 0 and #plan.equip == 0 then
            Gear.relicStatus = "Already optimal"
            return 0
        end
        local n = 0
        for _, u in plan.unequip do
            Gear.relicStatus = "Unequipping " .. u.name
            Core.log("gear: unequip relic", u.name, u.relic_uuid, "(" .. u.why .. ")")
            local uok, ures = pcall(Game.invoke, "request_unequip_relic", u.relic_uuid)
            if not uok then
                Core.log("gear: unequip error", u.name, ures)
            end
            n += 1
            task.wait(0.35)
        end
        for _, e in plan.equip do
            Gear.relicStatus = "Equipping " .. e.name
            Core.log("gear: equip relic", e.name, "->", e.unit_id)
            local eok, eres = pcall(Game.invoke, "equip_relic", e.relic_uuid, e.unit_uuid)
            if not eok then
                Core.log("gear: equip error", e.name, eres)
            end
            n += 1
            task.wait(0.35)
        end
        Gear.relicStatus = string.format("Done (%d unequipped, %d equipped)", #plan.unequip, #plan.equip)
        return n
    end)
    relicBusy = false
    if not ok then
        Gear.relicStatus = "Error: " .. tostring(changed)
        Core.log("ERROR gear applyRelics:", changed)
        return false, changed
    end
    return true, changed, err
end

-- Auto-Roll Curses on one unit using sukuna_finger (Cursed Token). NEVER touches traits.
local rollStop = false
function Gear.stopCurseRoll()
    rollStop = true
    Gear.rollStatus = "Stopping..."
end

function Gear.startCurseRoll(unitUuid)
    if Hub.mode ~= "lobby" then
        Gear.rollStatus = "Lobby only"
        return false, "lobby only"
    end
    if Gear.rolling then
        return false, "already rolling"
    end
    Gear.rolling = true
    rollStop = false
    task.spawn(function()
        local rolls, stale = 0, 0
        local function findUnit()
            for _, u in Gear.ownedUnits() do
                if u.uuid == unitUuid then
                    return u
                end
            end
            return nil
        end
        local ok, err = pcall(function()
            while not rollStop do
                local u = findUnit()
                if not u then
                    Gear.rollStatus = "Unit not found"
                    break
                end
                local info = Gear.curseInfo(u)
                if info.role == "farm" then
                    Gear.rollStatus = "Skipped (farm unit)"
                    break
                end
                local meetsCombo = (not cfg.onlyBestCombo) or info.isBestCombo
                if info.hasCurse and meetsCombo and info.curDps >= (cfg.minGain or 5) then
                    Gear.rollStatus = string.format("Stopped: %s (+%.1f%% DPS)", info.curText, info.curDps)
                    Core.log("gear: curse target reached on", info.name, info.curText, string.format("+%.1f%%", info.curDps))
                    break
                end
                local fingers = Gear.fingerCount()
                if fingers <= (cfg.keepFingers or 0) or fingers <= 0 then
                    Gear.rollStatus = string.format("Stopped: %d Cursed Tokens left", fingers)
                    break
                end
                local before = info.curText
                rolls += 1
                Gear.rollStatus = string.format("Roll #%d (%d left): %s", rolls, fingers - 1, before)
                Core.log("gear: curse roll #" .. rolls, info.name, "with sukuna_finger")
                local iok, ires = pcall(Game.invoke, "use_item", "sukuna_finger", { unit_uuid = unitUuid })
                if not iok then
                    Gear.rollStatus = "Invoke error: " .. tostring(ires)
                    break
                end
                task.wait(0.65)
                local afterU = findUnit()
                local afterInfo = afterU and Gear.curseInfo(afterU)
                if afterInfo and afterInfo.curText == before then
                    stale += 1
                    if stale >= 3 then
                        Gear.rollStatus = "Stopped: curse unchanged (check inventory/lock)"
                        break
                    end
                else
                    stale = 0
                end
            end
        end)
        if not ok then
            Gear.rollStatus = "Error: " .. tostring(err)
            Core.log("ERROR gear curseRoll:", err)
        elseif rollStop then
            Gear.rollStatus = string.format("Stopped by user (%d rolls)", rolls)
        end
        Gear.rolling = false
        rollStop = false
    end)
    return true
end

-- Background lobby watcher: when Auto Equip Best Relics is ON, keep the active team's relics optimal.
if Hub.mode == "lobby" then
    task.spawn(function()
        local lastSig = ""
        task.wait(5)
        while getgenv().ZenoHub == Hub do
            if cfg.autoRelics and not relicBusy and not Gear.rolling then
                local ok, team = pcall(Gear.equippedTeam)
                if ok and team and #team > 0 then
                    local parts = {}
                    for _, u in team do
                        table.insert(parts, tostring(u.uuid) .. ":" .. tostring(u._equipped_relic or ""))
                    end
                    table.insert(parts, tostring(cfg.spiritTown))
                    local sig = table.concat(parts, "|")
                    if sig ~= lastSig then
                        lastSig = sig
                        Gear.applyRelics()
                    end
                end
            end
            task.wait(4)
        end
    end)
end

return Gear

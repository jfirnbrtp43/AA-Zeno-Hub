-- Curse Advisor, Relic Advisor & Auto Equip Relic tests: lune run tools/regression/gear_test
local fs, luau, process = require("@lune/fs"), require("@lune/luau"), require("@lune/process")
local src = fs.readFile("src/gear.lua"):gsub("\r\n", "\n")

local Units = {
    megumi2_evolved = { name = "Shadow Sorcerer", damage = 1000, attack_cooldown = 4.5, _base_damage_type = "magic", _secondary_damage_types = { dark_damage = true } },
    elyssia_evolved = { name = "Elyssia", damage = 1200, attack_cooldown = 6.0, _base_damage_type = "magic", _secondary_damage_types = { light_damage = true } },
    aqua_evolved = { name = "Aqua", damage = 700, attack_cooldown = 5.0, _base_damage_type = "magic", _secondary_damage_types = { water_damage = true } },
    guts_berserker = { name = "Guts", damage = 900, attack_cooldown = 5.0, _base_damage_type = "physical", _secondary_damage_types = { dark_damage = true } },
    toji_evolved = { name = "Mage Slayer", damage = 1500, attack_cooldown = 5.0, _base_damage_type = "true_damage" },
    megumin_evolved = { name = "Explosion Mage", damage = 2000, attack_cooldown = 12.0, _base_damage_type = "magic", _secondary_damage_types = { fire_damage = true } },
    erwin = { name = "Commander", damage = 100, attack_cooldown = 5.0, _base_damage_type = "physical" },
    bulma = { name = "Bulby", damage = 0, farm_amount = 500 },
}

local function makeGear()
    local invoked = {}
    local Hub = {
        mode = "lobby",
        Core = { config = {}, save_config = function() end, log = function() end },
        Game = {
            data = function(n)
                if n == "Units" then
                    return Units
                elseif n == "GameplaySettings" then
                    return { MAX_EQUIPPED_RELICS = 6 }
                end
                return {}
            end,
            loader = function()
                return nil
            end,
            invoke = function(name, ...)
                table.insert(invoked, { name = name, args = { ... } })
                return true
            end,
        },
    }
    local Gear = luau.load(src, {
        environment = {
            getgenv = function()
                return { ZenoHub = Hub }
            end,
            script = {},
            task = { wait = function() end, spawn = function() end },
            math = math,
            string = string,
            table = table,
            pairs = pairs,
            ipairs = ipairs,
            tostring = tostring,
            type = type,
            pcall = pcall,
        },
    })(Hub)
    return Gear, invoked
end

local cases = {}
local function case(name, fn)
    table.insert(cases, { name, fn })
end

case("Curse Advisor: Unique DPS wants -SPA / -DMG and flags strong vs weak rolls", function()
    local Gear = makeGear()
    -- Strong roll: -9.5% SPA / -5.0% DMG on Unique
    local strong = {
        unit_id = "megumi2_evolved",
        uuid = "u1",
        trait = "unique",
        further_modifiers = {
            cursed = {
                positive_buff = { stat_id = "attack_cooldown", stat_mod = -0.095 },
                negative_buff = { stat_id = "damage", stat_mod = -0.05 },
            },
        },
    }
    local info = Gear.curseInfo(strong, { traitCore = false })
    assert(info.hasCurse == true and info.curText ~= "No curse")
    assert(info.bestCombo == "-SPA / -DMG", "got " .. info.bestCombo)
    assert(info.verdict == "KEEP", "expected KEEP, got " .. info.verdict .. " (" .. info.reason .. ")")
    assert(info.curDps > 9.0, "expected >9% net DPS, got " .. tostring(info.curDps))
    assert(info.breakEven ~= nil, "expected break-even note")

    -- Weak roll on Unique: -4.0% SPA / -9.5% DMG -> net ~+2.1% -> REROLL
    local weak = {
        unit_id = "megumi2_evolved",
        uuid = "u1",
        trait = "unique",
        further_modifiers = {
            cursed = {
                positive_buff = { stat_id = "attack_cooldown", stat_mod = -0.04 },
                negative_buff = { stat_id = "damage", stat_mod = -0.095 },
            },
        },
    }
    local wInfo = Gear.curseInfo(weak, { traitCore = false })
    assert(wInfo.verdict == "REROLL", "expected REROLL, got " .. wInfo.verdict)
end)

case("Curse Advisor: Non-Unique DPS wants -SPA / -RNG and flags -4% SPA / -10% DMG as HURTS", function()
    local Gear = makeGear()
    local bad = {
        unit_id = "guts_berserker",
        uuid = "u2",
        trait = "none",
        further_modifiers = {
            cursed = {
                positive_buff = { stat_id = "attack_cooldown", stat_mod = -0.04 },
                negative_buff = { stat_id = "damage", stat_mod = -0.10 },
            },
        },
    }
    local info = Gear.curseInfo(bad, { traitCore = false })
    assert(info.hasCurse == true)
    assert(info.bestCombo == "-SPA / -RNG", "got " .. info.bestCombo)
    assert(info.verdict == "HURTS", "expected HURTS, got " .. info.verdict)
    assert(info.curDps < -5.0, "expected negative DPS, got " .. tostring(info.curDps))
end)

case("Curse Advisor: Buffer wants -SPA / -DMG, Farm is SKIP, Megumin uses -SPA", function()
    local Gear = makeGear()
    local buf = Gear.curseInfo({ unit_id = "erwin", uuid = "e1", trait = "none" }, { traitCore = false })
    assert(buf.hasCurse == false and buf.curText == "No curse")
    assert(buf.role == "buffer" and buf.bestPos == "attack_cooldown", buf.bestCombo)

    local farm = Gear.curseInfo({ unit_id = "bulma", uuid = "b1", trait = "golden" }, { traitCore = false })
    assert(farm.verdict == "SKIP", farm.verdict)

    local meg = Gear.curseInfo({ unit_id = "megumin_evolved", uuid = "m1", trait = "unique" }, { traitCore = false })
    assert(meg.role == "megumin" and meg.bestPos == "attack_cooldown", meg.bestCombo)
end)

case("Curse Advisor: respects 0.60 SPA floor when already floored", function()
    local Gear = makeGear()
    local flooredTrait = {
        calculate_trait_multiplier = function(_, stat)
            return stat == "cooldown" and 0.6 or 1.0
        end,
        calculate_total_stat_multiplier = function()
            return 1.0
        end,
    }
    local info = Gear.curseInfo({ unit_id = "guts_berserker", uuid = "g1" }, { traitCore = flooredTrait })
    assert(info.bestPos == "damage", "when SPA is floored at 0.6, should recommend +DMG, got " .. info.bestCombo)
end)

case("Relic Solver: enforces unique_equip (max 1 Miracle Timepiece) and global cap of 6", function()
    local Gear = makeGear()
    local team = {
        { unit_id = "elyssia_evolved", uuid = "t1", trait = "unique" },
        { unit_id = "megumi2_evolved", uuid = "t2", trait = "unique" },
        { unit_id = "toji_evolved", uuid = "t3", trait = "unique" },
        { unit_id = "bulma", uuid = "t4", trait = "golden" },
    }
    -- Two Miracle Timepieces (unique_equip = true), one of them on a benched unit b1, plus 5 other relics on benched units (total 6 equipped!)
    local relics = {
        { uuid = "r_tp1", item_id = "hourglass_relic", name = "Miracle Timepiece", unique_equip = true, equipped_unit_uuid = "b1", buffs = { { damage_type = "magic", mul = 0.05 } }, effects = { { id = "hourglass_relic", params = { extra_damage = 1.05, time_interval = 34 } } } },
        { uuid = "r_tp2", item_id = "hourglass_relic", name = "Miracle Timepiece", unique_equip = true, equipped_unit_uuid = nil, buffs = { { damage_type = "magic", mul = 0.04 } }, effects = { { id = "hourglass_relic", params = { extra_damage = 1.00, time_interval = 38 } } } },
        { uuid = "r_yuno", item_id = "yuno_clover", name = "Clover Of The Wind", unique_equip = false, equipped_unit_uuid = nil, buffs = { { damage_type = "magic", mul = 0.05 } }, effects = { { id = "yuno_clover", params = { dmg_buff = 0.14 } } } },
        { uuid = "r_asta", item_id = "asta_clover", name = "5-Leaf Clover", unique_equip = false, equipped_unit_uuid = nil, buffs = { { damage_type = "physical", mul = 0.05 } }, effects = { { id = "asta_clover", params = { dmg_buff = 0.14 } } } },
        { uuid = "r_b2", item_id = "relic_book", name = "Codex", unique_equip = false, equipped_unit_uuid = "b2", buffs = {} },
        { uuid = "r_b3", item_id = "relic_book", name = "Codex", unique_equip = false, equipped_unit_uuid = "b3", buffs = {} },
        { uuid = "r_b4", item_id = "relic_book", name = "Codex", unique_equip = false, equipped_unit_uuid = "b4", buffs = {} },
        { uuid = "r_b5", item_id = "relic_book", name = "Codex", unique_equip = false, equipped_unit_uuid = "b5", buffs = {} },
        { uuid = "r_b6", item_id = "relic_book", name = "Codex", unique_equip = false, equipped_unit_uuid = "b6", buffs = {} },
    }

    local plan = Gear.planRelics(team, relics, { traitCore = false, unitCore = false })
    -- Only ONE Miracle Timepiece may be assigned across the team
    local tpCount = 0
    for _, a in plan.assign do
        if a.relic.item_id == "hourglass_relic" then
            tpCount += 1
        end
    end
    assert(tpCount == 1, "expected exactly 1 Miracle Timepiece, got " .. tpCount)
    -- Neither Toji (true damage) nor Bulma (farm) should get a relic
    assert(plan.assign.t3 == nil, "Toji should not receive a relic outside Spirit Town")
    assert(plan.assign.t4 == nil, "Bulma should not receive a relic")
    -- Both magic carries should get relics (one Timepiece, one Yuno Clover)
    assert(plan.assign.t1 ~= nil and plan.assign.t2 ~= nil, "both magic carries should get relics")
    -- 5-Leaf Clover must NEVER go to a magic unit
    assert(plan.assign.t1.relic.item_id ~= "asta_clover" and plan.assign.t2.relic.item_id ~= "asta_clover", "asta_clover on magic!")
    -- Must unequip at least 2 benched relics (r_tp1 because it's needed/unique, plus 1 more benched to stay <= 6 total!)
    assert(#plan.unequip >= 2, "expected >= 2 unequips to stay within global 6 cap, got " .. #plan.unequip)
    assert(#plan.equip == 2, "expected 2 equips, got " .. #plan.equip)
end)

case("Relic Solver: Tear Crown applies to Toji ONLY in Spirit Town", function()
    local Gear = makeGear()
    local team = { { unit_id = "toji_evolved", uuid = "t3", trait = "unique" } }
    local relics = {
        { uuid = "r_tear", item_id = "bleach_crown", name = "Tear Crown", unique_equip = false, buffs = {}, effects = { { id = "increase_bleach_legend_damage", params = { dmg_buff = 2.0 } } } },
    }
    local outside = Gear.planRelics(team, relics, { traitCore = false, unitCore = false, spiritTown = false })
    assert(outside.assign.t3 == nil, "Tear Crown should not equip outside Spirit Town")
    local inside = Gear.planRelics(team, relics, { traitCore = false, unitCore = false, spiritTown = true })
    assert(inside.assign.t3 and inside.assign.t3.relic.uuid == "r_tear", "Tear Crown should equip in Spirit Town")
end)

local failed = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if ok then
        print("OK   " .. c[1])
    else
        failed += 1
        print("FAIL " .. c[1] .. ": " .. tostring(err))
    end
end
print(string.format("%d/%d passed", #cases - failed, #cases))
if failed > 0 then
    process.exit(1)
end

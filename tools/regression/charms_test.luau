-- Stadium Charms Automation tests: lune run tools/regression/charms_test
local fs, luau, process = require("@lune/fs"), require("@lune/luau"), require("@lune/process")
local src = fs.readFile("src/charms.lua"):gsub("\r\n", "\n")

local function makeCharms()
    local Hub = {
        mode = "match", -- skip background lobby loop in test
        Core = { config = {}, save_config = function() end, log = function() end },
        Game = { data = function() return {} end, loader = function() return nil end, invoke = function() return true end },
    }
    return luau.load(src, {
        environment = {
            getgenv = function() return { ZenoHub = Hub } end,
            script = {},
            task = { wait = function() end, spawn = function() end },
            math = math, string = string, table = table, pairs = pairs, ipairs = ipairs, tostring = tostring, type = type, pcall = pcall,
        },
    })(Hub)
end

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end

case("Plan equips top 3 charms respecting unique_equip=1 and max_equip=2", function()
    local C = makeCharms()
    local owned = {
        { uuid = "s1", item_id = "arena_scarlet_thread", name = "Scarlet Fate Thread", rarity = "Secret", unique_equip = true, roll = 0.9 },
        { uuid = "s2", item_id = "arena_scarlet_thread", name = "Scarlet Fate Thread", rarity = "Secret", unique_equip = true, roll = 0.4 },
        { uuid = "b1", item_id = "arena_black_cat_anklet", name = "Black Cat Anklet", rarity = "Mythic", max_equip = 2, roll = 0.8 },
        { uuid = "b2", item_id = "arena_black_cat_anklet", name = "Black Cat Anklet", rarity = "Mythic", max_equip = 2, roll = 0.7 },
        { uuid = "b3", item_id = "arena_black_cat_anklet", name = "Black Cat Anklet", rarity = "Mythic", max_equip = 2, roll = 0.2 },
    }
    local plan = C.planEquip(owned, {}, { maxSlots = 3, preset = "Farm" })
    assert(#plan.picks == 3, "expected 3 picks, got " .. #plan.picks)
    local sc, bc = 0, 0
    for _, p in plan.picks do
        if p.item_id == "arena_scarlet_thread" then sc += 1 end
        if p.item_id == "arena_black_cat_anklet" then bc += 1 end
    end
    assert(sc == 1 and plan.picks[1].uuid == "s1", "only best Scarlet Thread allowed")
    assert(bc == 2, "at most 2 Black Cat Anklets allowed, got " .. bc)
end)

case("Plan preserves existing slot positions to avoid redundant remote calls", function()
    local C = makeCharms()
    local owned = {
        { uuid = "s1", item_id = "arena_scarlet_thread", name = "Scarlet", rarity = "Secret", unique_equip = true, roll = 0.9 },
        { uuid = "b1", item_id = "arena_black_cat_anklet", name = "Anklet", rarity = "Mythic", max_equip = 2, roll = 0.8 },
        { uuid = "r1", item_id = "arena_gilded_clock_hand", name = "Clock", rarity = "Rare", roll = 0.5 },
    }
    local plan = C.planEquip(owned, { [1] = "r1", [2] = "s1", [3] = "b1" }, { maxSlots = 3, preset = "Farm" })
    assert(#plan.actions == 0, "expected 0 actions when already optimal, got " .. #plan.actions)
end)

case("Auto Delete never deletes equipped, locked, Mythic, or Secret charms", function()
    local C = makeCharms()
    local owned = {
        { uuid = "r_eq", item_id = "arena_vip_card", rarity = "Rare", locked = false },
        { uuid = "r_lock", item_id = "arena_vip_card", rarity = "Rare", locked = true },
        { uuid = "r_free", item_id = "arena_vip_card", rarity = "Rare", locked = false },
        { uuid = "m_free", item_id = "arena_black_cat_anklet", rarity = "Mythic", locked = false },
        { uuid = "s_free", item_id = "arena_scarlet_thread", rarity = "Secret", locked = false },
    }
    local del = C.planDelete(owned, { [1] = "r_eq" }, { deleteRarities = { Rare = true, Mythic = true, Secret = true } })
    assert(#del == 1 and del[1].uuid == "r_free", "expected only r_free deleted, got " .. #del)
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

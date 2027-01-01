-- Team-Aware Modifiers tests: lune run tools/regression/modifiers_test
local fs, luau, process = require("@lune/fs"), require("@lune/luau"), require("@lune/process")
local src = fs.readFile("src/gameplay.lua"):gsub("\r\n", "\n")

local Units = {
    elyssia_evolved = { damage = 1200, _base_damage_type = "magic", _secondary_damage_types = { light_damage = true } },
    enel_evolved = { damage = 1000, _base_damage_type = "magic", _secondary_damage_types = { lightning_damage = true } },
    guts_berserker = { damage = 900, _base_damage_type = "physical", passives = "Inflicts bleed" },
    carrot = { damage = 900, _base_damage_type = "physical" },
    toji_evolved = { damage = 1500, _base_damage_type = "true_damage" },
    bulma = { damage = 0, farm_amount = 500 },
}

local function makeGameplay()
    local noop = function() end
    local sig = { Connect = function() return { Disconnect = noop } end }
    local valObj = { Value = 1, Changed = sig }
    valObj.WaitForChild = function() return valObj end
    valObj.FindFirstChild = function() return valObj end
    local ws = { WaitForChild = function() return valObj end, FindFirstChild = function() return valObj end }
    local rs = {
        endpoints = {
            server_to_client = {
                WaitForChild = function()
                    return { OnClientEvent = sig }
                end,
            },
        },
    }
    local Hub = {
        mode = "match",
        connections = {},
        Core = { config = {}, paths = { data = "" }, save_config = noop, log = noop, on = function() return noop end },
        Game = {
            STAGE_TYPES = {},
            data = function(n) return n == "Units" and Units or {} end,
            loader = function() return { load_client_service = noop } end,
            invoke = noop,
        },
    }
    local Gameplay = luau.load(src, {
        environment = {
            getgenv = function() return { ZenoHub = Hub } end,
            script = {},
            workspace = ws,
            game = {
                GetService = function(_, n)
                    if n == "ReplicatedStorage" then return rs end
                    if n == "Players" then return { LocalPlayer = { PlayerGui = {}, CharacterAdded = sig, WaitForChild = function() return valObj end } } end
                    return { RenderStepped = sig, Heartbeat = sig, Stepped = sig, ChildAdded = sig, InputBegan = sig, InputChanged = sig }
                end,
            },
            task = { wait = noop, spawn = noop },
            isfile = function() return false end,
            readfile = function() return "" end,
            Color3 = { new = noop, fromRGB = noop },
            UDim2 = { new = noop, fromOffset = noop, fromScale = noop },
            Instance = { new = function() return { Changed = sig } end },
            Enum = { UserInputType = {}, KeyCode = {}, Font = {}, TextXAlignment = {}, TextYAlignment = {} },
            os = { clock = os.clock, time = os.time },
            next = next, select = select, assert = assert, error = error, typeof = function(x) return type(x) end,
            math = math, string = string, table = table, pairs = pairs, ipairs = ipairs, tostring = tostring, type = type, pcall = pcall,
        },
    })(Hub)
    return Gameplay
end

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end

case("Magic team avoids Spellproof Enemies and prefers Plated Enemies", function()
    local G = makeGameplay()
    local opts = {
        [1] = { title = "+ Spellproof Enemies I" },
        [2] = { title = "+ Plated Enemies I" },
    }
    local pick = G.pickModifier(opts, { unitIds = { "elyssia_evolved", "enel_evolved", "bulma" }, unitsData = Units })
    assert(pick == 2, "magic team should pick Plated (2) over Spellproof (1), got " .. tostring(pick))
end)

case("Physical team avoids Plated Enemies and prefers Spellproof Enemies", function()
    local G = makeGameplay()
    local opts = {
        [1] = { title = "+ Spellproof Enemies I" },
        [2] = { title = "+ Plated Enemies I" },
    }
    local pick = G.pickModifier(opts, { unitIds = { "carrot", "guts_berserker", "bulma" }, unitsData = Units })
    assert(pick == 1, "physical team should pick Spellproof (1) over Plated (2), got " .. tostring(pick))
end)

case("True damage team (Toji) prefers Resistant Enemies over Enemy Health", function()
    local G = makeGameplay()
    local opts = {
        [1] = { title = "+ Enemy Health I" },
        [2] = { title = "+ Resistant Enemies I" },
    }
    local pick = G.pickModifier(opts, { unitIds = { "toji_evolved", "bulma" }, unitsData = Units })
    assert(pick == 2, "true damage team should pick Resistant Enemies (2), got " .. tostring(pick))
end)

case("Team without bleed avoids Enemy Regen in favor of Enemy Speed", function()
    local G = makeGameplay()
    local opts = {
        [1] = { title = "+ Enemy Regen I" },
        [2] = { title = "+ Enemy Speed I" },
    }
    local pick = G.pickModifier(opts, { unitIds = { "elyssia_evolved", "bulma" }, unitsData = Units })
    assert(pick == 2, "no-bleed team should avoid Regen (1) and pick Speed (2), got " .. tostring(pick))
end)

case("Lightning team boosts Conductor card", function()
    local G = makeGameplay()
    local opts = {
        [1] = { title = "+ Enemy Speed I" },
        [2] = { title = "Conductor" },
    }
    local pick = G.pickModifier(opts, { unitIds = { "enel_evolved", "bulma" }, unitsData = Units })
    assert(pick == 2, "lightning team should pick Conductor (2), got " .. tostring(pick))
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

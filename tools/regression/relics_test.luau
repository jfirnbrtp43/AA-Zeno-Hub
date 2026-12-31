-- Relic Farm planner: lune run tools/regression/relics_test
-- Runs the whole src/relics.lua in a fake lobby.
local fs, luau, serde, process = require("@lune/fs"), require("@lune/luau"), require("@lune/serde"), require("@lune/process")
local src = fs.readFile("src/relics.lua"):gsub("\r\n", "\n")
local function noop() end
local function iso(ago) return os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() - ago) end

local Items = {
    clock = { name = "Clock", item_group = "Relics", _craft_type = "Relics", crafting_cost = 10, crafting_recipe = { heart = 2, page = 4 } },
    codex = { name = "Codex", item_group = "Relics", _craft_type = "Relics", crafting_cost = 10, crafting_recipe = { book = 5 } },
    heart = { name = "Heart" }, page = { name = "Page" }, book = { name = "Book" },
}
local function one(id, chance) return { item = { { item_id = id, chance = chance }, { chance = 1 - chance } } } end

-- o: want, inv, runs (log records), bonus, ui
local function lobby(o)
    local inv, crafted, clock, logs = o.inv or {}, {}, { t = 1000 }, {}
    local config = { joiner = { relics = { enable = true } }, relics = { cap = 0, want = o.want or {}, since = o.since } }
    local lines = {}
    for _, r in o.runs or {} do table.insert(lines, serde.encode("json", r)) end
    local Levels = { s3 = { name = "Stage 3", world = "w", rewards = { one("heart", 0.5), one("page", 1) }, _additional_rewards_for_highest_damage = o.bonus } }
    local data = { Items = Items, Levels = Levels, Units = {}, Worlds = { w = { name = "Hills", levels = { { id = "s3" } } } } }
    local inventory = { get_number_of_owned_item = function(_, id) return inv[id] or 0 end }
    local ui = {}
    local box = { AddToggle = function(_, id, t) ui[id] = t end, AddSlider = noop, AddDropdown = noop, AddButton = noop, AddLabel = function() return { SetText = noop } end }
    local Hub = {
        mode = "lobby", RunLog = { file = "runs" },
        Core = { config = config, save_config = noop, keys = function() return {} end, log = function(...) table.insert(logs, table.concat({ ... }, " ")) end },
        Game = {
            data = function(n) return data[n] end, worlds = function(k) return k == "legend" and { "w" } or {} end, profile = function() return {} end,
            loader = function() return { load_client_service = function() return { session = { inventory = inventory } } end } end,
            invoke = function(_, id) table.insert(crafted, id) for ing, n in Items[id].crafting_recipe do inv[ing] -= n end inv[id] = (inv[id] or 0) + 1 end,
        },
        Joiner = { unlocked = function() return true end, open = function() return true end, folder = function() return "pads" end },
        UI = o.ui and { Library = { Notify = noop }, Tabs = { Joiner = { AddRightGroupbox = o.ui == "broken" and function() error("no box") end or function() return box end } } } or nil,
    }
    local Relics = luau.load(src, { environment = {
        getgenv = function() return {} end, script = {}, task = { wait = noop, spawn = noop }, isfile = function() return true end, readfile = function() return table.concat(lines, "\n") end,
        os = { clock = function() return clock.t end, time = os.time, date = os.date },
        game = { GetService = function(_, n)
            return n == "HttpService" and { JSONDecode = function(_, s) return serde.decode("json", s) end } or { LocalPlayer = { _stats = { gold_amount = { Value = 1e6 } } } }
        end },
    } })(Hub)
    return Relics, { crafted = crafted, clock = clock, ui = ui, config = config, logs = logs }
end
local function run(won, ago) return { level = "s3", victory = won, date = iso(ago or 60), new_items = {} } end
local CLOCK = { Clock = true }

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end

case("nothing selected: nothing is crafted or joined", function()
    local R, x = lobby({ inv = { book = 20 } })
    local plan, why = R.plan()
    assert(plan == nil and #x.crafted == 0, #x.crafted .. " crafted")
    assert(why == "no relic selected", why)
end)
case("only the selected relic is crafted, as often as the materials allow", function()
    local R, x = lobby({ want = CLOCK, inv = { book = 20, heart = 4, page = 9 } })
    local plan = R.plan()
    assert(table.concat(x.crafted, ",") == "clock,clock", table.concat(x.crafted, ","))
    assert(plan and plan.level == "s3")
end)
case("3 losses in a row stop the stage; 2, a win between, or 6 hours do not", function()
    local function plans(runs) return (lobby({ want = CLOCK, runs = runs })).plan() end
    assert(plans({ run(false), run(false) }), "2 losses")
    local plan, why = plans({ run(true), run(false), run(false), run(false) })
    assert(not plan and why:find("3 losses in a row"), why)
    assert(plans({ run(false), run(false), run(true), run(false) }), "a win resets")
    assert(plans({ run(false, 23000), run(false, 22500), run(false, 22000) }), "tried again after 6 hours")
end)
case("switching the farm off and on clears the losses, also after a reload", function()
    local runs = { run(false), run(false), run(false) }
    local R, x = lobby({ want = CLOCK, runs = runs, ui = "ok" })
    assert(not R.plan())
    x.ui.RelicFarm.Callback(false) x.ui.RelicFarm.Callback(true)
    assert(R.plan(), "same visit")
    assert((lobby({ want = CLOCK, runs = runs, since = x.config.relics.since })).plan(), "next lobby")
end)
case("a refused stage is tried again after 5 minutes, not an hour", function()
    local R, x = lobby({ want = CLOCK })
    R.plan().on_fail()
    assert(not R.plan())
    x.clock.t += 301
    assert(R.plan())
end)
case("runs: items of one stage come together, the highest damage bonus counts", function()
    local function line(o) for _, l in lobby(o).report() do if l:find("^Clock") then return l end end end
    assert(line({ want = CLOCK }) == "Clock: ~4 runs", line({ want = CLOCK }))
    assert(line({ want = CLOCK, bonus = 2 }) == "Clock: ~2 runs", line({ want = CLOCK, bonus = 2 }))
end)
case("a broken window does not take the farm down", function()
    local R, x = lobby({ want = CLOCK, ui = "broken" })
    assert(R.plan() and table.concat(x.logs, " "):find("ERROR relics ui"))
end)

local failed = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then failed += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n        " .. tostring(err):split("\n")[1]))
end
print(("%d cases, %d failed"):format(#cases, failed))
if failed > 0 then process.exit(1) end

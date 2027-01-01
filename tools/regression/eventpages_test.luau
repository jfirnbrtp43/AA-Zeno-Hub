-- The event pages' own logic: lune run tools/regression/eventpages_test (real code cut out of src/eventpages.lua)
local fs, luau, process = require("@lune/fs"), require("@lune/luau"), require("@lune/process")
local src = fs.readFile("src/eventpages.lua"):gsub("\r\n", "\n")
local function cut(from, to)
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end
local function run(code, globals) return luau.load(code, { environment = globals or {} })() end

local reorder = run(cut("local function reorder", "-- Things to buy as pictures") .. "\nreturn reorder")
local buy = { a = true, c = true, d = true }
local function order(id, place) return table.concat(reorder({ "a", "b", "c", "d" }, function(x) return buy[x] end, id, place)) end
assert(order("d", 1) == "dacb" and order("a", 2) == "cadb" and order("a", 99) == "cdab" and order("c", -3) == "cadb")

local Units = { capped = { spawn_cap = 3, upgrade = { {}, {}, {} } }, one = { spawn_cap = 1, upgrade = {} }, plain = {} }
local P, U, step = run(cut("local function placeSteps", "local PLACE_WORDS") .. cut("local function step(", "local function unitCards") .. "\nreturn placeSteps, upgradeSteps, step", { Units = Units })
assert(table.concat(P("capped"), " ") == "-1 1 2 0" and table.concat(P("one"), " ") == "-1 0")
assert(table.concat(U("capped"), " ") == "-2 -1 1 2 0")
assert(#P("plain") == 12 and #U("plain") == 15, "no data: everything the sliders allow")
assert(step(P("capped"), 0, 1) == 0 and step(P("capped"), 0, -1) == 2 and step(P("capped"), -1, -1) == -1)
assert(step(P("capped"), 7, -1) == 2, "a saved value above the game's limit steps down from the top")
print("eventpages_test ok")
process.exit(0)

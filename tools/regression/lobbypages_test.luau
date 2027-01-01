-- The Lobby tab's picking logic: lune run tools/regression/lobbypages_test (real code cut out of src/lobbypages.lua)
local fs, luau, process = require("@lune/fs"), require("@lune/luau"), require("@lune/process")
local src = fs.readFile("src/lobbypages.lua"):gsub("\r\n", "\n")
local a = assert(src:find("local function swapped", 1, true))
local b = assert(src:find("-- ---- Lobby ----", a, true))
local swapped, ticked = luau.load(src:sub(a, b - 1) .. "\nreturn swapped, ticked")()
local dd = { Values = { "A", "B", "C" }, Value = { C = true, A = true } }
local function after(old, new) return table.concat(ticked({ Values = dd.Values, Value = swapped(dd.Value, old, new) })) end
assert(after(nil, "B") == "ABC" and after("A", "B") == "BC" and after("C", nil) == "A" and after("A", "A") == "AC")
assert(table.concat(ticked(dd)) == "AC", "the saved value itself is not touched")

-- Shops: a server that knows only "1", "10" and "100" (real code cut out of src/lobby.lua)
local lobby = fs.readFile("src/lobby.lua"):gsub("\r\n", "\n")
local p = assert(lobby:find("local function pack(", 1, true))
local q = assert(lobby:find("local shopFail", p, true))
local have, stock, calls, now = 0, 137, {}, 0
local env = {
    Core = { log = function() end },
    alive = function() return true end,
    os = { clock = function() now += 1 return now end },
    task = { wait = function() end },
    call = function(_, _, n)
        table.insert(calls, n)
        have = math.min(stock, have + (({ ["1"] = 1, ["10"] = 10, ["100"] = 100 })[n] or 1))
    end,
}
local buyPacks = luau.load(lobby:sub(p, q - 1) .. "\nreturn buyPacks", { environment = env })()
local function bought() return have end
local function on() return true end
assert(buyPacks("e", "x", 123, bought, on) == 123 and table.concat(calls, " ") == "100 10 10 1 1 1")
assert(buyPacks("e", "x", 20, bought, on) == 14, "stops when the stock is gone")
assert(buyPacks("e", "x", 5, bought, on) == 0 and buyPacks("e", "x", 5, bought, function() return false end) == 0)
print("lobbypages_test ok")
process.exit(0)

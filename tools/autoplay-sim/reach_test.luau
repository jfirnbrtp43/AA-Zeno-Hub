-- Offline check of scoreReach (buffer coverage, Carrot + Vego) cut out of src/autoplay.lua: lune run tools/autoplay-sim/reach_test
local fs, luau = require("@lune/fs"), require("@lune/luau")
local src = fs.readFile("src/autoplay.lua"):gsub("\r\n", "\n")
local function cut(from, to)
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end
local repulsion = false
local scoreReach = luau.load(cut("local function covers(", "local function dpsAt(") .. cut("local MATE = ", "-- Candidate spots for a slot") .. "\nreturn scoreReach", { environment = { math = math, table = table, apart = function() return repulsion end } })()

local function at(x, y) return { X = x, Y = y or 0, Z = 0 } end
local function unit(id, x, kind, power, range, buffs, y) return { id = id, pos = at(x, y), kind = kind, power = power, range = range, buffs = buffs } end
-- Spots on a line, nearest to the origin first (as rank() scores them); returns the x of the winner.
local function best(me, placed)
    local out = {}
    for x = -40, 40 do table.insert(out, { pos = at(x), score = 1e5 - math.abs(x) }) end
    scoreReach(out, me, placed)
    table.sort(out, function(a, b) return a.score > b.score end)
    return out[1].pos.X
end
local commander = { id = "erwin", buffs = "physical", kind = "physical", range = 15 }
local elfy = { id = "leafa_evolved", buffs = "magic", kind = "magic", range = 25 }

local x = best(commander, { unit("a", 20, "physical", 5, 20), unit("b", 5, "physical", 5, 20), unit("m", -30, "magic", 99, 20) })
assert(math.abs(x - 20) <= 14.25 and math.abs(x - 5) <= 14.25, "Commander reaches every physical unit, magic ignored")
x = best(commander, { unit("weak1", -20, "physical", 2, 20), unit("weak2", -21, "physical", 2, 20), unit("strong", 20, "physical", 10, 20) })
assert(math.abs(x - 20) <= 14.25, "the stronger unit wins when not all fit")
x = best(elfy, { unit("m", 35, "magic", 5, 20), unit("p", -35, "physical", 99, 20) })
assert(math.abs(x - 35) <= 23.75, "Elfy goes to the magic unit")
x = best(commander, { unit("erwin", 10, "physical", 0, 15, "physical"), unit("leafa_evolved", -30, "magic", 1, 25, "magic"), unit("a", 30, "physical", 5, 20) })
assert(math.abs(x - 10) <= 14.25 and math.abs(x - 30) <= 14.25, "Commander keeps the Commander chain and still covers")
x = best({ id = "a", kind = "magic", range = 20 }, { unit("erwin", 30, "physical", 0, 15, "physical") })
assert(x == 0, "a magic unit is not pulled to a Commander")
x = best({ id = "a", kind = "physical", range = 20 }, { unit("erwin", 30, "physical", 0, 15, "physical") })
assert(math.abs(x - 30) <= 14.25, "a physical unit stands in the Commander's range")
local vego = { id = "vegeta_majin_evolved", kind = "physical", range = 19 }
x = best(vego, { unit("goku_ssj3_evolved", 25, "physical", 5, 22, nil, 8) })
assert(math.sqrt((x - 25) ^ 2 + 64) <= 19 * 0.95 and x > 0 and x < 12, "Vego in Carrot's range, still nearest to the origin")
x = best(vego, { unit("goku_ssj3_evolved", 12, "physical", 5, 22, nil, 8) })
assert(x == 0, "Vego stays on the origin when Carrot is in range from there")
repulsion = true
x = best(commander, { unit("erwin", -20, "physical", 0, 15, "physical"), unit("a", 20, "physical", 5, 20) })
assert(math.abs(x - 20) <= 14.25, "Curse of Repulsion: the damage unit comes before the other Commander")
-- Captain: a path along X to the base at 60; a high hill over its end, a low hill at x = 30, ground elsewhere
do
    local samples = {}
    for x = 0, 60 do table.insert(samples, { p = at(x), prog = x / 60 }) end
    local lowHill = false
    local spots = luau.load(cut("local ROAD_UP", "-- Ground units may stand") .. "\nreturn trapSpots", { environment = { math = math, table = table, STEP = 1, lanes = { { samples = samples } },
        cell = function(ix, iz)
            local hill = iz >= 3 and (ix >= 40 and 12 or lowHill and ix >= 52 and 3) or nil
            if lowHill and ix >= 52 and iz >= 3 then hill = 3 end
            return { pos = { X = ix, Y = hill or 1.25, Z = iz }, cls = hill and "H" or "G" }
        end } })()
    local s = spots(10)
    assert(#s > 0 and s[1].cls == "G" and s[1].prog[1] == 1, "ground at the base: the high hill does not reach the road")
    for _, e in s do assert(e.cls ~= "H" and math.abs(e.pos.Z) <= 9.5, "every spot reaches the path") end
    lowHill = true
    s = spots(10)
    assert(s[1].cls == "H" and s[1].prog[1] == 1, "a low hill at the back comes first")
end
print("reach_test ok")

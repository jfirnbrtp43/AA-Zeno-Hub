-- Morning report numbers: lune run tools/regression/report_test (real code cut out of src/)
local fs, luau, process = require("@lune/fs"), require("@lune/luau"), require("@lune/process")
local function cut(path, from, to)
    local src = fs.readFile(path):gsub("\r\n", "\n")
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end
local function run(code, globals) return luau.load(code, { environment = globals })() end

local Session = {}
local gainsOf = run(cut("src/session.lua", "local function gainsOf", "local function unitName") .. "\nreturn gainsOf", {})
local g = gainsOf({ gems = 5, gold = 0, resources = { SummerPearls = 10 }, new_items = { { item_id = "a", amount = 2 }, { item_id = "b" } }, item_reward = { a = 7 } })
assert(g.gems == 5 and g.gold == nil and g.SummerPearls == 10 and g.a == 7 and g.b == 1, "item_reward wins over new_items, zero is left out")

local Report = {}
run("local MIN_WAIT, MIN_OFF = 300, 1200\n" .. cut("src/report.lua", "local MODE = {", "-- ---- recording"), { Report = Report, Hub = { Game = { endless = function(r) return r.mode == "infinite" end } } })
local function state(t) t.since, t.match, t.lobby, t.waits, t.trouble = 0, t.match or 0, t.lobby or 0, t.waits or {}, {} return t end
local runs = {
    { stage = "Raid", victory = true, time = 600, gems = 10 }, { stage = "Raid", victory = false, time = 500 }, { stage = "Raid", victory = false, time = 400 },
    { stage = "Infinite", mode = "infinite", victory = false, time = 3000, waves = 62 }, { stage = "Event", level = "summer2_event", victory = false, time = 100 },
}
local d = Report.build(runs, state({ match = 4600, lobby = 900, waits = { ["Joiners are paused"] = { secs = 1000, fix = { 1 } }, Short = { secs = 60 } } }), 9000, gainsOf)
assert(d.matches == 5 and d.counted == 4 and d.wins == 1, "Infinite is not counted as a loss")
assert(d.modes[1].name == "Infinite" and d.modes[1].wave == 62)
assert(d.gains.gems == 10 and d.play == 4600)
local got = {}
for _, l in d.lost do table.insert(got, l.secs .. " " .. l.text) end
got = table.concat(got, " | ")
assert(got == "3500 The hub was not running | 1000 Joiners are paused | 900 Lost 2 of 3 in Raid", got) -- one lost Hunt and a short wait are left out
assert(#Report.build({}, state({ partial = true }), 40000, gainsOf).lost == 0, "the first report does not guess about time it did not record")
assert(#Report.build(runs, state({ match = 8000, lobby = 500 }), 9000, gainsOf).lost == 1, "normal loading time is no problem")
assert(Report.span(59 * 60) == "59 min" and Report.span(7 * 3600 + 120) == "7h 02m" and Report.span(3) == "1 min")
print("report_test ok")
process.exit(0)

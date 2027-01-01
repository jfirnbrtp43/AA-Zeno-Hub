-- Search ranking, block reordering and the "Why?" line: lune run tools/regression/ui_test (real code cut out of src/)
local fs, luau, process = require("@lune/fs"), require("@lune/luau"), require("@lune/process")
local function cut(path, from, to)
    local src = fs.readFile(path):gsub("\r\n", "\n")
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end
local function run(code, globals) return luau.load(code, { environment = globals })() end
local function noop() end

local score = run(cut("src/native_ui.lua", "local function searchScore", "\nlocal activeTab") .. "\nreturn searchScore", {})
assert(score("sell", "Sell Units in Match", "Auto Sell", "Game", "") > score("sell", "Wave", "Auto Sell", "Game", ""), "a name match beats a box match")
assert(score("raid world", "Select World", "Raid Joiner", "Joiner", ""), "words may match in different places")
assert(score("raid zzz", "Select World", "Raid Joiner", "Joiner", "") == nil, "every word must match")
assert(score("(", "Tier (High)", "a", "b", ""), "pattern characters are plain text")

local cfg, saves = { order = { "A", "B", "C", "D" } }, 0
local Joiner = { orderNames = function() return table.clone(cfg.order) end }
run(cut("src/joiner.lua", "function Joiner.placeMode", "\nlocal backoff"), { Joiner = Joiner, cfg = cfg, Core = { save_config = function() saves += 1 end } })
local function order(name, before) Joiner.placeMode(name, before) return table.concat(cfg.order) end
assert(order("A", "D") == "BCAD") assert(order("D", "B") == "DBCA") assert(order("D", nil) == "BCAD")
assert(order("X", "B") == "BCAD" and order("B", "B") == "BCAD" and saves == 3, "unknown or same place changes nothing")

local paused, on = true, { Raid = true, Portal = true }
local J = { reasons = { Raid = "no world", Portal = "strange reason" }, mode_keys = { Raid = "raid", Portal = "portal" },
    paused = function() return paused end, orderNames = function() return { "World", "Raid", "Portal" } end, modeEnabled = function(n) return on[n] == true end, status = function() return { now = "Raid (no world)" } end }
local Hub = { mode = "lobby", Joiner = J, Lobby = {} }
local Core = { config = { auto = {} } }
local Plan = {}
run(cut("src/plan.lua", "local WHY = {", "local Tabs = Hub.UI"), { Plan = Plan, Hub = Hub, Core = Core, J = function() return J end,
    call = function(n, ...) return J[n](...) end })
local function head(text, id)
    local line, fix = Plan.headline()
    assert(line == text, line)
    assert((fix and fix[1].ids and fix[1].ids[1]) == id, "fix for " .. line)
end
head("Joiners are paused", "PlanPause")
paused = false
Hub.Lobby.waitsFor = "summon" head("Waiting for summons")
Hub.Lobby.waitsFor = "summer merchant" head("Waiting for summer merchant") assert(select(2, Plan.headline())[1].tab == "Summer") Hub.Lobby.waitsFor = nil
head("Raid: Pick a world first", "JoinRaidWorld")
assert(Plan.reason("Portal") == "Strange reason", "an unknown reason is shown as it is")
J.reasons.Portal = nil head("Next: Portal") -- a blocked mode is skipped
J.reasons = {} head("Next: Raid")
on = {} head("Nothing to join, switch a mode on") on = { Raid = true }
Hub.mode = "match" Core.config.auto.replay = true head("Auto Replay is on, so this stage repeats", "AutoReplay")
Core.config.auto.next = true head("Plays the next stage, or repeats when there is none", "AutoNext") Core.config.auto.next = false
Core.config.cycle = { steps = { false, { mode = "Raid", wins = 5 }, { mode = "Portal", wins = 2 } }, i = 2, wins = 1, loop = true }
Hub.Cycle = { active = function() return "portal" end }
local q = Plan.queue()
assert(#q == 2 and q[1].name == "Portal" and q[1].sub == "1 of 2 wins" and q[2].name == "Raid" and q[2].sub == "0 of 5 wins", "the cycle starts at the current step")
-- What the Plan and Joiner tabs say about a mode
Hub.mode, Core.keys = "lobby", function(set) local o = {} for k, v in set or {} do if v then table.insert(o, k) end end return o end
Core.log = error
Hub.Game = { data = function() return { a = { name = "Future City", map = "story" }, b = { name = "Future City", map = "raid", raid_world = true } } end }
Core.config.joiner = { team = { raid = "2" }, raid = { world = "Future City", level = "Level 1" }, portal = { portals = {}, min = 1, max = 5 } }
J.reasons = {}
local i = Plan.info("Raid")
assert(i.where == "Future City, Level 1" and i.map == "raid" and i.team == "2" and not i.missing, "raid: " .. i.where)
local state, why = Plan.check("Raid") assert(state == "OK" and why == "Team 2")
J.reasons.Raid = "no free pad" assert(Plan.check("Raid") == "WAITS")
J.reasons.Raid = "no world" assert(Plan.check("Raid") == "FIX")
state, why = Plan.check("Portal") assert(state == "FIX" and why == "No portal picked", "nothing picked is known before the joiner tried it")
print("ui_test ok")
process.exit(0)

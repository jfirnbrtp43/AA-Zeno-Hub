-- Webhook, watchdog, report and Anonymous Mode: lune run tools/regression/reporting_test (real code of src/ in a fake game; nothing is sent)
local fs, luau, serde, process = require("@lune/fs"), require("@lune/luau"), require("@lune/serde"), require("@lune/process")
local function read(path) return (fs.readFile(path):gsub("\r\n", "\n")) end
local function cut(path, from, to)
    local src = read(path)
    local a = assert(src:find(from, 1, true), from)
    return src:sub(a, assert(src:find(to, a, true), to) - 1)
end
local function run(code, globals, ...) return luau.load(code, { environment = globals })(...) end
local function noop() end
local json = { JSONEncode = function(_, v) return serde.encode("json", v) end, JSONDecode = function(_, s) return serde.decode("json", s) end }
local LP = { Name = "tester", UserId = 7, FindFirstChild = noop }

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end

-- One client with a disk that outlives a hub reload. w.pd = the profile in a match, w.lobby = the lobby's.
local function world()
    local w = { files = {}, now = 1000, job = "server1", pd = nil, lobby = nil, code = 204, sent = {}, saves = 0, logs = {}, config = {} }
    local function env(extra)
        local g = {
            getgenv = function() return {} end, script = {}, workspace = { FindFirstChild = noop },
            isfile = function(p) return w.files[p] ~= nil end, readfile = function(p) return assert(w.files[p], "no file") end,
            writefile = function(p, s) w.files[p] = s end, isfolder = function() return true end,
            request = function(r) if r.Method == "POST" then table.insert(w.sent, r.Body) end return { StatusCode = r.Method == "POST" and w.code or 500 } end,
            task = { spawn = function(f, ...) f(...) end, wait = noop, delay = noop },
            os = setmetatable({ clock = function() return w.now end }, { __index = os }),
            game = { JobId = w.job, GameId = 1, GetService = function(_, n) return n == "HttpService" and json or { LocalPlayer = LP } end },
        }
        for k, v in extra or {} do g[k] = v end
        return g
    end
    w.env = env
    function w.hub() -- Core, RunLog and Webhook as the loader starts them
        local handlers = {}
        local Core = { config = w.config, paths = { data = "Data" }, log = function(...) table.insert(w.logs, table.concat({ ... }, " ")) end }
        function Core.save_config() w.saves += 1 end
        function Core.on(n, f) handlers[n] = handlers[n] or {} table.insert(handlers[n], f) return noop end
        function Core.emit(n, ...) for _, f in handlers[n] or {} do f(...) end end
        run(cut("src/core.lua", "function Core.commas(", "function Core.keys("), { Core = Core, math = math, tostring = tostring, type = type })
        local Hub = { mode = "match", connections = {}, Core = Core, Game = {
            profile = function() return w.lobby end, data = function() return {} end, unit_id = noop,
            loader = function() return { load_client_service = function() return { session = { profile_data = w.pd } } end, load_core_service = noop } end } }
        Hub.RunLog = run(read("src/runlog.lua"), env(), Hub)
        Hub.Webhook = run(read("src/webhook.lua"), env({ getgenv = function() return { ZenoHub = Hub } end }), Hub)
        return Hub
    end
    return w
end

case("webhook: damage in thousands is not ten times too small", function()
    local Hub = world().hub()
    local function text(n) return Hub.Webhook.embed({ damage = n, stage = "Raid" }).embeds[1].description end
    assert(text(56000):find("56.0K damage", 1, true), text(56000))
    assert(text(20.5e6):find("20.5M damage", 1, true) and text(950):find("950 damage", 1, true))
end)
case("webhook: a failed evolve ping waits, a sent one is remembered only once it is out", function()
    local w = world()
    w.config.webhook = { url = "https://discord.com/api/webhooks/x", evolve = true, discord_id = "1" }
    local W, cfg = w.hub().Webhook, w.config.webhook
    w.code = 404
    for _ = 1, 100 do w.now += 3 W.evolveReady("u", "Unit", 10, 5) end
    assert(#w.sent == 1 and w.saves == 0, ("%d posts, %d saves in 5 min"):format(#w.sent, w.saves))
    assert(not cfg.evolve_sent.u, "not marked as sent")
    w.code = 204 w.now += 600
    W.evolveReady("u", "Unit", 10, 5)
    assert(cfg.evolve_sent.u and w.saves == 1)
    w.now += 6000 W.evolveReady("u", "Unit", 10, 5)
    assert(#w.sent == 2, "once per unit")
end)
case("webhook: a reload in the same server keeps the running totals, a new server and the lobby read the profile", function()
    local w = world()
    local function profile(n) return { gem_amount = n, inventory = { normal_items = { arena_ticket = n } }, resources = {} } end
    w.pd = profile(100)
    local Hub = w.hub()
    Hub.Core.emit("run_finished", { gems = 50, item_reward = { arena_ticket = 5 } })
    local W = w.hub().Webhook -- reload: the match still holds the old copy
    assert(W.total("gems") == 150 and W.total("arena_ticket") == 105, "gems " .. tostring(W.total("gems")))
    assert(W.total("dungeon_key") == nil, "an id that is not counted")
    w.job, w.pd = "server2", profile(300)
    W = w.hub().Webhook
    assert(W.total("gems") == 300, "a new server's copy is newer")
    w.lobby = profile(200)
    W = w.hub().Webhook
    assert(W.total("gems") == nil, "a live profile is shown as it is")
    w.lobby = nil
    assert(W.total("gems") == 200, "and was read although the server is the same")
end)
case("runlog: names from the game's data, else a readable id", function()
    local R = world().hub().RunLog
    assert(R.itemName("star_remnant") == "Star Remnant" and R.itemName("gems") == "Gems" and R.unitName("goku_ssj3") == "Goku Ssj3")
    assert(R.readable("EventClover") == "Event Clover")
end)

-- Watchdog in the lobby, one look every 5 s. each(t, Hub) sets the scene; returns rejoins and messages.
local function lobby(minutes, each)
    local now, rejoins, said = 0, 0, 0
    local Hub = { connections = {}, mode = "lobby", Core = { config = { summer = { enable = true }, watchdog = { summary = false } }, save_config = noop, log = noop, emit = noop, paths = { data = "Data" } },
        Summer = { party_role = function() return "Off" end }, Joiner = { paused = function() return false end }, Lobby = {},
        Misc = { missing_players = noop, rejoin = function() rejoins += 1 end }, Webhook = { send = function() said += 1 return true end } }
    local live = setmetatable({}, { __index = function(_, k) return k == "ZenoHub" and now <= minutes * 60 and Hub or nil end }) -- the hub goes away at the end
    run(read("src/watchdog.lua"), { getgenv = function() return live end, workspace = { FindFirstChild = noop },
        os = setmetatable({ clock = function() return now end }, { __index = os }), game = { GetService = function() return { LocalPlayer = LP } end },
        task = { spawn = function(f, ...) f(...) end, delay = noop, wait = function(s) now += s each(now, Hub) end } }, Hub)
    return rejoins, said
end
case("watchdog: a lobby that should join is rejoined, one that waits on purpose is left alone", function()
    local r, said = lobby(14, noop)
    assert(r == 1 and said == 2, ("a real stall: %d rejoins, %d messages"):format(r, said))
    for name, scene in {
        paused = function(_, H) H.Joiner.paused = function() return true end end,
        missing = function(_, H) H.Misc.missing_players = function() return "friend" end end,
        starfall = function(_, H) H.Summer.waitingStarfall = function() return true end end,
        member = function(_, H) H.Summer.party_role = function() return "Member" end end,
        jobs = function(_, H) H.Lobby.waitsFor = "summon" end,
    } do
        r, said = lobby(60, scene)
        assert(r == 0 and said == 0, name .. ": " .. r .. " rejoins, " .. said .. " messages")
    end
end)
case("watchdog: a short job every minute does not hide a stall", function()
    local r = lobby(14, function(t, H) H.Lobby.waitsFor = t % 60 < 5 and "claim" or nil end)
    assert(r == 1, r .. " rejoins")
end)

case("report: a match that ends while the page is open is added without reading the run log again", function()
    local reads, drawn, logs = 0, {}, {}
    local since = os.time() - 60
    local st = { since = since }
    local g = { st = st, isOpen = false, opening = false, Core = { log = function(...) table.insert(logs, table.concat({ ... }, " ")) end }, Hub = { Session = {} },
        runsBetween = function() reads += 1 return { "a", "b" } end, span = tostring, seen = noop, draw = function(_, d) table.insert(drawn, d) end,
        Report = { build = function(runs) if runs[#runs] == "bad" then error("broken") end return { n = #runs, length = 1 } end },
        lib = { ShowPage = function(_, _, _, build) build() end } }
    local open, show = run(cut("src/report.lua", "local shown", "local box = plan") .. "\nreturn open, show", g)
    show() show("c")
    assert(reads == 1 and drawn[1].n == 2 and drawn[2].n == 3, ("%d reads, %d matches"):format(reads, drawn[2] and drawn[2].n or -1))
    open({ since = since, to = since + 5 }) show()
    assert(reads == 3 and drawn[4].n == 2, "another page reads its own matches")
    show("bad")
    assert(logs[1] and logs[1]:find("broken", 1, true) and g.opening == false, "an error is logged and closing works again")
end)

case("anon: a name written after the label was added is masked at once, and no connection stays", function()
    local conns, timers = 0, {}
    local function label(t)
        local fns, text, o = {}, t, nil
        o = setmetatable({}, { __index = function(_, k)
            if k == "Text" then return text end
            return ({ Name = "Owner", IsA = function(_, c) return c == "TextLabel" end, FindFirstAncestor = noop,
                GetPropertyChangedSignal = function() return { Connect = function(_, f)
                    conns += 1 fns[f] = true
                    return { Disconnect = function() if fns[f] then conns -= 1 fns[f] = nil end end }
                end } end })[k]
        end, __newindex = function(_, _, v) if v == text then return end text = v for f in table.clone(fns) do f() end end })
        return o
    end
    local added, hub = nil, nil
    local gui = { DescendantAdded = { Connect = function(_, f) added = f return { Disconnect = noop } end }, GetDescendants = function() return {} end }
    local lp = { Name = "RealName", DisplayName = "RealName", UserId = 7, PlayerGui = gui, FindFirstChild = noop, CharacterAdded = { Connect = function() return { Disconnect = noop } end } }
    hub = { connections = {}, UI = {}, Core = { config = { anon = {} }, save_config = noop }, Game = { data = function() return {} end }, RunLog = { profile = noop } }
    local Anon = run(read("src/anon.lua"), { getgenv = function() return {} end, workspace = { FindFirstChild = noop }, Color3 = { fromRGB = noop }, Enum = { CoreGuiType = {}, UserInputType = {} },
        task = { spawn = noop, wait = noop, delay = function(_, f, ...) local a = { ... } table.insert(timers, function() f(table.unpack(a)) end) end },
        game = { GetService = function(_, n) return n == "Players" and { LocalPlayer = lp } or n == "UserInputService" and { InputBegan = { Connect = function() return { Disconnect = noop } end } } or n == "CoreGui" and gui or {} end } }, hub)
    local l = label("...")
    added(l) assert(conns == 0, "nothing is followed while the mode is off")
    Anon.set(true)
    added(l) l.Text = "@RealName"
    assert(l.Text == "Zeno Hub", l.Text)
    l.Text = "Waiting" l.Text = "by RealName" assert(l.Text == "by Zeno Hub", l.Text)
    hub.Core.config.anon.name = "I am RealName" -- a placeholder that holds the name must not set off its own signal for ever
    l.Text = "RealName" assert(#l.Text < 60, "the text keeps growing")
    timers[#timers]() assert(conns == 0, "let go after 2 s")
    added(l) added(label("x")) assert(conns == 2)
    for _, c in hub.connections do c:Disconnect() end
    assert(conns == 0, conns .. " connections left after the unload")
end)

local failed = 0
for _, c in cases do
    local ok, err = pcall(c[2])
    if not ok then failed += 1 end
    print((ok and "ok    " or "FAIL  ") .. c[1] .. (ok and "" or "\n        " .. tostring(err):split("\n")[1]))
end
print(("%d cases, %d failed"):format(#cases, failed))
if failed > 0 then process.exit(1) end
print("reporting_test ok")

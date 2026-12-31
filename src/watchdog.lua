-- Stall watchdog (docs/features/summer-update.md): an unattended Auto Summer Hunt that stops moving is retried, then rejoined, and the webhook says so.
-- Any mode, joiner or not: a match left on the end screen goes back to the lobby (endScreenCheck).
-- Lobby: no teleport into a Hunt within Lobby Stall minutes -> retry the join at once, at twice that -> rejoin the lobby. Match (autopilot Hunt): the wave
-- (or the end screen) has not changed for Match Stall minutes -> rejoin the lobby. The rejoin is remembered in the config so the next lobby reports it
-- recovered. A summary of the Hunt rounds goes out every Summary Every hours. Needs a valid URL in the Webhook tab; without one it only logs.
local Hub = ...
local Core = Hub.Core
local env = getgenv()
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local LP = Players.LocalPlayer
local LOBBY = Hub.mode == "lobby"

local cfg = Core.config.watchdog or {}
Core.config.watchdog = cfg
local defaults = { enable = true, lobby_min = 5, match_min = 4, summary = true, summary_hours = 24, last_report = 0 }
for k, v in defaults do
    if cfg[k] == nil then
        cfg[k] = v
    end
end
if cfg.last_report == 0 then
    cfg.last_report = os.time()
end -- the first summary comes one interval after the first run

local Watchdog = {}
local function alive()
    return env.ZenoHub == Hub
end
local function summerOn()
    return Core.config.summer and Core.config.summer.enable
end
-- a Summer member waits for the host and follows the host's pick
local function member()
    return summerOn() and Hub.Summer and Hub.Summer.party_role and Hub.Summer.party_role() == "Member"
end
-- Why the lobby joins nothing on purpose: "user" (a choice, may take hours), "jobs" (summons, shops), nil = it should be joining.
local function waitsFor()
    local S, J, M = Hub.Summer, Hub.Joiner, Hub.Misc
    if member() or S and S.waitingStarfall and S.waitingStarfall() or J and J.paused() or M and M.missing_players() then
        return "user"
    end
    return Hub.Lobby and Hub.Lobby.waitsFor and "jobs" or nil
end

local function notify(title, text, color)
    Core.log("watchdog:", title, text)
    if color ~= 0x57F287 then
        Core.emit("trouble", title)
    end -- green = recovered or a summary; the rest goes in the morning report
    if not Hub.Webhook then
        return
    end
    local ok, sent = pcall(Hub.Webhook.send, {
        username = "Zeno Hub",
        embeds = { { title = title, description = ("%s\n%s"):format(LP.Name, text), color = color or 0xF08FB5 } },
    })
    if not ok then
        Core.log("ERROR watchdog webhook", sent)
    end
end

-- Summary of the Hunt rounds logged by src/summer.lua (Data/summer_runs.jsonl), newest `hours` hours.
function Watchdog.summary(hours)
    local path = Core.paths.data .. "/summer_runs.jsonl"
    if not isfile(path) then
        return nil
    end
    local since = os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() - hours * 3600)
    local rounds, wins, pearls, secs = 0, 0, 0, 0
    for line in readfile(path):gmatch("[^\n]+") do
        local ok, r = pcall(HttpService.JSONDecode, HttpService, line)
        if ok and type(r) == "table" and type(r.date) == "string" and r.date >= since and (r.user == nil or r.user == LP.Name) then -- one file for every account; rounds logged before 2026-12-26 have no user
            rounds += 1
            if r.victory then
                wins += 1
            end
            pearls += tonumber(r.rewards and r.rewards.SummerPearls) or 0
            secs += tonumber(r.time) or 0
        end
    end
    if rounds == 0 then
        return nil
    end
    local st = LP:FindFirstChild("_stats")
    local have = st and st:FindFirstChild("_resourceSummerPearls")
    return ("Last %d h: %d rounds (%d won, %d lost), %d Summer Pearls from rounds, %.0f min per round%s"):format(
        hours,
        rounds,
        wins,
        rounds - wins,
        pearls,
        secs / rounds / 60,
        have and (", " .. tostring(have.Value) .. " pearls in hand") or ""
    )
end

local function sendSummary()
    local text = Watchdog.summary(cfg.summary_hours)
    if text then
        notify("Summer Hunt summary", text, 0x57F287)
    end
    return text
end

-- A rejoin made by the watchdog is reported by the lobby that follows it.
if LOBBY and cfg.pending and type(cfg.pending) == "table" then
    local p = cfg.pending
    cfg.pending = nil
    Core.save_config()
    if os.time() - (p.time or 0) < 1800 then
        task.delay(10, function()
            if alive() then
                notify("Recovered", ("Back in the lobby after: %s"):format(tostring(p.text)), 0x57F287)
            end
        end)
    end
end

local loadedAt, seenAt = os.clock(), os.clock()
local stage = 0 -- lobby: 0 none, 1 retried, 2 rejoined
local lastKey, lastChange, warned = nil, os.clock(), false

local function lobbyCheck()
    local gap, why = os.clock() - seenAt, waitsFor()
    seenAt = os.clock()
    if not summerOn() or why == "user" then
        loadedAt = os.clock()
        stage = 0
        return
    end
    if why == "jobs" then
        loadedAt += gap
        return
    end -- the clock stands still: short jobs that keep coming must not hide a stall
    local idle = (os.clock() - loadedAt) / 60
    if stage == 0 and idle >= cfg.lobby_min then
        stage = 1
        if Hub.Summer and Hub.Summer.nudge then
            Hub.Summer.nudge()
        end
        notify("Stalled in the lobby", ("No Hunt started in %d min, retrying the join."):format(cfg.lobby_min), 0xFEE75C)
    elseif stage == 1 and idle >= cfg.lobby_min * 2 then
        stage = 2
        cfg.pending = { time = os.time(), text = ("lobby stall, no Hunt in %d min"):format(cfg.lobby_min * 2) }
        notify("Stalled in the lobby", "Still no Hunt, rejoining.", 0xED4245)
        if Hub.Misc and Hub.Misc.rejoin then
            Hub.Misc.rejoin("watchdog: lobby stall")
        end
    elseif stage == 2 and idle >= cfg.lobby_min * 2 + 3 then
        loadedAt, stage = os.clock(), 0 -- the rejoin did not leave this server (Misc.rejoin gives up after 10 min): start over instead of staying silent
    end
end

-- End screen (user, 2026-11-09): a match never stays on the end screen, whether a joiner started it or not. GameFinished up for 3 min with the hub
-- alive means the finish chain did not get us out (every call tried once, an empty chain after a portal loss with Auto Return Lobby off, a dungeon room
-- that would not open): the lobby remote first, the rejoin a minute later. A dungeon gets 10 min, its last room may still be opening chests
-- (they are kept: the lobby opens them too). A seamless replay drops GameFinished and resets this.
local finAt, finStage = nil, 0
local function endScreenCheck()
    local data = workspace:FindFirstChild("_DATA")
    local fin = data and data:FindFirstChild("GameFinished")
    if not (fin and fin.Value and not member()) then
        finAt, finStage = nil, 0
        return
    end
    finAt = finAt or os.clock()
    local following = Core.config.party and Core.config.party.follow
    local limit = (Hub.Dungeon and Hub.Dungeon.owns_finish() and 10 or following and 2 or 3) * 60
    local up = os.clock() - finAt
    if finStage == 0 and up >= limit then
        finStage = 1
        notify("Stuck on the end screen", ("%d min on the end screen, going back to the lobby."):format(limit / 60), 0xFEE75C)
        Core.save_config() -- before the teleport (OnTeleport does not fire)
        task.spawn(pcall, Hub.Game.invoke, "teleport_back_to_lobby")
    elseif finStage == 1 and up >= limit + 60 then
        finStage = 2
        cfg.pending = { time = os.time(), text = "end screen, the lobby call did not teleport" }
        notify("Stuck on the end screen", "Still here, rejoining.", 0xED4245)
        if Hub.Misc and Hub.Misc.rejoin then
            Hub.Misc.rejoin("watchdog: end screen")
        end
    elseif finStage == 2 and up >= limit + 60 + 660 then
        finAt, finStage = nil, 0 -- Misc.rejoin gave up after 10 min: start over
    end
end

local function matchCheck()
    local hunt = Hub.Summer and Hub.Summer.piloting()
    local limit = hunt and cfg.match_min or math.max(cfg.match_min, 20) -- other modes: a long boss wave is not a stall
    local wave = workspace:FindFirstChild("_wave_num")
    local data = workspace:FindFirstChild("_DATA")
    local fin = data and data:FindFirstChild("GameFinished")
    local key = tostring(wave and wave.Value) .. "/" .. tostring(fin and fin.Value)
    if key ~= lastKey then
        lastKey, lastChange, warned = key, os.clock(), false
        return
    end
    if fin and fin.Value and not hunt then
        lastChange = os.clock()
        return
    end -- endScreenCheck's job
    local started = data and data:FindFirstChild("GameStarted")
    if not hunt and not (started and started.Value) then
        lastChange = os.clock()
        return
    end
    if warned and (os.clock() - lastChange) / 60 >= limit + 11 then
        lastChange, warned = os.clock(), false
    end -- the rejoin gave up: watch again
    if not warned and (os.clock() - lastChange) / 60 >= limit then
        warned = true
        local text = ("no wave change for %d min (wave %s%s)"):format(
            limit,
            tostring(wave and wave.Value),
            fin and fin.Value and ", end screen" or ""
        )
        cfg.pending = { time = os.time(), text = text }
        notify("Match stalled", text .. ", rejoining.", 0xED4245)
        if Hub.Misc and Hub.Misc.rejoin then
            Hub.Misc.rejoin("watchdog: match stall")
        end
    end
end

task.spawn(function()
    task.wait(15)
    local tick = 0
    while alive() do
        if cfg.enable then
            local ok, err = pcall(LOBBY and lobbyCheck or matchCheck)
            if not ok then
                Core.log("ERROR watchdog", err)
            end
        end
        if not LOBBY then -- always on: without it one failed call leaves the account on the results screen
            local ok, err = pcall(endScreenCheck)
            if not ok then
                Core.log("ERROR watchdog end screen", err)
            end
        end
        tick += 1
        if tick % 12 == 0 and cfg.summary and os.time() - cfg.last_report >= cfg.summary_hours * 3600 then
            cfg.last_report = os.time()
            Core.save_config()
            pcall(sendSummary)
        end
        task.wait(5)
    end
end)

local Tabs = Hub.UI and Hub.UI.Tabs
if Tabs then
    local function set(key)
        return function(v)
            cfg[key] = v
            Core.save_config()
        end
    end
    local box = Hub.FailsafeBox or Tabs.Settings:AddLeftGroupbox("Failsafe", "life-buoy") -- the box src/match.lua made (Auto Rejoin and Loading Failsafe are in it)
    box:AddToggle(
        "WatchdogEnable",
        {
            Text = "Stall Watchdog",
            Tooltip = "While Auto Summer Hunt runs: retries a lobby that never starts a Hunt, rejoins a match whose wave stopped, and reports both to the webhook (Webhook tab). Reports 'recovered' after the rejoin. Any match that sits on the end screen for 3 minutes (a dungeon: 10) goes back to the lobby.",
            Default = cfg.enable,
            Callback = set("enable"),
        }
    )
    box:AddSlider(
        "WatchdogLobby",
        {
            Text = "Lobby Stall",
            Tooltip = "No Hunt started after this long: retry. After twice as long: rejoin.",
            Default = cfg.lobby_min,
            Min = 2,
            Max = 30,
            Rounding = 0,
            Suffix = " min",
            Callback = set("lobby_min"),
        }
    )
    box:AddSlider(
        "WatchdogMatch",
        {
            Text = "Match Stall",
            Tooltip = "The wave (or end screen) has not changed this long: rejoin the lobby.",
            Default = cfg.match_min,
            Min = 2,
            Max = 30,
            Rounding = 0,
            Suffix = " min",
            Callback = set("match_min"),
        }
    )
    box:AddToggle(
        "WatchdogSummary",
        {
            Text = "Hunt Summary Webhook",
            Tooltip = "Sends the rounds, wins and Summer Pearls of the last interval to the webhook.",
            Default = cfg.summary,
            Callback = set("summary"),
        }
    )
    box:AddSlider(
        "WatchdogHours",
        {
            Text = "Summary Every",
            Default = cfg.summary_hours,
            Min = 1,
            Max = 48,
            Rounding = 0,
            Suffix = " h",
            Callback = set("summary_hours"),
        }
    )
    box:AddButton("Send Summary Now", function()
        local text = sendSummary()
        pcall(
            Hub.UI.Library.Notify,
            Hub.UI.Library,
            { Title = "Zeno Hub", Description = text or "No Hunt rounds logged in that time.", Time = 6 }
        )
    end)
end

return Watchdog

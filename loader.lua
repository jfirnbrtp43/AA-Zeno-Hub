-- Zeno Hub loader (Anime Adventures). Entry point; also what queue_on_teleport re-runs.
-- Dev mode: modules come from workspace "Zeno Hub/Dev/" (mirrored from the repo by tools/sync.ps1,
-- since the executor cannot read outside workspace).
local LOBBY_PLACE = 8304191830
-- Autoexec and the queue_on_teleport copy both start this file after a teleport; the second start is dropped.
-- shortcut: a manual re-run within 20 s of boot is ignored too; Hub.reload clears the stamp.
local env = getgenv()
-- Boot trace, one line per start (Logs/boot_trace.log). After about 2.5% of teleports the hub log shows no "loaded" line for 2 to 155 min: a start here
-- without a "loaded" there = the loader stopped early; no start here either = the executor or the autoexec never ran it.
pcall(function()
    local path = "Zeno Hub/Logs/boot_trace.log"
    local line = ("%s start place %s loaded %s\n"):format(os.date("%Y-%m-%d %H:%M:%S"), tostring(game.PlaceId), tostring(game:IsLoaded()))
    if isfile(path) then
        appendfile(path, line)
    else
        writefile(path, line)
    end
end)
if env.ZenoHubBoot and os.time() - env.ZenoHubBoot < 20 then
    return
end
env.ZenoHubBoot = os.time()
local DEV_DIR = "Zeno Hub/Dev/"
-- Hosted build for friends: the public repo's main branch, served raw. Machines with Dev files still prefer those.
local BASE_URL = "https://raw.githubusercontent.com/jfirnbrtp43/AA-Zeno-Hub/main/"
-- Luarmor build (tools/build_bundle.py): BUNDLED becomes the table of every module, BOOT the line that starts the protected loader
-- again (reload and teleport). Both stay nil in the repo copy.
local BUNDLED = nil
local BOOT = nil

-- getgenv().ZenoForceHosted = true before running makes a machine that has Dev files load the hosted build
-- (how the friend's setup is tested without moving the Dev folder).
local DEV = not BUNDLED and not env.ZenoForceHosted and isfile(DEV_DIR .. "loader.lua")
assert(BUNDLED or DEV or BASE_URL, "Zeno Hub: no dev files and no BASE_URL")

-- The line that runs the Luarmor loader again: the key has to be set first, the teleport and the reload start from a clean global.
local function bundled_boot()
    return ("script_key=%q; %s"):format(tostring(env.script_key or script_key or ""), BOOT)
end

-- Queue first, before any wait: a teleport while Roblox or the modules still load (the 60 s failsafe too) re-injects. The executor keeps every queued
-- string (one per reload), so the queued code boots only once per server.
local qot = queue_on_teleport or (syn and syn.queue_on_teleport)
if qot and not env.ZenoHubQueued then
    env.ZenoHubQueued = true
    local boot = BUNDLED and bundled_boot()
        or DEV and ("loadstring(readfile(%q))()"):format(DEV_DIR .. "loader.lua")
        or ("for i = 1, 5 do local ok, s = pcall(game.HttpGet, game, %q) local f = ok and loadstring(s) if f then f() break end task.wait(i) end"):format(
            BASE_URL .. "loader.lua"
        )
    qot("if getgenv().ZenoHubBooted then return end getgenv().ZenoHubBooted = true " .. boot)
end

-- Failsafe for Roblox's own loading hanging: no module would ever run, so this one lives here (fixed 60 s,
-- no config read yet). The in-game Loading screen has its own, configurable one in match.lua.
task.spawn(function()
    task.wait(60)
    if not game:IsLoaded() then
        pcall(function()
            game:GetService("TeleportService"):Teleport(LOBBY_PLACE)
        end)
    end
end)
if not game:IsLoaded() then
    game.Loaded:Wait()
end

local Players = game:GetService("Players")
while not Players.LocalPlayer do
    task.wait()
end

if env.ZenoHub and env.ZenoHub.unload then
    pcall(env.ZenoHub.unload)
end

local Hub = {
    dev = DEV,
    mode = game.PlaceId == LOBBY_PLACE and "lobby" or "match",
    connections = {},
}
env.ZenoHub = Hub

-- One network blip must not cost a module (or the whole hub) for the visit.
local function fetch(path)
    local err
    for try = 1, 5 do
        local ok, src = pcall(game.HttpGet, game, BASE_URL .. path)
        if ok and loadstring(src) then
            return src
        end
        err = ok and "not a script: " .. tostring(src):sub(1, 60) or src
        task.wait(try)
    end
    error("Zeno Hub: could not download " .. path .. ": " .. tostring(err))
end

function Hub.require(name, context)
    context = context or Hub
    if BUNDLED then
        return assert(BUNDLED[name], "Zeno Hub: no module " .. name)(context)
    end
    local path = "src/" .. name .. ".lua"
    local src = DEV and readfile(DEV_DIR .. path) or fetch(path)
    local fn = assert(loadstring(src, "=Zeno/" .. path))
    return fn(context)
end

function Hub.unload()
    local conns = Hub.connections
    Hub.connections = {} -- a second pass (replaced below) must not run a restore twice: it could undo the new hub's hook
    for _, c in conns do
        pcall(function()
            c:Disconnect()
        end)
    end
    if Hub.Core then
        Hub.Core.save_config()
    end
    if env.ZenoHub == Hub then
        env.ZenoHub = nil
    end -- before the window: every loop of this hub stops even when closing it fails
    if Hub.UI and Hub.UI.Library and not Hub.UI.Library.Unloaded then
        local ok, err = pcall(function()
            Hub.UI.Library:Unload()
        end)
        if not ok then
            Hub.Core.log("ERROR unload window:", err)
        end
    end
end

-- Re-run the loader (after a config reset) so every module reads the new hub.json.
function Hub.reload()
    local src = BUNDLED and bundled_boot() or DEV and readfile(DEV_DIR .. "loader.lua") or fetch("loader.lua")
    Hub.unload()
    env.ZenoHubBoot = nil
    task.defer(function()
        loadstring(src)()
    end)
end

Hub.Core = Hub.require("core")
Hub.Game = Hub.require("game")
-- Dev mirror version stamp written by tools/sync.ps1 (commit, uncommitted count, sync time).
local version = ""
if DEV then
    local vok, v = pcall(readfile, DEV_DIR .. "VERSION.txt")
    if vok then
        version = v:match("%S[^%c]*") or ""
    end
end
Hub.version = version
Hub.Core.log("loaded", Hub.mode, "place", game.PlaceId, DEV and "dev" or "hosted", version)

local function restoreIdentity()
    if setthreadidentity then
        pcall(setthreadidentity, 8)
    end
end

-- One broken module must not take the others down. Keep literal string calls to Hub.require in each wrapper so
-- tools/build_bundle.py can check that every required module is bundled.
-- A second start can replace this hub while it is still loading: what the running module made after the unload is cut here.
local function replaced()
    if env.ZenoHub == Hub then
        return false
    end
    Hub.unload()
    return true
end

local function loadMod(field, name, fn)
    if replaced() then
        return
    end
    local ok, mod = xpcall(fn, debug.traceback)
    if ok then
        Hub[field] = mod
    else
        Hub.Core.log("ERROR " .. name .. ":", mod)
    end
    replaced()
end

-- No UI = safe mode: every module still starts its loops (each one checks Hub.UI). getgenv().ZenoNoUI = true before running tests that path.
local uiOk, uiErr = pcall(function()
    if env.ZenoNoUI then
        error("ZenoNoUI is set")
    end
    Hub.UI = Hub.require("ui")
end)
if not uiOk then
    Hub.Core.log("ERROR ui:", uiErr, "| running without a window (safe mode)")
end
if replaced() then
    return
end

loadMod("UIKit", "uikit", function()
    return Hub.require("uikit")
end)

-- Before Abilities, AutoPlay and Phoenix: their unit options live on the unit's page (Hub.Units.box).
loadMod("Units", "units", function()
    return Hub.require("units")
end)
restoreIdentity() -- the game's unit picture code can leave this thread at a lower identity; every module after it would fail

loadMod("RunLog", "runlog", function()
    return Hub.require("runlog")
end)
loadMod("Webhook", "webhook", function()
    return Hub.require("webhook")
end)
loadMod("Match", "match", function()
    return Hub.require("match")
end)
loadMod("Macro", "macro", function()
    return Hub.require("macro")
end)
loadMod("RoomPower", "roompower", function()
    return Hub.require("roompower")
end)
loadMod("Dungeon", "dungeon", function()
    return Hub.require("dungeon")
end)
loadMod("Joiner", "joiner", function()
    return Hub.require("joiner")
end)
loadMod("Mansion", "mansion", function()
    return Hub.require("mansion")
end)

-- Skins before Summer: its Hunt loop calls Hub.Skins on its first pass (a nil there cost 40 s per lobby visit overnight).
loadMod("Skins", "skins", function()
    return Hub.require("skins")
end)

-- After Skins: it ranks the units.
loadMod("RoomTeams", "roomteams", function()
    return Hub.require("roomteams")
end)
loadMod("MansionPage", "mansionpage", function()
    return Hub.require("mansionpage")
end)
restoreIdentity()

-- Before Abilities and AutoPlay: they ask Hub.Summer for the autopilot settings while they load.
loadMod("Summer", "summer", function()
    return Hub.require("summer")
end)

-- Before Abilities and AutoPlay: they ask Hub.Takedown for its farm settings while they load.
loadMod("Takedown", "takedown", function()
    return Hub.require("takedown")
end)

loadMod("Gameplay", "gameplay", function()
    return Hub.require("gameplay")
end)
loadMod("Abilities", "abilities", function()
    return Hub.require("abilities")
end)
loadMod("AutoPlay", "autoplay", function()
    return Hub.require("autoplay")
end)
loadMod("SmartLog", "smartlog", function()
    return Hub.require("smartlog")
end)
loadMod("Phoenix", "phoenix", function()
    return Hub.require("phoenix")
end)

-- After AutoPlay: it adds a groupbox to the Auto Play tab and writes AutoPlay's learned-spot store.
loadMod("MapPicker", "mappicker", function()
    return Hub.require("mappicker")
end)

loadMod("Lobby", "lobby", function()
    return Hub.require("lobby")
end)
loadMod("Relics", "relics", function()
    return Hub.require("relics")
end)
loadMod("Misty", "misty", function()
    return Hub.require("misty")
end)
loadMod("Stadium", "stadium", function()
    return Hub.require("stadium")
end)
loadMod("Halloween", "halloween", function()
    return Hub.require("halloween")
end)
loadMod("Charms", "charms", function()
    return Hub.require("charms")
end)
loadMod("Party", "party", function()
    return Hub.require("party")
end)

-- After Joiner (its mode names) and before the lobby loop's first pass: the joiner waits for it.
loadMod("Cycle", "cycle", function()
    return Hub.require("cycle")
end)

loadMod("Misc", "misc", function()
    return Hub.require("misc")
end)

-- After Misc: its box goes in the Misc tab.
loadMod("Badges", "unitbadges", function()
    return Hub.require("unitbadges")
end)

loadMod("Anon", "anon", function()
    return Hub.require("anon")
end)
loadMod("Info", "info", function()
    return Hub.require("info")
end)

-- After Info (its tab) and Webhook (the report): rewards per hour since the session began.
loadMod("Session", "session", function()
    return Hub.require("session")
end)

-- After Misc: it rejoins through Hub.Misc and shares the Misc tab.
loadMod("Watchdog", "watchdog", function()
    return Hub.require("watchdog")
end)

-- After Macro (its config and dropdowns) and Units (picture code): the second macro window opens from a button in the Macro tab.
loadMod("Studio", "studio", function()
    return Hub.require("studio")
end)

-- After Joiner and every mode module it reads; at run time only (Hub.Joiner, Hub.Dungeon, ...).
loadMod("Plan", "plan", function()
    return Hub.require("plan")
end)
restoreIdentity() -- unit pictures

-- After Plan (its reasons and box), Session (names and gains) and the UI: opens over the window when somebody comes back.
loadMod("Report", "report", function()
    return Hub.require("report")
end)

-- Last: puts every module's boxes in their column and order (docs/features/ui-layout.md).
loadMod("Layout", "layout", function()
    return Hub.require("layout")
end)
-- After Layout: they show the Auto Play and Joiner tabs' boxes page by page.
loadMod("AutoPlayPage", "autoplaypage", function()
    return Hub.require("autoplaypage")
end)
restoreIdentity() -- unit pictures
loadMod("JoinerPage", "joinerpage", function()
    return Hub.require("joinerpage")
end)
loadMod("EventPages", "eventpages", function()
    return Hub.require("eventpages")
end)
restoreIdentity() -- unit pictures

-- After Layout: the pages of the Macro, Info and Settings tabs.
loadMod("HubPages", "hubpages", function()
    return Hub.require("hubpages")
end)
-- After Layout: the Lobby tab's job list and the pages of the Game tab.
loadMod("LobbyPages", "lobbypages", function()
    return Hub.require("lobbypages")
end)
loadMod("Gear", "gear", function()
    return Hub.require("gear")
end)
loadMod("GearPage", "gearpage", function()
    return Hub.require("gearpage")
end)
loadMod("Tournament", "tournament", function()
    return Hub.require("tournament")
end)
restoreIdentity() -- unit and item pictures

Hub.booted = true -- every module is there: what asks other modules at load waits for this (src/macro.lua)

return Hub

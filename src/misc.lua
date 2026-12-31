-- Misc and Settings tabs (docs/features/misc-settings.md): Teleport to Lobby if Players Join, Walk To Units,
-- UI control, failsafe (auto rejoin, Leave Match If ...), script config reset, Advanced kill switches, themes, about.
-- Options live in Core.config.misc (hub.json).
local Hub = ...
local Core = Hub.Core
local env = getgenv()
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")
local GuiService = game:GetService("GuiService")
local LP = Players.LocalPlayer
local LOBBY_PLACE = 8304191830
local MATCH = Hub.mode == "match"

local cfg = Core.config.misc or {}
Core.config.misc = cfg
-- 2026-12: Leave Match If I Deal No Damage / My Damage is Low became sliders (0 = off); the old on/off keys are folded in once.
if cfg.leave_idle ~= nil then
    cfg.idle_secs = cfg.leave_idle and cfg.idle_secs or 0
    cfg.leave_idle = nil
end
if cfg.leave_low ~= nil then
    cfg.low_dmg = cfg.leave_low and cfg.low_dmg or 0
    cfg.leave_low = nil
end
local defaults = {
    lobby_on_join = false,
    walk_units = false,
    ui_key = "RightControl",
    ui_button = false,
    auto_rejoin = true,
    idle_secs = 0,
    leave_weak = false,
    weak_dmg = 0,
    weak_wave = 24,
    low_dmg = 0,
    min_players = 0,
}
for k, v in defaults do
    if cfg[k] == nil then
        cfg[k] = v
    end
end
-- Walk Around and Rejoin Ping Freeze were removed 2026-11-10 (Walk To Units covers the first, the second never fired in the logs).
cfg.walk, cfg.ping_freeze = nil, nil

local function alive()
    return env.ZenoHub == Hub
end
local Misc = {}

-- Safe mode: when the UI library did not load, this file used to stop here, before the rejoin, the error-prompt rejoin and the ping-freeze check
-- (so a UI failure also removed every recovery path, and the watchdog's Hub.Misc.rejoin was nil). Without a UI every Add* call below lands on a
-- stub that swallows it, and the code in between still runs.
local UI = Hub.UI
local stub
stub = setmetatable({}, {
    __index = function()
        return stub
    end,
    __call = function()
        return stub
    end,
})
local Library, Tabs = UI and UI.Library or stub, UI and UI.Tabs or stub
local function set(key)
    return function(v)
        cfg[key] = v
        Core.save_config()
    end
end
local function notify(text)
    pcall(Library.Notify, Library, { Title = "Zeno Hub", Description = text, Time = 5 })
end

-- Leave for the lobby place. TeleportService works whatever state the server is in (same call as the loading failsafe).
local leaving = false
function Misc.rejoin(reason)
    if leaving then
        return
    end
    leaving = true
    Core.log("rejoin:", reason)
    Core.save_config()
    task.spawn(function()
        -- every 15 s for 10 minutes (a failed teleport leaves the error prompt up and the game does not retry by itself)
        for _ = 1, 40 do
            if not alive() then
                return
            end
            pcall(TeleportService.Teleport, TeleportService, LOBBY_PLACE, LP)
            task.wait(15)
        end
        leaving = false
    end)
end

-- Misc > Players
local players = Tabs.Misc:AddRightGroupbox("Players", "users")
players:AddToggle(
    "LobbyOnJoin",
    {
        Text = "Teleport to Lobby if Players Join",
        Tooltip = "Match only: returns to the lobby when another player is in your server. Players in your party-farming list are ignored.",
        Default = cfg.lobby_on_join,
        Callback = set("lobby_on_join"),
    }
)

-- A name token matches a player by exact user name or display name.
local function matches(p, token)
    token = token:lower()
    return p.Name:lower() == token or p.DisplayName:lower() == token
end
local function exempt(p)
    local names = (Core.config.party and Core.config.party.names) or ""
    for token in names:gmatch("[^,;%s]+") do
        if matches(p, token) then
            return true
        end
    end
    return false
end

-- Player protection (competitor parity, 2026-11-10): the first listed name that is not in this server yet, or nil.
-- Lobby.hold (src/lobby.lua) holds the joiners and the Summer Hunt while this returns one.
function Misc.missing_players()
    for token in (cfg.wait_names or ""):gmatch("[^,;%s]+") do
        local here = false
        for _, p in Players:GetPlayers() do
            local t = token:lower() -- the start of a name is enough here (matches() is exact: it decides who is exempt)
            if p ~= LP and (p.Name:lower():sub(1, #t) == t or p.DisplayName:lower():sub(1, #t) == t) then
                here = true
                break
            end
        end
        if not here then
            return token
        end
    end
end
players:AddInput("WaitNames", {
    Text = "Hold Joins until Here",
    Tooltip = "Names (separated by commas) of players who must be in your lobby server before any joiner runs. Empty = off. The start of a name is enough.",
    Default = cfg.wait_names or "",
    Placeholder = "name1, name2",
    Callback = function(v)
        cfg.wait_names = v
        Core.save_config()
    end,
})

-- Hide Other Players: only on your screen. Their characters are made invisible again every 2 s (accessories load late); off shows them at once.
players:AddToggle(
    "HideOthers",
    {
        Text = "Hide Other Players",
        Tooltip = "Only on your screen. Turn off to show them again.",
        Default = cfg.hide_others,
        Callback = set("hide_others"),
    }
)
local function hideChar(char, on)
    for _, d in char:GetDescendants() do
        if d:IsA("BasePart") then
            d.LocalTransparencyModifier = on and 1 or 0
        end
    end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if hum then
        hum.DisplayDistanceType = on and Enum.HumanoidDisplayDistanceType.None or Enum.HumanoidDisplayDistanceType.Viewer
    end
end
task.spawn(function()
    local was = false
    while alive() do
        if cfg.hide_others or was then
            for _, p in Players:GetPlayers() do
                if p ~= LP and p.Character then
                    pcall(hideChar, p.Character, cfg.hide_others)
                end
            end
            was = cfg.hide_others
        end
        task.wait(2)
    end
end)

-- Leave if I Deal No Damage / Leave on Weak Teammates (competitor parity, 2026-11-10). Every player carries a `_stats.damage_dealt`
-- NumberValue (checked live on our own player, lobby; other players' copies UNVERIFIED). The level check of the competitor is not built.
if MATCH then
    task.spawn(function()
        local lastDmg, lastMove = nil, os.clock()
        while alive() do
            task.wait(2)
            local data = workspace:FindFirstChild("_DATA")
            local started, fin = data and data:FindFirstChild("GameStarted"), data and data:FindFirstChild("GameFinished")
            local wave = workspace:FindFirstChild("_wave_num")
            if leaving or not (started and fin and wave) then
                continue
            end
            local mine = LP:FindFirstChild("_stats") and LP._stats:FindFirstChild("damage_dealt")
            if not (started.Value and not fin.Value and wave.Value >= 1 and mine) then
                lastMove = os.clock() -- the clock starts at wave 1
            else
                if mine.Value ~= lastDmg then
                    lastDmg, lastMove = mine.Value, os.clock()
                end
                if cfg.idle_secs > 0 and os.clock() - lastMove >= cfg.idle_secs then
                    Misc.rejoin(("no damage for %d s"):format(cfg.idle_secs))
                elseif cfg.low_dmg > 0 and wave.Value >= cfg.weak_wave and mine.Value < cfg.low_dmg then
                    Misc.rejoin(("my damage %d is under %d at wave %d"):format(mine.Value, cfg.low_dmg, wave.Value))
                elseif cfg.min_players > 0 and #Players:GetPlayers() < cfg.min_players then
                    Misc.rejoin(("only %d players left, minimum %d"):format(#Players:GetPlayers(), cfg.min_players))
                elseif cfg.leave_weak and wave.Value >= cfg.weak_wave then
                    for _, p in Players:GetPlayers() do
                        local d = p ~= LP and not exempt(p) and p:FindFirstChild("_stats") and p._stats:FindFirstChild("damage_dealt")
                        if d and d.Value <= cfg.weak_dmg then
                            Misc.rejoin(("%s dealt %d damage by wave %d"):format(p.Name, d.Value, wave.Value))
                            break
                        end
                    end
                end
            end
        end
    end)
    task.spawn(function()
        while alive() do
            task.wait(2)
            if cfg.lobby_on_join and not leaving then
                for _, p in Players:GetPlayers() do
                    if p ~= LP and not exempt(p) then
                        Misc.rejoin("player joined: " .. p.Name)
                        break
                    end
                end
            end
        end
    end)
end

-- Misc > Secure: Walk To Units (the box is made by src/match.lua next to Anti-AFK)
local secure = Hub.SecureBox
-- Walk To Units (user, 2026-11-03): Auto Play calls Misc.walkTo(position) after it places or upgrades a unit; the character walks next to it.
function Misc.walkTo(pos)
    if not (MATCH and cfg.walk_units) then
        return
    end
    local hum = LP.Character and LP.Character:FindFirstChildOfClass("Humanoid")
    if not (hum and hum.Health > 0) then
        return
    end
    pcall(hum.MoveTo, hum, pos + Vector3.new(3, 0, 3))
end
if secure then
    secure:AddToggle(
        "WalkToUnits",
        {
            Text = "Walk To Units",
            Tooltip = "Match only: the character walks to the unit Auto Play just placed or upgraded.",
            Default = cfg.walk_units,
            Callback = set("walk_units"),
        }
    )
end

-- Settings > About
local info = Tabs.Settings:AddLeftGroupbox("About", "info")
info:AddLabel("Zeno Hub | Anime Adventures", true)
info:AddLabel(("Version: %s"):format(Hub.version ~= "" and Hub.version or "hosted build"), true)
info:AddLabel("Auto Execute on Teleport: always on (the hub queues itself before every teleport).", true)
info:AddLabel(("Log files: workspace/%s"):format(tostring(Core.paths.logs)), true)

-- Settings > UI Control
local ui = Tabs.Settings:AddLeftGroupbox("UI Control", "mouse-pointer-2")
ui:AddLabel("Toggle UI"):AddKeyPicker("UIKey", {
    Default = cfg.ui_key,
    Mode = "Toggle",
    NoUI = true,
    Text = "Toggle UI",
    ChangedCallback = function(key)
        if typeof(key) == "EnumItem" then
            cfg.ui_key = key.Name
            Core.save_config()
        end
    end,
})
Library.ToggleKeybind = Library.Options.UIKey
local button
local function showButton(v)
    if Library.IsMobile then
        return
    end -- Obsidian already makes its own on mobile
    if v and not button then
        button = Library:AddDraggableButton("Toggle", function()
            Library:Toggle()
        end, true)
    end
    if button then
        button.Button.Visible = v
    end
end
ui:AddToggle("UIButton", {
    Text = "Display Toggle UI Button",
    Tooltip = "A draggable on-screen button that shows or hides this window.",
    Default = cfg.ui_button,
    Callback = function(v)
        cfg.ui_button = v
        Core.save_config()
        showButton(v)
    end,
})
if cfg.ui_button then
    showButton(true)
end
ui:AddDropdown("UITheme", {
    Text = "Window Theme",
    Values = { "Zeno Purple", "Stadium Crimson", "AA Classic Gold" },
    Default = (Core.config.ui and Core.config.ui.theme) or "Zeno Purple",
    Tooltip = "Color theme for Zeno Hub. Applies on the next reload.",
    Callback = function(v)
        Core.config.ui = Core.config.ui or {}
        Core.config.ui.theme = v
        Core.save_config()
    end,
})
ui:AddButton({
    Text = "Unload Hub (double-click)",
    Risky = true,
    Tooltip = "Stops the hub and closes this window; it comes back at the next teleport or when you run it again.",
    DoubleClick = true,
    Func = function()
        Hub.unload()
    end,
})

-- Settings > Failsafe
local fs = Hub.FailsafeBox or Tabs.Settings:AddLeftGroupbox("Failsafe", "life-buoy") -- match.lua creates it first
fs:AddToggle(
    "AutoRejoin",
    {
        Text = "Auto Rejoin",
        Tooltip = "If you get kicked or disconnected, teleport back to the lobby. Only works while the script is running in the game; it cannot reopen a closed Roblox client.",
        Default = cfg.auto_rejoin,
        Callback = set("auto_rejoin"),
    }
)
-- Leave Match If ...: the lobby-return rules (match only; the loop is at the top of this file). 0 = off.
fs:AddSlider(
    "LeaveIdle",
    {
        Text = "Leave Match If I Deal No Damage",
        Suffix = " s",
        Tooltip = "Match only: back to the lobby when your units deal no damage for this long (counted from wave 1). 0 = off.",
        Default = cfg.idle_secs,
        Min = 0,
        Max = 600,
        Rounding = 0,
        Callback = set("idle_secs"),
    }
)
local weakDmg
fs:AddToggle("LeaveWeak", {
    Text = "Leave Match If Weak Teammates",
    Tooltip = "Match only: back to the lobby when another player (not one in your party-farming list) has dealt too little damage by the wave below.",
    Default = cfg.leave_weak,
    Callback = function(v)
        cfg.leave_weak = v
        Core.save_config()
        if weakDmg then
            weakDmg:SetVisible(v)
        end
    end,
})
weakDmg = fs:AddSlider(
    "WeakDmg",
    {
        Text = "Weak Teammate Damage",
        Suffix = " damage",
        Tooltip = "A teammate who dealt this much damage or less counts as weak.",
        Default = cfg.weak_dmg,
        Min = 0,
        Max = 100000,
        Rounding = 0,
        Callback = set("weak_dmg"),
    }
)
weakDmg:SetVisible(cfg.leave_weak)
fs:AddSlider(
    "LowDmg",
    {
        Text = "Leave Match If My Damage is Low",
        Suffix = " damage",
        Tooltip = "Match only: back to the lobby when your damage is still under this at the wave below. 0 = off.",
        Default = cfg.low_dmg,
        Min = 0,
        Max = 10000000,
        Rounding = 0,
        Callback = set("low_dmg"),
    }
)
fs:AddSlider(
    "WeakWave",
    {
        Text = "Check Damage from Wave",
        Suffix = " wave",
        Tooltip = "The wave from which the weak teammate and low damage checks start.",
        Default = cfg.weak_wave,
        Min = 1,
        Max = 100,
        Rounding = 0,
        Callback = set("weak_wave"),
    }
)
fs:AddSlider(
    "MinPlayers",
    {
        Text = "Leave Match If Fewer Players Than",
        Suffix = " players",
        Tooltip = "Match only: back to the lobby when the server has fewer players than this, counting you. 0 = off.",
        Default = cfg.min_players,
        Min = 0,
        Max = 6,
        Rounding = 0,
        Callback = set("min_players"),
    }
)
Misc.failsafe = fs -- other modules add their own failsafe options to this box
table.insert(
    Hub.connections,
    GuiService.ErrorMessageChanged:Connect(function()
        local msg = GuiService:GetErrorMessage()
        if cfg.auto_rejoin and msg ~= "" then
            if msg ~= "DisconnectClientInitiated" then
                Core.log("error prompt:", msg)
                Core.emit("trouble", msg)
            end -- that one is every normal teleport
            task.delay(3, Misc.rejoin, "error prompt: " .. msg)
        end
    end)
)
-- ErrorMessageChanged fires once; when the retries above ran out (10 min) and the prompt is still up, start them again.
task.spawn(function()
    while alive() do
        task.wait(30)
        if cfg.auto_rejoin and not leaving and GuiService:GetErrorMessage() ~= "" then
            Misc.rejoin("error prompt still up")
        end
    end
end)

-- Settings > Script Config. Reset keeps the whole webhook table (URL, Discord user id, ping list, emoji ids); the old settings go to hub.backup.json.
local cfgBox = Tabs.Settings:AddRightGroupbox("Script Config", "file-json")
local function swap()
    local keepWebhook = Core.config.webhook
    pcall(writefile, Core.paths.config .. "/hub.backup.json", HttpService:JSONEncode(Core.config))
    for k in Core.config do
        Core.config[k] = nil
    end
    if keepWebhook then
        Core.config.webhook = keepWebhook
    end
    Core.save_config()
    notify("Settings reset, reloading the hub.")
    task.delay(1, Hub.reload)
end
function Misc.reset()
    task.defer(swap)
end
cfgBox:AddButton({
    Text = "Reset Settings (double-click)",
    Risky = true,
    Tooltip = "Resets every setting to its default and reloads; the webhook settings are kept and a backup is saved in hub.backup.json.",
    DoubleClick = true,
    Func = Misc.reset,
})

-- Settings > Advanced: kill switches for the features that are always on (honored by lobby.lua and the other owners).
local adv = Tabs.Settings:AddRightGroupbox("Advanced", "wrench")
Core.config.advanced = Core.config.advanced or {}
local function advToggle(key, text, tip)
    adv:AddToggle("Adv_" .. key, {
        Text = text,
        Tooltip = tip .. " Turn off only if a game update breaks it.",
        Default = Core.config.advanced[key] ~= false,
        Callback = function(v)
            Core.config.advanced[key] = v
            Core.save_config()
        end,
    })
end
advToggle(
    "claimers",
    "Auto Claimers",
    "Claims quests, daily missions, level milestones and the battlepass, and accepts quests, in the lobby."
)
advToggle("codes", "Redeem Codes", "Redeems new game codes when you join the lobby.")
advToggle("votestart", "Vote Start", "Votes to start the match.")
advToggle("autoability", "Auto Ability", "Uses unit abilities automatically.")
advToggle("placeanywhere", "Place Anywhere", "Lets units be placed outside the normal spots.")

return Misc

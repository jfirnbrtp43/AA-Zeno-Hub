-- Macro player (Macro tab) + status overlay. Plays Nousigi-format JSON (docs/macro-format.md).
-- Options live in Core.config.macro (hub.json) so playback resumes after every teleport.
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local HttpService = game:GetService("HttpService")
local UIS = game:GetService("UserInputService")
local LP = game:GetService("Players").LocalPlayer
local env = getgenv()

local cfg = Core.config.macro or {}
Core.config.macro = cfg
local defaults = {
    play = false,
    retries = 10,
    overlay = true,
    ignore_timing = false,
    sell_timing = true,
    first_delay = 0,
    after_losses = 0,
    streak = {},
}
for k, v in defaults do
    if cfg[k] == nil then
        cfg[k] = v
    end
end

local Macro = {}
local TOLERANCE = 3 -- studs (XZ) when matching a step's Pos to a placed unit
local function alive()
    return env.ZenoHub == Hub
end

-- Nousigi step names -> ours (older Zeno recordings use the right-hand names).
local ALIAS = { sell_unit_ingame = "sell_unit", change_priority = "set_target", use_active_attack = "use_ability" }

-- Parse: steps sorted by numeric key (JSON key order is not kept), Time = "<wave> <seconds into wave>".
function Macro.list()
    local names = {}
    for _, f in listfiles(Core.paths.macro) do
        local n = f:match("([^/\\]+)%.json$")
        if n then
            table.insert(names, n)
        end
    end
    table.sort(names)
    return names
end

function Macro.load(name)
    local data = HttpService:JSONDecode(readfile(("%s/%s.json"):format(Core.paths.macro, name)))
    local steps = {}
    for k, s in data do
        local w, t = tostring(s.Time or "0 0"):match("(%S+)%s+(%S+)")
        local nums = s.Pos and tostring(s.Pos):split(",")
        for i, v in nums or {} do
            nums[i] = tonumber(v)
        end
        table.insert(steps, {
            n = tonumber(k),
            type = ALIAS[s.Type] or s.Type,
            unit = s.Unit,
            id = s.UnitId,
            key = s.UnitKey,
            priority = s.Prio or s.Priority,
            value = s.Value,
            upgrade = tonumber(s.Upgrade),
            wave = tonumber(w) or 0,
            time = tonumber(t) or 0,
            cf = nums and #nums == 12 and CFrame.new(table.unpack(nums)) or nil,
        })
    end
    table.sort(steps, function(a, b)
        return a.n < b.n
    end)
    return steps
end

-- Status overlay: Last / Next / Waiting. Draggable, position saved in cfg.overlay_pos.
local overlay = {}
do
    local gui = Instance.new("ScreenGui")
    gui.Name = "ZenoMacroStatus"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 50
    local frame = Instance.new("Frame")
    frame.Size = UDim2.fromOffset(300, 62)
    local p = cfg.overlay_pos
    frame.Position = p and UDim2.fromOffset(p[1], p[2]) or UDim2.new(0.5, -150, 0, 8)
    frame.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
    frame.BackgroundTransparency = 0.25
    frame.BorderSizePixel = 0
    frame.Parent = gui
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 6)
    local pad = Instance.new("UIPadding", frame)
    pad.PaddingLeft, pad.PaddingTop = UDim.new(0, 8), UDim.new(0, 4)
    for i, key in { "last", "next", "wait" } do
        local l = Instance.new("TextLabel")
        l.Size = UDim2.new(1, -8, 0, 18)
        l.Position = UDim2.fromOffset(0, (i - 1) * 18)
        l.BackgroundTransparency = 1
        l.Font = Enum.Font.Code
        l.TextSize = 13
        l.TextXAlignment = Enum.TextXAlignment.Left
        l.TextTruncate = Enum.TextTruncate.AtEnd
        l.TextColor3 = i == 3 and Color3.fromRGB(255, 200, 90) or Color3.fromRGB(230, 230, 230)
        l.Parent = frame
        overlay[key] = l
    end
    local dragging, start, origin
    frame.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, start, origin = true, i.Position, frame.AbsolutePosition
        end
    end)
    table.insert(
        Hub.connections,
        UIS.InputChanged:Connect(function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
                local d = i.Position - start
                frame.Position = UDim2.fromOffset(origin.X + d.X, origin.Y + d.Y)
            end
        end)
    )
    table.insert(
        Hub.connections,
        UIS.InputEnded:Connect(function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
                dragging = false
                cfg.overlay_pos = { frame.Position.X.Offset, frame.Position.Y.Offset }
                Core.save_config()
            end
        end)
    )
    gui.Enabled = false
    gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
    overlay.gui = gui
    table.insert(Hub.connections, {
        Disconnect = function()
            gui:Destroy()
        end,
    })
end

local function status(key, text)
    overlay[key].Text = (key == "wait" and "Waiting: " or key == "last" and "Last: " or "Next: ") .. text
    if key == "wait" and overlay.gui then
        local active = text ~= "idle" and text ~= "stopped" and text ~= "lobby" and text ~= "done"
        overlay._active = active
        overlay.gui.Enabled = cfg.overlay and active
    end
end
status("last", "-")
status("next", "-")
status("wait", Hub.mode == "match" and "idle" or "lobby")

-- UI
local Tabs = Hub.UI and Hub.UI.Tabs
-- LevelData is set a moment after the match loads.
local level
for _ = 1, 30 do
    level = Hub.mode == "match" and Game.loader().LevelData
    if level or Hub.mode ~= "match" then
        break
    end
    task.wait(1)
end
local levelId = level and level.id

-- Stage macros, Nousigi layout: cfg.stage[mode][map name] = macro name.
local Worlds, Maps = Game.data("Worlds"), Game.data("Maps")
local function worldNames(kind)
    local out = {}
    for _, id in Game.worlds(kind) do
        if not Worlds[id]._artifact_stage and not table.find(out, Worlds[id].name) then
            table.insert(out, Worlds[id].name)
        end
    end
    return out
end
local function allMaps()
    local out = {}
    for _, m in Maps do
        if m.name and m.name ~= "" and not table.find(out, m.name) then
            table.insert(out, m.name)
        end
    end
    table.sort(out)
    return out
end
-- Portals: a fixed-level portal (Divine Treasure ...) is keyed by its item name, so two portals on one map get their own
-- macro; rolled portals (most of them, their level id differs per copy) share one macro per map name.
local portalByLevel = {}
for _, d in Game.data("Items") do
    if d.item_group == "Portals" and d.usage and d.usage.level_id and not d._unique_portal and not d.static_portal_copy_to_level_params then
        portalByLevel[d.usage.level_id] = d.name
    end
end
local function portalKeys()
    local out = {}
    for _, name in portalByLevel do
        if not table.find(out, name) then
            table.insert(out, name)
        end
    end
    for _, l in Game.data("Levels") do
        if l._portal_only_level or l.portal_group or l.override_portal then
            local name = Maps[l.map or ""] and Maps[l.map].name or l._location_name
            if name and not table.find(out, name) then
                table.insert(out, name)
            end
        end
    end
    table.sort(out)
    return out
end
local function artifactNames()
    local out = {}
    for _, id in Game.artifact_worlds(true) do
        table.insert(out, Worlds[id].name)
    end
    return out
end
-- shortcut: Infinity Mansion and Daily list every map (no pool data found); narrow if the lists get unwieldy.
local SECTIONS = {
    { mode = "Story", maps = worldNames("story") },
    { mode = "Legend", maps = worldNames("legend") },
    { mode = "Raid", maps = worldNames("raid") },
    { mode = "Artifact", maps = artifactNames() }, -- shortcut: only this week's stage is listed; last week's macro stays saved but hidden
    { mode = "Infinity Mansion", maps = allMaps() },
    { mode = "Challenge", maps = worldNames("story") },
    { mode = "Daily Challenge", maps = allMaps() },
    { mode = "Portal", maps = portalKeys() },
}
cfg.stage = cfg.stage or {}
for _, sec in SECTIONS do
    cfg.stage[sec.mode] = cfg.stage[sec.mode] or {}
end

-- Mode + map of a match (Game.stage); Infinite story stages use the Story section.
local function stageOf(ld)
    local mode, map = Game.stage(ld)
    if mode == "Portal" and portalByLevel[ld.id] then
        map = portalByLevel[ld.id]
    end
    return mode == "Infinite" and "Story" or mode, map
end
Macro.stageOf = stageOf

-- The game's map picture for a mode and map name of the list (src/uikit.lua mapPicture); nil = none known.
local function mapOf(mode, name)
    local other
    for _, w in Worlds do
        if w.name == name and w.map then
            if (w.raid_world == true) == (mode == "Raid") then
                return w.map
            end
            other = w.map
        end
    end
    if other then
        return other
    end
    for id, m in Maps do
        if m.name == name then
            return id
        end
    end
    for id, portal in portalByLevel do
        if portal == name then
            return Game.data("Levels")[id].map
        end
    end
end
-- What the card at the top of the Macro tab says: title, map picture, line, and whether the match has its own macro. nil in the lobby.
function Macro.thisMatch()
    local ld = Hub.mode == "match" and (Game.loader().LevelData or level)
    if not (ld and Macro.resolve) then
        return nil
    end
    local mode, map = stageOf(ld)
    local name = Macro.resolve(ld)
    local own = name ~= nil and cfg.stage[mode] ~= nil and cfg.stage[mode][map] == name
    local verb = cfg.play and " plays" or " would play"
    local line = not name and "No macro for this map" or own and name .. verb or "No macro for this map, so " .. name .. verb
    if name and Macro.held() then
        line = "Lost too often with its macro, Auto Play takes over"
    end
    return ("%s, %s"):format(tostring(mode), tostring(map)), ld.map, line, own
end

-- One-time move of the old per-level-id choices (cfg.maps) into Story / Legend / Raid by world name.
if cfg.maps then
    local Levels = Game.data("Levels")
    for id, name in cfg.maps do
        local mode, map = stageOf(Levels[id])
        if mode and map and cfg.stage[mode] then
            cfg.stage[mode][map] = name
        end
    end
    cfg.maps = nil
    Core.save_config()
end

local options = {}
if Tabs then
    local lib = Hub.UI.Library
    local function set(key)
        return function(v)
            cfg[key] = v
            Core.save_config()
        end
    end
    local function withNone()
        local n = Macro.list()
        table.insert(n, 1, "None")
        return n
    end
    local syncPick, paintList -- the Stage Macros picker and list, defined below
    local function refresh()
        options.file:SetValues(Macro.list())
        if options.assign then
            options.assign:SetValues(withNone())
            syncPick()
            paintList()
        end
    end
    Macro.refreshUI = refresh -- src/studio.lua, after it changed a file or an assignment

    local manage = Tabs.Macro:AddLeftGroupbox("My Macros", "folder")
    -- cfg.file keeps the choice across teleports; it also plays on maps that have no macro assigned below.
    local saved = cfg.file and isfile(("%s/%s.json"):format(Core.paths.macro, cfg.file)) and cfg.file or nil
    options.file = manage:AddDropdown("MacroRecordFile", {
        Text = "Select",
        Tooltip = "Plays on any map with no macro assigned on the right.",
        Values = Macro.list(),
        AllowNull = true,
        Default = saved,
        Callback = function(v)
            cfg.file = v
            Core.save_config()
        end,
    })
    manage:AddInput("MacroNewName", {
        Text = "Create",
        Default = "",
        Placeholder = "name, then Enter",
        Finished = true,
        Callback = function(v)
            local n = (v or ""):gsub('[\\/:*?"<>|]', ""):match("^%s*(.-)%s*$")
            if n == "" then
                return
            end
            if #n > 26 then
                lib:Notify("Name must be 1 to 26 characters")
                return
            end
            local path = ("%s/%s.json"):format(Core.paths.macro, n)
            if isfile(path) then
                lib:Notify(n .. " already exists")
            else
                writefile(path, "{}")
            end
            refresh()
            options.file:SetValue(n)
        end,
    })
    manage:AddButton({ Text = "Refresh list", Quiet = true, Func = refresh })
    manage:AddButton({
        Text = "Delete Selected (double-click)",
        Risky = true,
        DoubleClick = true,
        Func = function()
            local n = options.file.Value
            if not n then
                lib:Notify("Select a macro first")
                return
            end
            delfile(("%s/%s.json"):format(Core.paths.macro, n))
            for _, maps in cfg.stage do
                for map, m in maps do
                    if m == n then
                        maps[map] = nil
                    end
                end
            end
            Core.save_config()
            options.file:SetValue(nil)
            refresh()
            lib:Notify("Deleted " .. n)
        end,
    })

    -- Play and Record are drawn as switches at the top of the tab (src/hubpages.lua); these rows stay for the settings search.
    manage:AddToggle("MacroPlay", {
        Text = "Play Macro",
        Default = cfg.play,
        Callback = function(v)
            set("play")(v)
            if v and Macro.start then
                Macro.start()
            elseif not v and Macro.stop then
                Macro.stop()
            end
        end,
    })
    options.record = manage:AddToggle("MacroRecord", {
        Text = "Record Macro",
        Default = false,
        Callback = function(v)
            if Macro.record then
                Macro.record(v)
            elseif v then
                lib:Notify("Record inside a match")
            end
        end,
    })
    manage:AddLabel("Recording saves into the selected macro and stops at the end of the match.", true)

    local conf = Tabs.Macro:AddLeftGroupbox("Timing", "timer")
    conf:AddToggle(
        "MacroIgnoreTiming",
        {
            Text = "Ignore Macro Timing",
            Tooltip = "Run each step as soon as its wave is reached and it is affordable; recorded wave skips are not sent.",
            Default = cfg.ignore_timing,
            Callback = set("ignore_timing"),
        }
    )
    conf:AddToggle(
        "MacroSellTiming",
        {
            Text = "Keep Sell Timing",
            Tooltip = "Keep the recorded seconds for sell steps even with Ignore Macro Timing on.",
            Default = cfg.sell_timing,
            Callback = set("sell_timing"),
        }
    )
    conf:AddSlider(
        "MacroFirstDelay",
        {
            Text = "First Placement Delay",
            Tooltip = "How long to wait after the match starts before the first step. 0 = off.",
            Default = cfg.first_delay,
            Min = 0,
            Max = 30,
            Rounding = 1,
            Suffix = "s",
            Callback = set("first_delay"),
        }
    )
    conf = Tabs.Macro:AddRightGroupbox("When It Goes Wrong", "life-buoy")
    conf:AddSlider(
        "MacroRetries",
        {
            Text = "Macro Retry Limit",
            Suffix = " tries",
            Tooltip = "Failed tries before a step is skipped. 0 = never skip.",
            Default = cfg.retries,
            Min = 0,
            Max = 100,
            Rounding = 0,
            Callback = set("retries"),
        }
    )
    conf:AddSlider(
        "MacroAfterLosses",
        {
            Text = "Auto Play After Losses",
            Suffix = " losses",
            Tooltip = "After this many lost matches in a row with a stage's macro, Auto Play takes over that stage (Enable Auto Play must be on). 0 = off.",
            Default = cfg.after_losses,
            Min = 0,
            Max = 10,
            Rounding = 0,
            Callback = set("after_losses"),
        }
    )
    conf:AddButton({
        Text = "Reset Loss Streaks",
        Quiet = true,
        Tooltip = "Gives every stage its macro back.",
        Func = function()
            cfg.streak = {}
            Core.save_config()
            lib:Notify("Loss streaks reset")
        end,
    })
    conf = Tabs.Macro:AddRightGroupbox("Screen", "monitor")
    conf:AddToggle("MacroOverlay", {
        Text = "Show Status Bar",
        Default = cfg.overlay,
        Callback = function(v)
            set("overlay")(v)
            overlay.gui.Enabled = v and overlay._active == true
        end,
    })

    -- Stage Macros: one Mode / Map / Macro picker and the list of what is assigned (it was one dropdown per map, 252 widgets).
    -- The data is unchanged: cfg.stage[mode][map name] = macro name.
    local D = Hub.UIKit.draw
    local box = Tabs.Macro:AddRightGroupbox("Stage Macros", "map")
    local modes, secOf = {}, {}
    for _, sec in SECTIONS do
        table.insert(modes, sec.mode)
        secOf[sec.mode] = sec
    end
    local pick = { mode = modes[1], map = secOf[modes[1]].maps[1] }
    local syncing = false
    local function ownMacro() -- the macro assigned to the picked mode and map; "None" when there is none or its file is gone
        local cur = pick.map and cfg.stage[pick.mode][pick.map]
        return cur and table.find(Macro.list(), cur) and cur or "None"
    end
    local edges = {} -- "mode|map" -> the row's border
    function syncPick() -- the Macro dropdown and the marked row follow the picked mode and map
        for key, edge in edges do
            local on = key == pick.mode .. "|" .. tostring(pick.map)
            edge.Color, edge.Thickness = on and D.WHITE or Color3.new(), on and 2 or 1.5
        end
        syncing = true
        options.assign:SetValue(ownMacro())
        syncing = false
    end
    local function pickStage(mode, map) -- from a list row: point the three dropdowns at it
        syncing = true
        pick.mode, pick.map = mode, map
        options.mode:SetValue(mode)
        options.map:SetValues(secOf[mode].maps)
        options.map:SetValue(map)
        syncing = false
        syncPick()
    end
    options.mode = box:AddDropdown("MacroStageMode", {
        Text = "Mode",
        Values = modes,
        Default = pick.mode,
        Callback = function(v)
            if syncing then
                return
            end
            local maps = secOf[v].maps
            pick.mode, pick.map = v, maps[1]
            syncing = true
            options.map:SetValues(maps)
            options.map:SetValue(maps[1])
            syncing = false
            syncPick()
        end,
    })
    options.map = box:AddDropdown("MacroStageMap", {
        Text = "Map",
        Searchable = true,
        Values = secOf[pick.mode].maps,
        Default = pick.map,
        Callback = function(v)
            if syncing then
                return
            end
            pick.map = v
            syncPick()
        end,
    })
    options.assign = box:AddDropdown("MacroStageMacro", {
        Text = "Macro",
        Tooltip = "Plays whenever this mode and map loads. None = no macro for it (Select Macro plays instead).",
        Values = withNone(),
        Default = ownMacro(),
        Callback = function(v)
            if syncing or not pick.map then
                return
            end
            cfg.stage[pick.mode][pick.map] = v ~= "None" and v or nil
            Core.save_config()
            paintList()
        end,
    })

    -- Mode, Map and Macro side by side, the name above each. In the search results a row looks like every other one.
    local trio = D.new("Frame", { Size = UDim2.new(1, 0, 0, 46), BackgroundTransparency = 1, LayoutOrder = box:_order() }, box.Body)
    for i, o in { options.mode, options.map, options.assign } do
        local cell = D.new("Frame", {
            Position = UDim2.new((i - 1) / 3, (i - 1) * 2, 0, 0),
            Size = UDim2.new(1 / 3, -4, 1, 0),
            BackgroundTransparency = 1,
        }, trio)
        D.text(cell, UDim2.fromOffset(2, 0), UDim2.new(1, 0, 0, 14), o.Text, 11, D.DIM)
        local row, button = o.Row, o.Row.SettingButton
        local rowSize, buttonSize, buttonPos = row.Size, button.Size, button.Position
        local function fit()
            local here = row.Parent == cell
            row.Title.Visible = not here
            row.Position, row.Size = UDim2.fromOffset(0, here and 15 or 0), here and UDim2.new(1, 0, 0, 30) or rowSize
            button.Size, button.Position = here and UDim2.new(1, -6, 1, -6) or buttonSize, here and UDim2.new(1, -3, 0.5, 0) or buttonPos
        end
        row:GetPropertyChangedSignal("Parent"):Connect(fit)
        row.Parent = cell
    end

    local list = D.new("ScrollingFrame", {
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ScrollBarThickness = 3,
    })
    D.new("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }, list)
    D.new("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2) }, list)
    function paintList()
        for _, c in list:GetChildren() do
            if c:IsA("GuiObject") then
                c:Destroy()
            end
        end
        table.clear(edges)
        local have, n = {}, 0
        for _, name in Macro.list() do
            have[name] = true
        end
        for _, mode in modes do
            local t, maps = cfg.stage[mode], {}
            for map in t do
                table.insert(maps, map)
            end
            table.sort(maps)
            for _, map in maps do
                n += 1
                local row, edge = D.box(list, UDim2.new(), UDim2.new(1, -9, 0, 46))
                row.LayoutOrder, edges[mode .. "|" .. map] = n, edge
                local art = D.new("Frame", { Size = UDim2.fromScale(0.5, 1), BackgroundTransparency = 1 }, row)
                D.mapPicture(art, 8, { 0.1, 1 })(mapOf(mode, map))
                D.over(D.text(row, UDim2.fromOffset(10, 5), UDim2.new(0.55, -10, 0, 20), map, 14))
                D.over(D.text(row, UDim2.fromOffset(10, 25), UDim2.new(0.55, -10, 0, 16), mode, 11))
                D.text(
                    row,
                    UDim2.fromScale(0.55, 0),
                    UDim2.new(0.45, -46, 1, 0),
                    have[t[map]] and t[map] or "Missing: " .. t[map],
                    13,
                    have[t[map]] and D.WHITE or D.AMBER,
                    Enum.TextXAlignment.Right
                )
                local hit = D.new("TextButton", { Size = UDim2.new(1, -40, 1, 0), BackgroundTransparency = 1, Text = "", ZIndex = 4 }, row)
                hit.MouseButton1Click:Connect(function()
                    pickStage(mode, map)
                end)
                D.button(row, UDim2.new(1, -36, 0.5, -13), UDim2.fromOffset(28, 26), "x", D.GREY, function()
                    cfg.stage[mode][map] = nil
                    Core.save_config()
                    paintList()
                    if pick.mode == mode and pick.map == map then
                        syncPick()
                    end
                end)
            end
        end
        if n == 0 then
            D.text(list, UDim2.new(), UDim2.new(1, 0, 0, 26), "No stage macro yet. Pick a mode, a map and a macro above.", 13, D.DIM)
        end
        local picked = edges[pick.mode .. "|" .. tostring(pick.map)]
        if picked then
            picked.Color, picked.Thickness = D.WHITE, 2
        end
    end
    box:AddUIPassthrough("MacroStageList", { Instance = list, Height = 204 })
    paintList()
    box:AddButton({
        Text = "Clear Macros Of This Mode (double-click)",
        Risky = true,
        DoubleClick = true,
        Func = function()
            for map in cfg.stage[pick.mode] do
                cfg.stage[pick.mode][map] = nil
            end
            Core.save_config()
            syncPick()
            paintList()
        end,
    })
end

if Hub.mode ~= "match" then
    return Macro
end

-- Wave clock: Nousigi times are seconds since the wave started. Loaded mid-wave, the clock starts at load.
local waveVal = workspace:WaitForChild("_wave_num")
local waveStart = os.clock()
table.insert(
    Hub.connections,
    waveVal.Changed:Connect(function()
        waveStart = os.clock()
    end)
)

local defs = Game.data("Units")
local function hotbar()
    local gs = Game.loader().load_client_service(script, "GUIService")
    local col = gs.session.collection.collection_profile_data
    local byName = {}
    for _, uuid in col.equipped_units do
        local u = col.owned_units[uuid]
        local d = u and defs[u.unit_id]
        if d then
            byName[d.name] = { uuid = uuid, id = u.unit_id, def = d }
            byName[u.unit_id] = byName[d.name]
        end
    end
    return byName
end

local function unitAt(cf, tol, id)
    local best, bestD
    for _, u in workspace._UNITS:GetChildren() do
        local s = u:FindFirstChild("_stats")
        if s and s:FindFirstChild("player") and s.player.Value == LP and (not id or s.id.Value == id) then
            local p = u:GetPivot().Position
            local d = Vector2.new(p.X - cf.X, p.Z - cf.Z).Magnitude
            if d <= (tol or TOLERANCE) and (not bestD or d < bestD) then
                best, bestD = u, d
            end
        end
    end
    return best
end

local function describe(s)
    if not s then
        return "done"
    end
    return ("#%d %s%s (w%d %.0fs)"):format(s.n, s.type, s.unit and (" " .. s.unit) or "", s.wave, s.time)
end

-- One attempt. Returns "ok", "skip" (cannot ever succeed) or "fail"; waits for money itself.
local actions = {}
local function waitMoney(cost, run)
    while run.live() do
        local money = LP._stats.resource.Value
        if money >= cost then
            return true
        end
        status("wait", ("money %d / %d"):format(money, cost))
        task.wait(0.25)
    end
end
-- The unit a step acts on: the model its UnitKey's spawn step placed, else ours nearest Pos (same id if known).
local function target(s, run)
    local u = s.key and run.keys[s.key]
    if u and u.Parent == workspace._UNITS then
        return u
    end
    return s.cf and unitAt(s.cf, nil, s.id)
end
function actions.spawn_unit(s, run)
    local h = run.hotbar[s.id or ""] or run.hotbar[s.unit or ""]
    if not h then
        return "skip", "unit not on hotbar"
    end
    if not s.cf then
        return "skip", "no Pos"
    end
    -- Already standing there (hub reloaded or started mid-match): take it over instead of placing again.
    local here = unitAt(s.cf, 1.5, h.id)
    if here and not table.find(run.taken, here) then
        table.insert(run.taken, here)
        if s.key then
            run.keys[s.key] = here
        end
        return "ok"
    end
    if not waitMoney(h.def.cost * Game.spawnScale(), run) then
        return "fail"
    end
    if Game.invoke("spawn_unit", h.uuid, s.cf) ~= true then
        return "fail"
    end
    if s.key then
        for _ = 1, 10 do
            local u = unitAt(s.cf, 0.5, h.id)
            if u then
                run.keys[s.key] = u
                table.insert(run.taken, u)
                break
            end
            task.wait(0.1)
        end
    end
    return "ok"
end
function actions.upgrade_unit_ingame(s, run)
    local u = target(s, run)
    if not u then
        return "fail", "no unit at Pos"
    end
    local st = u._stats
    if s.upgrade and st.upgrade.Value >= s.upgrade then
        return "ok"
    end -- already at the recorded level
    if st.upgrade.Value >= st.max_upgrade.Value then
        return "skip", "already max"
    end
    local up = defs[st.id.Value] and defs[st.id.Value].upgrade
    local nextUp = up and up[st.upgrade.Value + 1]
    if nextUp and not waitMoney(nextUp.cost * Game.upgradeScale(u), run) then
        return "fail"
    end
    return Game.invoke("upgrade_unit_ingame", u) == true and "ok" or "fail"
end
function actions.sell_unit(s, run)
    local u = target(s, run)
    if not u then
        return "fail", "no unit at Pos"
    end
    local d = defs[u._stats.id.Value]
    if d and d.unsellable then
        return "skip", "unsellable"
    end
    return Game.invoke("sell_unit_ingame", u) == true and "ok" or "fail"
end
function actions.set_target(s, run)
    local u = target(s, run)
    if not u then
        return "fail", "no unit at Pos"
    end
    if not s.priority then
        return "skip", "no Priority"
    end
    Game.invoke("change_priority", u, s.priority)
    return u._stats.priority.Value == s.priority and "ok" or "fail"
end
function actions.use_ability(s, run)
    local u = target(s, run)
    if not u then
        return "fail", "no unit at Pos"
    end
    if Hub.Abilities and Hub.Abilities.handles(u) then
        return "ok"
    end -- Smart Auto Ability casts this unit
    -- Like money, a cooldown is a wait, not a failure. last_active_cast is on the tick() clock (verified).
    local st = u._stats
    local last, cd = st:FindFirstChild("last_active_cast"), st:FindFirstChild("active_attack_cooldown")
    while last and cd and run.live() and u.Parent == workspace._UNITS and tick() < last.Value + cd.Value do
        status("wait", ("ability cooldown %.0fs"):format(last.Value + cd.Value - tick()))
        task.wait(0.25)
    end
    return Game.invoke("use_active_attack", u) == true and "ok" or "fail"
end
-- Our extension: the auto loop in Macro.start casts for units whose toggle is on (setting the attribute does not).
function actions.toggle_auto_ability(s, run)
    local u = target(s, run)
    if not u then
        return "fail", "no unit at Pos"
    end
    if Hub.Abilities and Hub.Abilities.handles(u) then
        return "ok"
    end -- Smart Auto Ability casts this unit
    run.auto[u] = s.value == true or nil
    return "ok"
end
function actions.vote_wave_skip()
    Game.invoke("vote_wave_skip")
    return "ok"
end

local runId = 0
function Macro.stop()
    runId += 1
    status("wait", "stopped")
end

-- Switch to Auto Play after X losses (CartiHub parity, 2026-12-03): a stage's macro that lost X matches in a row steps aside and Auto Play places the
-- units instead (only when Enable Auto Play is on). The streak counts the macro's own matches (a win resets it); Auto Play matches leave it alone, so the
-- stage stays on Auto Play until the streak is reset (Macro tab button) or the setting is changed.
local function streakKey()
    local m, p = stageOf(level)
    return tostring(m) .. "|" .. tostring(p)
end
function Macro.held()
    if not (level and (cfg.after_losses or 0) > 0) then
        return false
    end
    local ap = Core.config.autoplay
    return (ap and ap.enable) and (cfg.streak[streakKey()] or 0) >= cfg.after_losses or false
end
local macroRan = false
table.insert(Hub.connections, {
    Disconnect = Core.on("run_finished", function(rec)
        if not macroRan then
            return
        end
        macroRan = false
        local k = streakKey()
        if Game.endless(rec) then
            return
        end -- Infinite always ends as a loss and shares the Story macro
        cfg.streak[k] = rec.victory and 0 or (cfg.streak[k] or 0) + 1
        Core.save_config()
        Core.log("macro streak", k, cfg.streak[k], "losses in a row")
    end),
})

-- A macro counts only when it reads and has a step: a new, empty one owned every stage and nothing was placed.
local checked = {} -- name -> { at = os.clock(), ok }: Auto Play asks several times a second
local function exists(name)
    if not (name and isfile(("%s/%s.json"):format(Core.paths.macro, name))) then
        return nil
    end
    local c = checked[name]
    if not c or os.clock() - c.at > 5 then
        local ok, steps = pcall(Macro.load, name)
        c = { at = os.clock(), ok = ok and #steps > 0 }
        checked[name] = c
    end
    return c.ok and name or nil
end
-- The macro for a stage: its own, else Select Macro; nil when the file is gone or has no steps. The hub's own farms (Hunt, Stadium, Takedown) only take one assigned to them.
function Macro.resolve(ld)
    local mode, map = stageOf(ld)
    local own = exists(mode and cfg.stage[mode] and cfg.stage[mode][map])
    if own then
        return own
    end
    for _, m in { "Summer", "Stadium", "Takedown" } do
        if Hub[m] and Hub[m].piloting and Hub[m].piloting() then
            return nil
        end
    end
    return exists(cfg.file)
end
function Macro.start()
    level = Game.loader().LevelData or level -- Next Story and tower floors restart in place with another level
    local mode, map = stageOf(level)
    table.clear(checked) -- the file may have been changed a moment ago
    local name = Macro.resolve(level)
    if not name then
        status("wait", ("no macro for %s, %s"):format(tostring(mode), tostring(map)))
        return
    end
    if Macro.held() then
        status("wait", ("%d losses in a row: Auto Play"):format(cfg.streak[streakKey()]))
        Core.log("macro held:", streakKey(), cfg.streak[streakKey()], "losses, Auto Play takes over")
        return
    end
    macroRan = true
    runId += 1
    local myId = runId
    local run = {
        keys = {},
        dead = {},
        auto = {},
        taken = {},
        live = function()
            return alive() and cfg.play and runId == myId
        end,
    }
    task.spawn(function()
        local ok, steps = pcall(Macro.load, name)
        if not ok then
            Core.log("ERROR macro load", name, steps)
            status("wait", "cannot read " .. name)
            return
        end
        -- The GUIService session appears a few seconds after the match loads.
        local hok, hb
        for _ = 1, 30 do
            hok, hb = pcall(hotbar)
            if hok or not run.live() then
                break
            end
            status("wait", "hotbar")
            task.wait(1)
        end
        if not hok then
            Core.log("ERROR macro hotbar", hb)
            status("wait", "hotbar unreadable")
            return
        end
        run.hotbar = hb
        Core.log("macro start", name, #steps, "steps", mode, map)
        task.spawn(function()
            while run.live() do
                for u in run.auto do
                    local st = u.Parent == workspace._UNITS and u._stats
                    local last, cd = st and st:FindFirstChild("last_active_cast"), st and st:FindFirstChild("active_attack_cooldown")
                    if not st then
                        run.auto[u] = nil
                    elseif last and cd and tick() >= last.Value + cd.Value then
                        pcall(Game.invoke, "use_active_attack", u)
                    end
                end
                task.wait(0.5)
            end
        end)
        -- First Placement Delay: seconds after the match has started before the first step runs (a hub slower than the others still places in time).
        if cfg.first_delay > 0 then
            local data = workspace:FindFirstChild("_DATA")
            local started = data and data:FindFirstChild("GameStarted")
            while run.live() and started and not started.Value do
                status("wait", "match start")
                task.wait(0.5)
            end
            local t0 = os.clock()
            while run.live() and os.clock() - t0 < cfg.first_delay do
                status("wait", ("first placement in %.0fs"):format(cfg.first_delay - (os.clock() - t0)))
                task.wait(0.25)
            end
        end
        local i = 1
        while run.live() and i <= #steps do
            local s = steps[i]
            status("next", describe(s))
            local wave = waveVal.Value
            local timed = not cfg.ignore_timing or (s.type == "sell_unit" and cfg.sell_timing)
            if cfg.ignore_timing and s.type == "vote_wave_skip" then
                -- Nousigi does not replay recorded wave skips with timing ignored.
                i += 1
                continue
            end
            if wave < s.wave or (timed and wave == s.wave and os.clock() - waveStart < s.time) then
                status(
                    "wait",
                    timed and ("wave %d %.0fs -> %d %.0fs"):format(wave, os.clock() - waveStart, s.wave, s.time)
                        or ("wave %d -> %d"):format(wave, s.wave)
                )
                task.wait(0.2)
                continue
            end
            local fn = actions[s.type]
            local res, why, tries = nil, nil, 0
            if not fn then
                res, why = "skip", "unknown type"
            end
            if s.type ~= "spawn_unit" and s.key and run.dead[s.key] then
                res, why = "skip", "its spawn step was skipped"
            end
            while not res and run.live() do
                local pok, r, w = pcall(fn, s, run)
                if not pok then
                    r, w = "fail", r
                end
                if r ~= "fail" then
                    res, why = r, w
                    break
                end
                tries += 1
                local limit = cfg.retries == 0 and math.huge or cfg.retries
                if tries >= limit then
                    res, why = "skip", ("failed %d times%s"):format(tries, w and (": " .. tostring(w)) or "")
                    break
                end
                status("wait", ("retry %d%s"):format(tries, w and (" (" .. tostring(w) .. ")") or ""))
                task.wait(1)
            end
            if not res then
                break
            end
            if res == "skip" then
                Core.log("macro skip", describe(s), why)
                if s.type == "spawn_unit" and s.key then
                    run.dead[s.key] = true
                end
            end
            status("last", describe(s) .. (res == "skip" and " SKIPPED" or ""))
            i += 1
            task.wait(0.2) -- Nousigi's minimum gap between steps
        end
        if run.live() then
            status("next", "done")
            status("wait", "-")
            Core.log("macro finished", name)
        end
    end)
end

-- Recorder: hooks the game's own InvokeServer calls (checkcaller() is false for them), so only the
-- player's clicks are recorded, not the hub's auto wave skip or playback. Each step is saved as it lands.
local recording -- { name, steps, keys = {[model] = "p<n>"}, n, t0, hotbar, conns }
local function save()
    local out = {}
    for i, s in recording.steps do
        out[tostring(i)] = s
    end
    writefile(("%s/%s.json"):format(Core.paths.macro, recording.name), HttpService:JSONEncode(out))
    checked[recording.name] = nil
    if Macro.saved then
        Macro.saved(recording.name)
    end -- src/studio.lua: its step count is stale
end
-- `at` is the moment of the click (taken before the handler waits for confirmation).
local function now()
    return { time = ("%d %s"):format(waveVal.Value, tostring(os.clock() - waveStart)), elapsed = os.clock() - recording.t0 }
end
local function addStep(s, at)
    if not recording then
        return
    end
    at = at or now()
    s.Time, s.Elapsed, s.Clock = at.time, at.elapsed, "Wave"
    table.insert(recording.steps, s)
    pcall(save)
    status("last", ("rec #%d %s%s"):format(#recording.steps, s.Type, s.Unit and (" " .. s.Unit) or ""))
end
local function mine(u)
    return typeof(u) == "Instance" and u:FindFirstChild("_stats") and u._stats:FindFirstChild("player") and u._stats.player.Value == LP
end

-- Nousigi step for a placed unit. UnitKey = p1, p2 ... in the order units are first seen by this recording.
local unitStep
local function keyOf(u)
    local k = recording.keys[u]
    if k then
        return k
    end
    recording.n += 1
    k = "p" .. recording.n
    recording.keys[u] = k
    -- In-game auto ability: one toggle step instead of every automatic cast (attribute set by the game's panel).
    table.insert(
        recording.conns,
        u:GetAttributeChangedSignal("_auto_active"):Connect(function()
            if recording and u.Parent == workspace._UNITS then
                addStep(unitStep(u, "toggle_auto_ability", { Value = u:GetAttribute("_auto_active") == true }))
            end
        end)
    )
    return k
end
function unitStep(u, type, extra)
    local id = u._stats.id.Value
    local s = { Type = type, Unit = defs[id] and defs[id].name or id, UnitId = id, UnitKey = keyOf(u), Pos = tostring(u:GetPivot()) }
    for k, v in extra or {} do
        s[k] = v
    end
    return s
end

-- Each handler gets the call args and confirms the action took effect before recording it.
local recorders = {}
function recorders.spawn_unit(at, uuid, cf)
    if typeof(cf) ~= "CFrame" then
        return
    end
    for _ = 1, 20 do
        task.wait(0.1)
        local u = unitAt(cf, 0.5)
        local up = u and u._stats:FindFirstChild("upgrade") -- replicates a moment after the unit
        if up and up.Value == 0 and not recording.keys[u] then
            return addStep(unitStep(u, "spawn_unit", { Pos = tostring(cf) }), at)
        end
    end
end
function recorders.upgrade_unit_ingame(at, u)
    if not mine(u) then
        return
    end
    local before = u._stats.upgrade.Value
    for _ = 1, 20 do
        task.wait(0.1)
        local lvl = u._stats.upgrade.Value
        -- Spam clicks: pending handlers share level changes; one step per level gained, each level once. A handler whose level was already recorded waits for its own.
        local from = math.max(recording.levels[u] or before, before)
        if lvl > from then
            recording.levels[u] = lvl
            for l = from + 1, lvl do
                addStep(unitStep(u, "upgrade_unit_ingame", { Upgrade = l }), at)
            end
            return
        end
    end
end
function recorders.sell_unit_ingame(at, u)
    if not mine(u) then
        return
    end
    local step = unitStep(u, "sell_unit_ingame")
    for _ = 1, 20 do
        task.wait(0.1)
        if u.Parent ~= workspace._UNITS then
            return addStep(step, at)
        end
    end
end
function recorders.change_priority(at, u, priority)
    if not mine(u) then
        return
    end
    task.wait(0.5)
    if u._stats.priority.Value == priority then
        addStep(unitStep(u, "change_priority", { Prio = priority }), at)
    end
end
function recorders.use_active_attack(at, u)
    if not mine(u) or u:GetAttribute("_auto_active") then
        return
    end -- automatic casts come from the toggle step
    local st = u._stats
    local last = st:FindFirstChild("last_active_cast")
    local before = last and last.Value
    for _ = 1, 10 do
        task.wait(0.1)
        -- Only casts that happened (a click on cooldown does nothing).
        if not last or last.Value ~= before then
            local aid = st:FindFirstChild("active_attack")
            return addStep(unitStep(u, "use_active_attack", { ActiveId = aid and aid.Value or nil }), at)
        end
    end
end
function recorders.vote_wave_skip(at)
    addStep({ Type = "vote_wave_skip" }, at)
end

local c2s = game:GetService("ReplicatedStorage"):WaitForChild("endpoints"):WaitForChild("client_to_server")
local watched = {}
for name in recorders do
    watched[c2s:WaitForChild(name, 10) or name] = name
end

-- The current hub's handler; the hook below calls it and outlives reloads.
env.ZenoRecordHandler = function(self, ...)
    if not (recording and alive() and watched[self]) then
        return
    end
    local fn, args, at = recorders[watched[self]], table.pack(...), now()
    task.spawn(function()
        -- The hook runs on the game's thread (identity 2), which cannot touch some instances; raise it.
        setthreadidentity(8)
        local ok, err = pcall(fn, at, table.unpack(args, 1, args.n))
        if not ok then
            Core.log("ERROR macro record", watched[self], err)
        end
    end)
end
-- Installed once per server, on the first Record. Installed at match load (before the game's client
-- starts) a plain Lua hook broke the game's own InvokeServer returns, so it is a cclosure and lazy.
local function installHook()
    if env.ZenoRecordHook then
        return
    end
    env.ZenoRecordHook = true
    local old
    old = hookmetamethod(
        game,
        "__namecall",
        newcclosure(function(self, ...)
            if not checkcaller() and getnamecallmethod() == "InvokeServer" and env.ZenoRecordHandler then
                pcall(env.ZenoRecordHandler, self, ...)
            end
            return old(self, ...)
        end)
    )
end

function Macro.record(on)
    if not on then
        if recording then
            pcall(save)
            for _, c in recording.conns do
                c:Disconnect()
            end
            Core.log("macro recorded", recording.name, #recording.steps, "steps")
            status("wait", ("recorded %d steps into %s"):format(#recording.steps, recording.name))
            recording = nil
        end
        return
    end
    local name = options.file and options.file.Value
    local lib = Hub.UI.Library
    if not name then
        lib:Notify("Pick or create a macro first")
        options.record:SetValue(false)
        return
    end
    -- Overwrite warning: a non-empty file needs a second toggle within 10 s.
    local ok, steps = pcall(Macro.load, name)
    if ok and #steps > 0 and Macro.confirm ~= name then
        Macro.confirm = name
        task.delay(10, function()
            if Macro.confirm == name then
                Macro.confirm = nil
            end
        end)
        lib:Notify(("%s has %d steps. Toggle Record again within 10 s to overwrite."):format(name, #steps), 8)
        options.record:SetValue(false)
        return
    end
    Macro.confirm = nil
    local hok, hb = pcall(hotbar)
    if not hok then
        lib:Notify("Cannot read the hotbar")
        options.record:SetValue(false)
        return
    end
    installHook()
    recording = { name = name, steps = {}, keys = {}, levels = {}, n = 0, t0 = os.clock(), hotbar = hb, conns = {} }
    pcall(save)
    local placed = 0
    for _, u in workspace._UNITS:GetChildren() do
        if mine(u) then
            placed += 1
        end
    end
    if placed > 0 then
        lib:Notify(("%d units were placed before recording: their steps replay by position only."):format(placed), 8)
    end
    Core.log("macro record start", name, levelId)
    status("wait", "recording into " .. name)
end

-- Stop at match end; start once the hub is loaded in a match with a macro set for this map.
table.insert(
    Hub.connections,
    game:GetService("ReplicatedStorage")
        :WaitForChild("endpoints")
        :WaitForChild("server_to_client")
        :WaitForChild("game_finished").OnClientEvent
        :Connect(function()
            Macro.stop()
            if recording then
                Macro.record(false)
                if options.record then
                    options.record:SetValue(false)
                end
            end
        end)
)
table.insert(Hub.connections, {
    Disconnect = function()
        Macro.record(false)
    end,
}) -- a reloaded hub must not write its old steps over a new recording
-- Which macro plays depends on the hub's own farms, and those modules load after this one.
task.spawn(function()
    while alive() and not Hub.booted do
        task.wait(0.1)
    end
    if alive() and cfg.play and runId == 0 then
        Macro.start()
    end -- runId: started or stopped in the meantime
end)
-- Seamless replay (Summer 2026) restarts the match in place: play the macro again.
table.insert(
    Hub.connections,
    { Disconnect = Core.on("match_restarted", function()
        if cfg.play then
            Macro.start()
        end
    end) }
)

return Macro

-- The Lobby tab (every job on the left, one of them on the right) and the pages of the Game tab (Match / Modifiers / Performance).
-- Layouts Lobby C and Game A, picked by the user from mockups (2027-01-01, docs/features/tab-redesign.md). The settings are the real ones of
-- src/lobby.lua, match.lua and gameplay.lua. Rows drawn another way wait in a hidden frame, where the settings search still finds them.
local Hub = ...
local Core = Hub.Core
local Tabs = Hub.UI and Hub.UI.Tabs
local D = Hub.UIKit and Hub.UIKit.draw
if not (Tabs and D) then
    return {}
end
local lib = Hub.UI.Library
local Options = lib.Options
local at = UDim2.fromOffset
local CENTER, RIGHT = Enum.TextXAlignment.Center, Enum.TextXAlignment.Right

local function clear(parent, pos, size)
    return D.new("Frame", { Position = pos, Size = size, BackgroundTransparency = 1, BorderSizePixel = 0 }, parent)
end
local function park(tab)
    local f = D.new("Frame", { Name = "Parked", Visible = false, BackgroundTransparency = 1 }, tab.Frame)
    return function(...)
        for _, id in { ... } do
            if Options[id] then
                Options[id].Row.Parent = f
            end
        end
    end
end
local function switch(parent, pos, id, after)
    local o = Options[id]
    return D.switch(parent, pos, function()
        return o.Value
    end, function(v)
        o:SetValue(v)
        if after then
            task.defer(after)
        end
    end, nil, D.GREY)
end
local function searchBox(parent, pos, size, hint, fn)
    local b = D.new("TextBox", {
        Position = pos,
        Size = size,
        BackgroundColor3 = D.ROW,
        TextColor3 = D.WHITE,
        FontFace = lib.Scheme.Font,
        TextSize = 13,
        PlaceholderText = hint,
        PlaceholderColor3 = D.DIM,
        Text = "",
        TextXAlignment = Enum.TextXAlignment.Left,
        ClearTextOnFocus = false,
        BorderSizePixel = 0,
    }, parent)
    D.new("UIPadding", { PaddingLeft = UDim.new(0, 10) }, b)
    D.round(b, 7)
    b:GetPropertyChangedSignal("Text"):Connect(function()
        fn(b.Text:lower())
    end)
    return b
end
-- draw() now, whenever the tab is opened, and every two seconds while it is open (the same settings can change in the search or the Plan tab)
local function keepDrawn(name, tab, draw)
    local last
    local function refresh()
        if not (tab.Frame.Visible and lib:IsShown()) then
            return
        end
        local ok, err = pcall(draw)
        if not ok and err ~= last then
            last = err -- once, not every two seconds
            Core.log("ERROR", name, "tab", err)
        end
    end
    tab.Frame:GetPropertyChangedSignal("Visible"):Connect(refresh)
    lib.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(refresh)
    task.spawn(function()
        while not lib.Unloaded do
            refresh()
            task.wait(2)
        end
    end)
    return refresh
end
local function guard(name, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if not ok then
        Core.log("ERROR", name, "pages", err)
    end
end

-- A multi dropdown's value with `old` taken out and `new` put in (either may be nil).
local function swapped(value, old, new)
    local v = table.clone(value)
    if old then
        v[old] = nil
    end
    if new then
        v[new] = true
    end
    return v
end
-- What is ticked, in the order of the dropdown's list.
local function ticked(dd)
    local out = {}
    for _, label in dd.Values do
        if dd.Value[label] then
            table.insert(out, label)
        end
    end
    return out
end

-- ---- Lobby ----
guard("Lobby", function()
    local T = Tabs.Lobby
    local idOf = Hub.Lobby.idOf
    local LEFT, COL = T.Sides[1], T.Sides[2]
    local LISTW, PITCH = 234, 60
    LEFT.Visible = false
    COL.Position, COL.Size = at(LISTW + 4, 0), UDim2.new(1, -LISTW - 4, 1, 0)
    D.new("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2) }, COL)
    local toPark = park(T)
    local JOBS = {
        { name = "Special Banner", box = "Auto Summoner - Special", switch = "LobbySpecial", units = "LobbySpecialUnits", note = "Summons with gems while a unit you picked is featured." },
        { name = "Legacy Banner", box = "Auto Summoner - Legacy", switch = "LobbyLegacy", units = "LobbyLegacyUnits", note = "Summons with Legacy Gems while a unit you picked is featured." },
        { name = "Event Banner", box = "Auto Summoner - Event", switch = "LobbyEvent", note = "Spends the banner's event currency." },
        { name = "Gold Shop", box = "Shop", switch = "LobbyShop", items = "LobbyShopItems", empty = true, note = "Buys what you tick, once per shop rotation." },
        { name = "Gambler's Shop", box = "Gambler's Shop", switch = "LobbyGambler", items = "LobbyGamblerItems", empty = true, note = "Buys what you tick, once per shop rotation." },
        { name = "Open Stars", box = "Inventory", switch = "LobbyStars", items = "LobbyStarItems", note = "Opens the stars you tick." },
        { name = "Summon Rules", box = "Auto Summon Banner", note = "For every summon: what to sell and keep." },
    }
    local selected, refresh = JOBS[1], nil
    for _, j in JOBS do
        if j.switch and Options[j.switch].Value then
            selected = j
            break
        end
    end
    -- How much of a job is set up: text, and whether something is missing.
    local function setup(j)
        if j.units or j.items then
            local n = #ticked(Options[j.units or j.items])
            local what = j.units and "unit" or j.name == "Open Stars" and "type" or "item"
            return n == 0 and "NOT SET" or ("%d %s%s"):format(n, what, n == 1 and "" or "s"), n == 0
        elseif j.name == "Event Banner" then
            local b = Options.LobbyEventBanner.Value
            return b or "NOT SET", b == nil
        end
        return "Sell, keep gems", false
    end

    local function unitRow(j, parent) -- the picked units as pictures; a click opens the picture grid
        local dd = Options[j.units]
        local f = clear(parent, at(0, 0), UDim2.new(1, -8, 0, 128))
        f.LayoutOrder = -1
        local shown, cells = {}, {}
        local SHOWN = 12
        for i = 1, SHOWN do
            local pos = UDim2.new(((i - 1) % 6) / 6, 2, 0, math.floor((i - 1) / 6) * 64 + 2)
            cells[i] = D.cell(f, pos, 58, function()
                local old = shown[i]
                local ids, labelOf, place = {}, {}, {}
                for _, label in dd.Values do
                    local id = idOf(j.units, label)
                    if id then
                        table.insert(ids, id)
                        labelOf[id] = label
                    end
                end
                for k, label in ticked(dd) do
                    place[idOf(j.units, label) or ""] = k
                end
                D.pickUnit({
                    title = j.name,
                    note = "Pick a unit to summon for.",
                    ids = ids,
                    owned = D.copies(),
                    place = function(id)
                        return place[id]
                    end,
                    done = function(id)
                        dd:SetValue(swapped(dd.Value, old, id and labelOf[id]))
                        T:Show()
                        refresh()
                    end,
                })
            end)
        end
        return f, function()
            local owned = D.copies()
            shown = ticked(dd)
            for i, set in cells do
                local id = shown[i] and idOf(j.units, shown[i])
                set(id, #shown == 0 and i == 1 and D.AMBER or nil, id and owned[id])
            end
        end
    end
    local function itemTiles(j, parent)
        local dd = Options[j.items]
        local f = clear(parent, at(0, 0), UDim2.new(1, -8, 0, 0))
        f.AutomaticSize, f.LayoutOrder = Enum.AutomaticSize.Y, 50
        D.new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, f)
        local made, find = {}, ""
        searchBox(f, at(0, 0), UDim2.new(1, 0, 0, 28), "Search items", function(s)
            find = s
            for label, t in made do
                t.frame.Visible = label:lower():find(find, 1, true) ~= nil
            end
        end).LayoutOrder = 1
        local grid = clear(f, at(0, 0), UDim2.new(1, 0, 0, 0))
        grid.AutomaticSize, grid.LayoutOrder = Enum.AutomaticSize.Y, 2
        D.new("UIGridLayout", {
            CellSize = UDim2.new(0.25, -6, 0, 98),
            CellPadding = at(6, 6),
            SortOrder = Enum.SortOrder.LayoutOrder,
        }, grid)
        return f, function()
            for i, label in dd.Values do
                local t, on = made[label], dd.Value[label] == true
                if not t then
                    t = {}
                    t.frame, t.edge = D.box(grid, at(0, 0), at(0, 0))
                    t.frame.LayoutOrder = i
                    t.frame.Visible = label:lower():find(find, 1, true) ~= nil
                    t.art = clear(t.frame, UDim2.new(0.5, -31, 0, 6), at(62, 62))
                    t.name = D.text(t.frame, at(3, 74), UDim2.new(1, -6, 0, 18), label, 11, nil, CENTER)
                    t.on = D.box(t.frame, UDim2.new(1, -33, 0, 4), at(29, 18), D.GREEN, nil, 6)
                    t.on.ZIndex = 6
                    D.text(t.on, at(0, 0), UDim2.fromScale(1, 1), "ON", 11, nil, CENTER).ZIndex = 7
                    local hit = D.new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", ZIndex = 10 }, t.frame)
                    hit.MouseButton1Click:Connect(function()
                        local was = dd.Value[label]
                        dd:SetValue(swapped(dd.Value, was and label, not was and label or nil))
                        refresh()
                    end)
                    made[label] = t
                end
                if not t.picture then
                    t.picture = D.itemPicture(t.art, idOf(j.items, label))
                end
                t.on.Visible = on
                t.edge.Color, t.edge.Thickness = on and D.GREEN or Color3.new(), on and 2 or 1.5
                t.name.TextColor3 = on and D.WHITE or D.DIM
            end
        end
    end

    local function select(j)
        selected = j
        COL.CanvasPosition = Vector2.zero
        refresh()
    end
    for i, j in JOBS do
        j.row, j.edge = D.box(T.Frame, at(2, 2 + (i - 1) * PITCH), at(LISTW - 8, PITCH - 7), D.ROW, nil, 9)
        D.text(j.row, at(12, 8), UDim2.new(1, -74, 0, 20), j.name, 15)
        j.state = D.text(j.row, at(12, 28), UDim2.new(1, -74, 0, 16), "", 11, D.DIM)
        local hit = D.new("TextButton", { Size = UDim2.new(1, j.switch and -60 or 0, 1, 0), BackgroundTransparency = 1, Text = "", ZIndex = 4 }, j.row)
        hit.MouseButton1Click:Connect(function()
            select(j)
        end)
        local function changed()
            refresh()
        end
        if j.switch then
            j.drawRow = switch(j.row, UDim2.new(1, -56, 0.5, -12), j.switch, changed)
        end

        j.head = D.box(COL, at(0, 0), UDim2.new(1, -8, 0, 62), D.DARK, D.PURPLE, 10)
        j.head.LayoutOrder = -2
        D.text(j.head, at(14, 8), UDim2.new(1, -84, 0, 26), j.name, 21)
        D.text(j.head, at(14, 36), UDim2.new(1, -28, 0, 16), j.note, 12, D.DIM)
        if j.switch then
            j.drawHead = switch(j.head, UDim2.new(1, -62, 0, 9), j.switch, changed)
            toPark(j.switch)
        end
        if j.items then
            toPark(j.items)
            j.body, j.drawBody = itemTiles(j, COL)
        elseif j.units then
            j.body, j.drawBody = unitRow(j, COL)
        end
        local box = T.Groupboxes[j.box]
        local title = box.BoxHolder:FindFirstChildWhichIsA("TextButton")
        if title then
            title.Visible = false
        end
        j.holder = box.BoxHolder
    end
    local note = D.text(T.Frame, at(10, 4 + #JOBS * PITCH), at(LISTW - 20, 32), "In a match: saved, runs when you are in the lobby.", 11, D.DIM)
    note.TextWrapped = true
    refresh = keepDrawn("Lobby", T, function()
        for _, j in JOBS do
            local open, on = j == selected, j.switch and Options[j.switch].Value
            local text, missing = setup(j)
            j.state.Text, j.state.TextColor3 = text, missing and D.AMBER or D.DIM
            j.edge.Color = open and D.WHITE or on and (missing and D.AMBER or D.GREEN) or Color3.new()
            j.edge.Thickness = open and 2 or 1.5
            j.head.Visible = open
            j.holder.Visible = open and not j.empty -- not SetVisible: that also hides its settings from the search
            if j.body then
                j.body.Visible = open
            end
            if j.drawRow then
                j.drawRow()
                j.drawHead()
            end
            if open and j.drawBody then
                j.drawBody()
            end
        end
    end)
end)

-- ---- Game ----
-- - value +  for a slider setting; the value can be typed.
local function stepper(parent, pos, id)
    local o = Options[id]
    local f = clear(parent, pos, at(114, 24))
    local value = D.new("TextBox", {
        Position = at(24, 0),
        Size = at(66, 24),
        BackgroundTransparency = 1,
        TextColor3 = D.WHITE,
        FontFace = lib.Scheme.Font,
        TextSize = 13,
        Text = "",
        ClearTextOnFocus = true,
    }, f)
    local function draw()
        if not value:IsFocused() then
            value.Text = o.Words and o.Words[o.Value] or tostring(o.Value) .. (id == "LoseHp" and "%" or id == "AutoFinishDelay" and " s" or "")
        end
    end
    for _, s in { { "-", 0, -1 }, { "+", 90, 1 } } do
        D.button(f, at(s[2], 0), at(24, 24), s[1], D.GREY, function()
            o:SetValue(o.Value + s[3])
            draw()
        end)
    end
    value.FocusLost:Connect(function()
        local n = tonumber((value.Text:gsub("[^%d%.]", "")))
        if n then
            o:SetValue(n)
        end
        draw()
    end)
    return draw
end
-- A dropdown's row without its name, filling `cell`; whole again while the settings search borrows it.
local function bareDropdown(id, cell)
    local row = Options[id].Row
    local button = row.SettingButton
    local size, pos, edge, back = button.Size, button.Position, row:FindFirstChildWhichIsA("UIStroke"), row.BackgroundTransparency
    local function fit()
        local here = row.Parent == cell
        row.Title.Visible, row.BackgroundTransparency = not here, here and 1 or back
        if edge then
            edge.Enabled = not here
        end
        button.Size, button.Position = here and UDim2.new(1, -4, 1, -8) or size, here and UDim2.new(1, -2, 0.5, 0) or pos
    end
    row:GetPropertyChangedSignal("Parent"):Connect(fit)
    row.Parent = cell
    fit()
end

guard("Game", function()
    local T = Tabs.Game
    local HEAD, BODY = 30, 39
    local LEFT, COL = T.Sides[1], T.Sides[2]
    local strip = T:AddTopStrip(HEAD)
    local toPark = park(T)
    local draws = {}
    local function add(fn)
        table.insert(draws, fn)
    end
    local refresh
    local function changed()
        refresh()
    end
    Options.AutoSkipStop.Words = { [0] = "Never" }
    Options.AutoSkipStop:SetValue(Options.AutoSkipStop.Value, true) -- draws it again

    Options.FpsCap.Words = { [0] = "Off" }
    Options.FpsCap:SetValue(Options.FpsCap.Value, true)

    -- Match
    local match = D.new("ScrollingFrame", {
        Position = at(0, BODY),
        Size = UDim2.new(1, 0, 1, -BODY),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 3,
        CanvasSize = at(0, 444),
        ScrollingDirection = Enum.ScrollingDirection.Y,
    }, T.Frame)
    local fin = D.box(match, at(2, 2), UDim2.new(1, -8, 0, 116), D.DARK, D.PURPLE, 10)
    D.text(fin, at(14, 7), at(240, 20), "When a match ends", 16)
    D.text(fin, UDim2.new(1, -230, 0, 6), at(100, 24), "Wait", 12, D.DIM, RIGHT)
    add(stepper(fin, UDim2.new(1, -124, 0, 6), "AutoFinishDelay"))
    local steps = { -- in the order of build_chain in src/match.lua
        { "AutoNext", "Next Stage", "after a win" },
        { "AutoReplay", "Replay", "if there is no next" },
        { "AutoLobby", "Lobby", "if nothing else works" },
    }
    for i, s in steps do
        local c, edge = D.box(fin, UDim2.new((i - 1) / 3, 8, 0, 37), UDim2.new(1 / 3, -16, 0, 52), D.ROW, nil, 9)
        local n = D.box(c, at(8, 13), at(26, 26), D.PURPLE)
        D.text(n, at(0, 0), UDim2.fromScale(1, 1), tostring(i), 15, nil, CENTER)
        D.text(c, at(42, 7), UDim2.new(1, -98, 0, 20), s[2], 14)
        D.text(c, at(42, 27), UDim2.new(1, -98, 0, 16), s[3], 10, D.DIM)
        local draw = switch(c, UDim2.new(1, -55, 0, 14), s[1], changed)
        add(function()
            draw()
            edge.Color = Options[s[1]].Value and D.GREEN or Color3.new()
        end)
    end
    D.text(fin, at(14, 94), UDim2.new(1, -28, 0, 16), "Event modes and farms decide this themselves while they run.", 11, D.DIM)

    D.text(match, at(6, 122), at(200, 20), "During the match", 15)
    for _, h in { { "At wave", 226, 114 }, { "Last wave too", 350, 90 }, { "Stages (none = all)", 448, 130 } } do
        D.text(match, at(h[2], 124), at(h[3], 18), h[1], 11, D.DIM, CENTER)
    end
    local rules = { -- name, note, switch, wave, last wave, stages
        { "Skip Waves", "stops at this wave", "AutoWaveSkip", "AutoSkipStop", nil, "AutoSkipTypes" },
        { "Sell Units", "the ones you placed", "SellUnit", "SellUnitWave", "SellUnitLast", "SellUnitTypes" },
        { "Sell Farms", "the ones you placed", "SellFarm", "SellFarmWave", "SellFarmLast", "SellFarmTypes" },
        { "Go to Lobby", "after that wave's sales", "AutoLeave", "AutoLeaveWave" },
        { "Lose on Purpose", "Infinite only", "LoseAt", "LoseAtWave" },
        { "Give Up a Lost Match", "votes to lose", "AutoVoteLose" },
    }
    for i, q in rules do
        local r, edge = D.box(match, at(2, 145 + (i - 1) * 48), UDim2.new(1, -8, 0, i == #rules and 52 or 43), D.ROW, nil, 9)
        D.text(r, at(12, 4), at(206, 20), q[1], 15)
        D.text(r, at(12, 23), at(206, 15), q[2], 11, D.DIM)
        local draw = switch(r, UDim2.new(1, -56, 0.5, -12), q[3], changed)
        add(function()
            draw()
            edge.Color = Options[q[3]].Value and D.GREEN or Color3.new()
        end)
        if q[4] then
            add(stepper(r, at(224, 9), q[4]))
        end
        if q[5] then
            add(switch(r, at(368, 9), q[5]))
            toPark(q[5])
        end
        if q[6] then
            bareDropdown(q[6], clear(r, at(446, 3), at(130, 37)))
        end
        if not q[4] then
            for k, x in { { "Base HP under", "LoseHp" }, { "Not before wave", "LoseWave" } } do
                local left = 224 + (k - 1) * 128
                D.text(r, at(left, 3), at(114, 14), x[1], 11, D.DIM, CENTER)
                add(stepper(r, at(left, 20), x[2]))
                toPark(x[2])
            end
        end
        toPark(q[3], q[4])
    end
    toPark("AutoNext", "AutoReplay", "AutoLobby", "AutoFinishDelay")

    -- Modifiers: the priority list with the allowed switch on every row; the dropdown behind it stays for the search.
    local mods = D.box(T.Frame, at(2, BODY + 2), UDim2.new(1, -8, 0, 78), D.DARK, D.PURPLE, 10)
    D.text(mods, at(14, 6), at(130, 30), "Pick Modifiers", 16)
    add(switch(mods, at(140, 9), "ModAuto", changed))
    toPark("ModAuto", "ModAllowed")
    local x = { ["All On"] = { -404, 96 }, None = { -304, 96 }, ["Reset Modifier Priority"] = { -204, 196 } }
    for _, it in lib.Items do
        local p = it.box.Tab == T and it.box.Name == "Auto Modifier" and it.obj.Type == "Button" and x[it.obj.Text]
        if p then
            it.row.Parent = clear(mods, UDim2.new(1, p[1], 0, 3), at(p[2], 36))
        end
    end
    local list = Hub.Gameplay and Hub.Gameplay.modifierList
    searchBox(mods, at(10, 44), at(220, 26), "Search modifiers", function(s)
        if list then
            list.filter(s)
        end
    end)
    for _, h in { { "Most per run", -262, 114 }, { "Order", -138, 50 }, { "Allowed", -70, 60 } } do
        D.text(mods, UDim2.new(1, h[2], 0, 48), at(h[3], 18), h[1], 11, D.DIM, CENTER)
    end
    add(function()
        if list then
            list.refresh()
        end
    end)

    -- The boxes that stay boxes: the priority list, Performance, and whatever a module leaves here without its Units page.
    local DRAWN = { Gameplay = true, ["Auto Skip Wave"] = true, ["Auto Sell"] = true, ["Auto Leave"] = true, ["Game Finished"] = true, ["Auto Modifier"] = true }
    local hasRows = {}
    for _, it in lib.Items do
        hasRows[it.box] = true
    end
    local prio = T.Groupboxes["Modifier Priority"]
    local title = prio.BoxHolder:FindFirstChildWhichIsA("TextButton")
    if title then
        title.Visible = false
    end
    local current, buttons = "Match", {}
    local function open(name)
        current = name
        for n, b in buttons do
            b.BackgroundColor3 = n == name and D.PURPLE or D.ROW
        end
        local modifiers, perf = name == "Modifiers", name == "Performance"
        match.Visible, mods.Visible = name == "Match", modifiers
        LEFT.Visible, COL.Visible = perf, modifiers or perf
        local y = BODY + (modifiers and 86 or 0)
        LEFT.Position, LEFT.Size = at(0, BODY), UDim2.new(0.5, -3, 1, -BODY)
        COL.Position, COL.Size = UDim2.new(modifiers and 0 or 0.5, modifiers and 0 or 3, 0, y), UDim2.new(modifiers and 1 or 0.5, modifiers and 0 or -3, 1, -y)
        for n, box in T.Groupboxes do
            box.BoxHolder.Visible = modifiers and box == prio or perf and box ~= prio and not DRAWN[n] and hasRows[box] == true
        end
        LEFT.CanvasPosition, COL.CanvasPosition = Vector2.zero, Vector2.zero
        refresh()
    end
    for i, n in { "Match", "Modifiers", "Performance" } do
        buttons[n] = D.button(strip, at(4 + (i - 1) * 108, 3), at(104, 24), n, D.ROW, function()
            open(n)
        end)
    end
    refresh = keepDrawn("Game", T, function()
        for _, fn in draws do
            fn()
        end
    end)
    open(current)
end)

return {}

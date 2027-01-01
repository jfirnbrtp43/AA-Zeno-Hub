-- The Joiner tab's pages: Modes (every mode on the left, the settings and team of one on the right), Cycle, Party.
-- Layout picked by the user from three mockups (2027-01-01). The settings are the real rows of src/joiner.lua, party.lua, cycle.lua ...; this file only shows them page by page.
local Hub = ...
local Core, Joiner, Plan = Hub.Core, Hub.Joiner, Hub.Plan
local T = Hub.UI and Hub.UI.Tabs and Hub.UI.Tabs.Joiner
local D = Hub.UIKit and Hub.UIKit.draw
if not (T and Joiner and Plan and Plan.info and D) then
    return {}
end
local lib = Hub.UI.Library
local at, RIGHT = UDim2.fromOffset, Enum.TextXAlignment.Right
local LEFT, RIGHTCOL = T.Sides[1], T.Sides[2]
local HEAD, LISTW = 30, 234
local BODY = HEAD + 9
local OWN_TAB = { -- modes set up in their own tab
    ["Dungeon Run"] = "Dungeon",
    ["Infinity Mansion"] = "Mansion",
    ["Summer Hunt"] = "Summer",
    ["Misty Village"] = "Misty",
    ["Misty Tower"] = "Misty",
    ["Heaven's Stadium"] = "Stadium",
}
local EXTRA_TEAM = { Portal = "JoinTeamPortalHigh", ["Heaven's Stadium"] = "JoinTeamStadiumSurvival" }

local function boxOf(name)
    return T.Groupboxes[name .. " Joiner"] or T.Groupboxes[name]
end
local function show(box, on)
    if box then
        box.BoxHolder.Visible = on -- not SetVisible: that also hides its settings from the search
    end
end
local function bare(box) -- without the purple title bar
    local head = box and box.BoxHolder:FindFirstChildWhichIsA("TextButton")
    if head then
        head.Visible = false
    end
end
local refresh

-- ---- strip ----
local strip = T:AddTopStrip(HEAD)
local open
local tabs = {}
for i, n in { "Modes", "Cycle", "Party" } do
    tabs[n] = D.button(strip, at(4 + (i - 1) * 100, 3), at(96, 24), n, D.ROW, function()
        open(n)
    end)
end
D.text(strip, UDim2.new(1, -230, 0, 0), at(166, HEAD), "Pause Joiners", 13, D.DIM, RIGHT)
local drawPause = D.switch(strip, UDim2.new(1, -56, 0, 3), Joiner.paused, function(v)
    local tg = lib.Toggles.PlanPause
    if tg then
        tg:SetValue(v)
    end
    Joiner.setPaused(v) -- the toggle's own callback runs a moment later, the switch is drawn now
end, D.RED, D.GREY)

-- ---- Modes: the list ----
local selected
local PITCH = 46
local list = D.new("ScrollingFrame", {
    Position = at(0, BODY),
    Size = UDim2.new(0, LISTW, 1, -BODY),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    CanvasSize = at(0, #Joiner.mode_names * PITCH + 2),
    ScrollingDirection = Enum.ScrollingDirection.Y,
}, T.Frame)
local rows = {}
for i = 1, #Joiner.mode_names do
    local r = {}
    r.frame, r.edge = D.box(list, at(2, 2 + (i - 1) * PITCH), UDim2.new(1, -12, 0, PITCH - 5))
    local art = D.new("Frame", { Size = UDim2.new(0.6, 0, 1, 0), BackgroundTransparency = 1 }, r.frame)
    r.picture = D.mapPicture(art, 8, { 0.15, 1 })
    r.label = D.over(D.text(r.frame, at(10, 4), UDim2.new(1, -72, 0, 18), "", 14))
    r.where = D.over(D.text(r.frame, at(10, 22), UDim2.new(1, -72, 0, 14), "", 11))
    local hit = D.new("TextButton", { Size = UDim2.new(1, -60, 1, 0), BackgroundTransparency = 1, Text = "", ZIndex = 4 }, r.frame)
    hit.MouseButton1Click:Connect(function()
        selected = r.name
        RIGHTCOL.CanvasPosition = Vector2.zero
        refresh()
    end)
    r.switch = D.switch(r.frame, UDim2.new(1, -56, 0, 8), function()
        return r.name ~= nil and Joiner.modeEnabled(r.name)
    end, function(v)
        Joiner.setModeEnabled(r.name, v)
        task.defer(refresh)
    end, nil, D.GREY)
    rows[i] = r
end

-- ---- Modes: one mode ----
local hero = D.box(RIGHTCOL, at(0, 0), UDim2.new(1, -8, 0, 104), D.DARK, D.PURPLE, 10)
hero.LayoutOrder = -1
D.new("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2) }, RIGHTCOL) -- the card's outline
local heroPicture = D.mapPicture(hero, 10, { 0.05, 0.6 })
local heroName = D.over(D.text(hero, at(14, 10), UDim2.new(1, -84, 0, 28), "", 24))
local heroWhere = D.over(D.text(hero, at(14, 40), UDim2.new(1, -28, 0, 18), "", 15))
local heroState = D.over(D.text(hero, at(14, 74), UDim2.new(1, -28, 0, 18), "", 13))
local heroSwitch = D.switch(hero, UDim2.new(1, -62, 0, 12), function()
    return selected ~= nil and Joiner.modeEnabled(selected)
end, function(v)
    Joiner.setModeEnabled(selected, v)
    task.defer(refresh)
end, nil, D.GREY)

-- A mode's own "Auto Join ..." row is drawn as the switch above; the row itself stays for the settings search.
local parked = D.new("Frame", { Name = "Parked", Visible = false, BackgroundTransparency = 1 }, T.Frame)
local cards, panes = {}, {}
for _, n in Joiner.mode_names do
    local box = not OWN_TAB[n] and boxOf(n)
    if box then
        bare(box)
        panes[n] = box
        local toggle = Joiner.toggles[n] and lib.Toggles[Joiner.toggles[n][2]]
        if toggle then
            toggle.Row.Parent = parked
        end
    end
    -- the team (or the way to the mode's own tab), under the settings
    local card = D.box(RIGHTCOL, at(0, 0), UDim2.new(1, -8, 0, 0), D.DARK)
    card.AutomaticSize, card.LayoutOrder, card.Visible = Enum.AutomaticSize.Y, 1, false
    D.new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, card)
    D.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }, card)
    local c = { frame = card, teams = {} }
    if OWN_TAB[n] then
        D.button(card, at(0, 0), UDim2.new(1, 0, 0, 32), "Open the " .. OWN_TAB[n] .. " Tab", D.PURPLE, function()
            Hub.UI.Tabs[OWN_TAB[n]]:Show()
        end)
    end
    for k, id in { "JoinTeam" .. Joiner.mode_keys[n], EXTRA_TEAM[n] } do
        local dd = lib.Options[id]
        if dd then
            dd.Row.LayoutOrder, dd.Row.Parent = k * 2, card
            local cells = D.new("Frame", { Size = UDim2.new(1, 0, 0, 56), BackgroundTransparency = 1, LayoutOrder = k * 2 + 1 }, card)
            table.insert(c.teams, { dropdown = dd, frame = cells, set = D.teamCells(cells, at(2, 0), 56, 8) })
        end
    end
    if #c.teams == 0 then
        D.text(card, at(0, 0), UDim2.new(1, 0, 0, 22), "Puts on its own team.", 13, D.DIM).LayoutOrder = 2
    end
    cards[n] = c
end
local cooldown = T.Groupboxes["Auto Join Setting"]
if cooldown then
    bare(cooldown)
    cooldown.BoxHolder.LayoutOrder = 2
end
show(T.Groupboxes["Team Loadout"], false) -- its rows are in the cards now

local current = "Modes"
local function drawModes()
    local order = Joiner.orderNames()
    if not selected then
        selected = order[1]
        for _, n in order do
            if Joiner.modeEnabled(n) then
                selected = n
                break
            end
        end
    end
    local place, on = {}, 0
    for i, r in rows do
        local n = order[i]
        r.frame.Visible = n ~= nil
        if n then
            r.name = n
            local enabled, info = Joiner.modeEnabled(n), Plan.info(n)
            if enabled then
                on += 1
                place[n] = on
            end
            r.label.Text, r.where.Text = n, info.where
            r.label.TextColor3 = (enabled or n == selected) and D.WHITE or D.DIM
            r.picture(info.map, not enabled)
            r.edge.Color = n == selected and D.WHITE or enabled and (Plan.check(n, info) == "FIX" and D.AMBER or D.GREEN) or Color3.new()
            r.edge.Thickness = n == selected and 2 or 1.5
            r.switch()
        end
    end
    local info = Plan.info(selected)
    local state, why = Plan.check(selected, info)
    heroPicture(info.map)
    heroName.Text, heroWhere.Text = selected, info.where
    local bad = state ~= "OK"
    heroState.Text = not place[selected] and "Switched off" or bad and why or ("Number %d in your plan"):format(place[selected])
    heroState.TextColor3 = not place[selected] and D.WHITE or bad and D.AMBER or D.MINT
    heroSwitch()
    for n, box in panes do
        show(box, n == selected)
    end
    for n, c in cards do
        c.frame.Visible = n == selected
    end
    for _, t in cards[selected].teams do
        local slot = tostring(t.dropdown.Value or ""):match("%d+") -- "Team 2" or "2 - name"
        local units = slot and Joiner.teamUnits(slot)
        t.frame.Visible = units ~= nil
        t.set(units)
    end
end
local function draw()
    drawPause()
    if T.Frame.Visible and lib:IsShown() and current == "Modes" then
        drawModes()
    end
end
refresh = function()
    local ok, err = pcall(draw)
    if not ok then
        Core.log("ERROR joiner tab", err)
    end
end
open = function(name)
    current = name
    for n, b in tabs do
        b.BackgroundColor3 = n == name and D.PURPLE or D.ROW
    end
    local modes = name == "Modes"
    list.Visible, hero.Visible = modes, modes
    LEFT.Visible, RIGHTCOL.Visible = not modes, name ~= "Cycle"
    LEFT.Size = UDim2.new(name == "Cycle" and 1 or 0.5, -3, 1, -BODY)
    RIGHTCOL.Position = modes and at(LISTW + 4, BODY) or UDim2.new(0.5, 3, 0, BODY)
    RIGHTCOL.Size = modes and UDim2.new(1, -LISTW - 4, 1, -BODY) or UDim2.new(0.5, -3, 1, -BODY)
    LEFT.CanvasPosition, RIGHTCOL.CanvasPosition = Vector2.zero, Vector2.zero
    show(T.Groupboxes["Cycle Farmer"], name == "Cycle")
    show(T.Groupboxes["Party Farming"], name == "Party")
    show(T.Groupboxes.Server, name == "Party")
    show(cooldown, modes)
    if not modes then
        for _, box in panes do
            show(box, false)
        end
        for _, c in cards do
            c.frame.Visible = false
        end
    end
    refresh()
end
open("Modes")
T.Frame:GetPropertyChangedSignal("Visible"):Connect(refresh)
lib.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(refresh)
task.spawn(function()
    while not lib.Unloaded do
        task.wait(2)
        refresh()
    end
end)
return { open = open, select = function(name)
    selected = name
    open("Modes")
end }

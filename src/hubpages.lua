-- The pages of the Macro, Info and Settings tabs (layouts picked by the user from mockups, 2027-01-01).
-- The boxes are the real ones of src/macro.lua, info.lua, session.lua, misc.lua ...; this file only shows them page by page.
local Hub = ...
local Core = Hub.Core
local Tabs = Hub.UI and Hub.UI.Tabs
local D = Hub.UIKit and Hub.UIKit.draw
if not (Tabs and D) then
    return {}
end
local lib = Hub.UI.Library
local at = UDim2.fromOffset
local HEAD = 30
local BODY = HEAD + 9
local GAP = 8

-- pages = { { name, boxes = { box title = true }, split = share of the left column (1 = it fills the page), top = frame above the columns,
--             height = its height, bottom = frame under them, foot = its height } }
local function build(tab, pages)
    local strip = tab:AddTopStrip(HEAD)
    local left, right = tab.Sides[1], tab.Sides[2]
    local buttons = {}
    local function open(page)
        for _, p in pages do
            local on = p == page
            buttons[p].BackgroundColor3 = on and D.PURPLE or D.ROW
            if p.top then
                p.top.Visible = on
            end
            if p.bottom then
                p.bottom.Visible = on
            end
        end
        for name, box in tab.Groupboxes do
            box.BoxHolder.Visible = page.boxes[name] == true -- not SetVisible: that also hides its settings from the search
        end
        local y = BODY + (page.top and page.height + GAP or 0)
        local foot = y + (page.bottom and page.foot + GAP or 0)
        local full = page.split == 1
        left.Position, left.Size = at(0, y), UDim2.new(page.split, full and 0 or -3, 1, -foot)
        right.Position, right.Size = UDim2.new(page.split, 3, 0, y), UDim2.new(1 - page.split, -3, 1, -foot)
        right.Visible = not full
        left.CanvasPosition, right.CanvasPosition = Vector2.zero, Vector2.zero
    end
    for i, p in pages do
        if p.top then
            p.top.Position, p.top.Size, p.top.Parent = at(1, BODY), UDim2.new(1, -5, 0, p.height), tab.Frame
        end
        if p.bottom then
            p.bottom.Position, p.bottom.Size, p.bottom.Parent = UDim2.new(0, 1, 1, -p.foot - 2), UDim2.new(1, -5, 0, p.foot), tab.Frame
        end
        buttons[p] = D.button(strip, at(4 + (i - 1) * 100, 3), at(96, 24), p[1], D.ROW, function()
            open(p)
        end)
    end
    open(pages[1])
    return strip
end
local function guard(name, fn)
    local ok, err = pcall(fn)
    if not ok then
        Core.log("ERROR", name, "pages", err)
    end
end

guard("Macro", function()
    local T, Macro = Tabs.Macro, Hub.Macro
    local play, record = lib.Toggles.MacroPlay, lib.Toggles.MacroRecord
    local parked = D.new("Frame", { Name = "Parked", Visible = false, BackgroundTransparency = 1 }, T.Frame)
    play.Row.Parent, record.Row.Parent = parked, parked

    local card = D.box(nil, at(0, 0), at(0, 0), D.DARK, D.PURPLE, 10)
    local picture = D.mapPicture(card, 10, { 0.05, 0.75 })
    local head = D.over(D.text(card, at(14, 8), UDim2.new(1, -210, 0, 14), "", 11))
    local title = D.over(D.text(card, at(14, 24), UDim2.new(1, -210, 0, 26), "", 20))
    local line = D.over(D.text(card, at(14, 58), UDim2.new(1, -210, 0, 20), "", 13))
    D.over(D.text(card, UDim2.new(1, -190, 0, 12), at(118, 24), "Record Macro", 13, nil, Enum.TextXAlignment.Right))
    local function toggle(t)
        return function()
            return t.Value
        end, function(v)
            t:SetValue(v)
        end
    end
    local get, set = toggle(record)
    local drawRecord = D.switch(card, UDim2.new(1, -62, 0, 12), get, set, D.RED, D.GREY)
    local studio = Hub.Studio and Hub.Studio.openButton
    if studio then
        studio.Row.Parent = D.new("Frame", { Position = UDim2.new(1, -182, 0, 48), Size = at(176, 34), BackgroundTransparency = 1, ZIndex = 4 }, card)
    end

    local strip = build(T, {
        { "Macros", boxes = { ["My Macros"] = true, ["Stage Macros"] = true }, split = 0.43, top = card, height = 92 },
        { "Settings", boxes = { Timing = true, ["When It Goes Wrong"] = true, Screen = true }, split = 0.5 },
    })
    D.text(strip, UDim2.new(1, -230, 0, 0), at(166, HEAD), "Play Macro", 13, D.DIM, Enum.TextXAlignment.Right)
    get, set = toggle(play)
    local drawPlay = D.switch(strip, UDim2.new(1, -56, 0, 3), get, set, nil, D.GREY)

    local function refresh()
        if not (T.Frame.Visible and lib:IsShown()) then
            return
        end
        drawPlay()
        drawRecord()
        local stage, map, text, own = Macro.thisMatch()
        head.Text = stage and "THIS MATCH" or "IN THE LOBBY"
        title.Text = stage or "Pick a macro per map"
        line.Text = text or "It plays whenever that mode and map loads."
        line.TextColor3 = not stage and D.WHITE or own and D.MINT or D.AMBER
        picture(map)
    end
    T.Frame:GetPropertyChangedSignal("Visible"):Connect(refresh)
    lib.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(refresh)
    task.spawn(function()
        while not lib.Unloaded do
            local ok, err = pcall(refresh)
            if not ok then
                Core.log("ERROR macro card", err)
                break
            end
            task.wait(1)
        end
    end)
end)

guard("Info", function()
    build(Tabs.Info, {
        {
            "Session",
            boxes = { ["Equipped Units"] = true, ["Earned This Session"] = true, ["Session Report"] = true },
            split = 0.5,
            top = Hub.Session.top,
            height = 52,
        },
        { "Account", boxes = { Currencies = true, ["Heaven's Stadium"] = true }, split = 1 },
        { "Lifetime", boxes = { ["Opens per Banner"] = true }, split = 1, top = Hub.Info.lifeTop, height = 52 },
    })
end)

guard("Settings", function()
    local bar = D.box(nil, at(0, 0), at(0, 0), D.DARK, nil, 9)
    D.text(bar, at(12, 0), UDim2.new(1, -350, 1, 0), "Needs a double-click", 12, D.DIM)
    for i, b in { Hub.Misc.unloadButton, Hub.Misc.resetButton } do
        b.Row.Parent = D.new("Frame", { Position = UDim2.new(1, (i - 3) * 166 - 2, 0, 3), Size = at(162, 34), BackgroundTransparency = 1 }, bar)
    end
    build(Tabs.Settings, {
        { "General", boxes = { Window = true, About = true, Automatic = true }, split = 0.5, bottom = bar, foot = 40 },
        {
            "Failsafe",
            boxes = { Reconnect = true, ["Leave the Match If"] = true, ["Stuck Games"] = true, ["Summer Hunt Report"] = true },
            split = 0.5,
        },
    })
end)

return { build = build }

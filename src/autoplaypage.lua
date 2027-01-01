-- The Auto Play tab's pages: Team (every unit and setting in one table), Order, Placement, Map.
-- Layout picked by the user from three mockups (2027-01-01). The settings are the real rows of src/autoplay.lua and src/mappicker.lua; this file only
-- shows them page by page. The Team table edits the same saved values as the Team box's sliders, which stay for the settings search.
local Hub = ...
local Core, AutoPlay, Picker = Hub.Core, Hub.AutoPlay, Hub.MapPicker
local T = Hub.UI and Hub.UI.Tabs and Hub.UI.Tabs.AutoPlay
local D = Hub.UIKit and Hub.UIKit.draw
local P = AutoPlay and AutoPlay.page
if not (T and P and D) then
    return {}
end
local lib = Hub.UI.Library
local at, CENTER, RIGHT = UDim2.fromOffset, Enum.TextXAlignment.Center, Enum.TextXAlignment.Right
local LEFT, RIGHTCOL = T.Sides[1], T.Sides[2]
local HEAD = 30
local BODY = HEAD + 9
local BLUE, ORANGE = Color3.fromRGB(70, 100, 230), Color3.fromRGB(200, 120, 30)
local toggles, options = lib.Toggles, lib.Options

local function bare(box) -- without the purple title bar
    local head = box and box.BoxHolder:FindFirstChildWhichIsA("TextButton")
    if head then
        head.Visible = false
    end
end
-- Rows that are drawn another way here stay in a hidden frame for the settings search.
local parked = D.new("Frame", { Name = "Parked", Visible = false, BackgroundTransparency = 1 }, T.Frame)
local function move(obj, parent, order)
    if obj then
        obj.Row.Parent, obj.Row.LayoutOrder = parent, order or obj.Row.LayoutOrder
    end
end
local function page()
    return D.new("Frame", { BackgroundTransparency = 1, Position = at(1, BODY), Size = UDim2.new(1, -5, 1, -BODY), Visible = false }, T.Frame)
end
local pages = { Team = page(), Placement = page(), Map = page() }
local open, refresh

-- ---- strip ----
local strip = T:AddTopStrip(HEAD)
local tabs = {}
for i, n in { "Team", "Order", "Placement", "Map" } do
    tabs[n] = D.button(strip, at(4 + (i - 1) * 100, 3), at(96, 24), n, D.ROW, function()
        open(n)
    end)
end
D.text(strip, UDim2.new(1, -180, 0, 0), at(116, HEAD), "Auto Play", 13, D.DIM, RIGHT)
local function toggleSwitch(parent, pos, id)
    return D.switch(parent, pos, function()
        return toggles[id].Value
    end, function(v)
        toggles[id]:SetValue(v)
    end, nil, D.GREY)
end
local drawMain = toggleSwitch(strip, UDim2.new(1, -56, 0, 3), "AutoPlayEnable")
move(toggles.AutoPlayEnable, parked)
move(toggles.AutoPlayUpgrade, parked)
for _, l in P.labels do
    l.Row.Parent = parked
end

-- ---- Team ----
local function wave(v)
    return v == 0 and "Start" or "Wave " .. v
end
local FIELDS = { -- saved field, heading, x, lowest, highest, words
    { "limit", "Copies", 178, -1, 10, function(v)
        return v == -1 and "Skip" or v == 0 and "All" or tostring(v)
    end },
    { "wave", "Place from", 268, 0, 60, wave },
    { "ulimit", "Upgrade to", 358, -2, 12, function(v)
        return v == -2 and "Never" or v == -1 and "Last" or v == 0 and "Max" or "Lv " .. v
    end },
    { "uwave", "Upgrade from", 448, 0, 60, wave },
}
-- "- value +": the value can be typed
local function stepper(parent, slot, f)
    local field, lo, hi, words = f[1], f[4], f[5], f[6]
    local b = D.box(parent, at(f[3], 14), at(86, 28), D.DARK, D.LINE, 7)
    local function put(v)
        if AutoPlay.unitId(slot) then
            P.set(field, slot, math.clamp(math.round(v), lo, hi))
        end
        refresh()
    end
    for _, side in { { "-", at(2, 2), -1 }, { "+", at(63, 2), 1 } } do
        D.button(b, side[2], at(21, 24), side[1], D.GREY, function()
            put(P.get(field, slot) + side[3])
        end)
    end
    local value = D.new("TextBox", {
        Position = at(24, 6),
        Size = at(38, 16), -- one line high: a taller box would wrap "Wave 12"
        BackgroundTransparency = 1,
        Text = "",
        TextSize = 12,
        TextScaled = true,
        TextColor3 = D.WHITE,
        FontFace = lib.Scheme.Font,
        ClearTextOnFocus = false,
        ZIndex = 3,
    }, b)
    D.new("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 6 }, value)
    value.Focused:Connect(function()
        value.Text = tostring(P.get(field, slot))
    end)
    value.FocusLost:Connect(function()
        local n = tonumber((value.Text:gsub("[^%d%-]", "")))
        if n then
            put(n)
        else
            refresh()
        end
    end)
    return function(on)
        if value:IsFocused() then
            return
        end
        local v = P.get(field, slot)
        local off = (field == "limit" and v == -1) or (field == "ulimit" and v == -2)
        value.Text, value.TextColor3 = on and words(v) or "-", off and on and D.AMBER or D.WHITE
    end
end
for _, h in { { "Unit", 58 }, { "Target", 541 } } do
    D.text(pages.Team, at(h[2], 0), at(100, 18), h[1], 12, D.DIM)
end
for _, f in FIELDS do
    D.text(pages.Team, at(f[3], 0), at(88, 18), f[2], 12, D.DIM, CENTER)
end
local function capital(s)
    return (s:gsub("^%l", string.upper))
end
local rows = {}
for i = 1, 6 do
    local r = { fields = {} }
    r.frame, r.edge = D.box(pages.Team, at(1, 19 + (i - 1) * 61), UDim2.new(1, -2, 0, 56), D.ROW, D.LINE, 9)
    r.picture = D.cell(r.frame, at(6, 6), 44)
    r.name = D.text(r.frame, at(58, 9), at(118, 20), "", 14)
    r.state = D.text(r.frame, at(58, 29), at(118, 16), "", 11, D.DIM)
    for k, f in FIELDS do
        r.fields[k] = stepper(r.frame, i, f)
    end
    -- the library's own dropdown, its button taken out of its (hidden) row; "Target" in the search is still the one of the Team box
    local names = {}
    r.target = T.Groupboxes.Team:AddDropdown("AP_Target" .. i, {
        Text = "Target",
        Values = { "Same as all" },
        Callback = function(v)
            if names[v] and names[v] ~= P.target(i) then
                P.setTarget(i, names[v])
            end
        end,
    })
    r.target:SetVisible(false)
    local b = r.target.Row.SettingButton
    b.AnchorPoint, b.Position, b.Size, b.Parent = Vector2.zero, at(541, 14), at(105, 28), r.frame
    function r.drawTarget()
        local list = {}
        table.clear(names)
        for k, v in P.targets(i) do
            list[k] = k == 1 and "Same as all" or capital(v)
            names[list[k]] = v
        end
        if table.concat(list) ~= table.concat(r.target.Values) then
            r.target:SetValues(list)
        end
        local now = P.target(i)
        local shown = now == P.targets(i)[1] and list[1] or capital(now)
        if r.target.Value ~= shown then
            r.target:SetValue(shown, true)
        end
    end
    rows[i] = r
end
local upgrade = D.box(pages.Team, at(1, 387), at(300, 50), D.DARK)
D.text(upgrade, at(12, 0), at(180, 50), "Auto Upgrade", 14)
local drawUpgrade = toggleSwitch(upgrade, at(238, 13), "AutoPlayUpgrade")
local now = D.box(pages.Team, at(309, 387), UDim2.new(1, -310, 0, 50), D.DARK)
D.text(now, at(12, 7), at(200, 14), "NOW", 11, D.DIM)
local nowText = D.text(now, at(12, 23), UDim2.new(1, -24, 0, 18), "", 13, D.MINT)

local function drawTeam()
    local owned = D.copies()
    for i, r in rows do
        local id = AutoPlay.unitId(i)
        local s = Hub.mode == "match" and AutoPlay.slots and AutoPlay.slots[i]
        r.picture(id, nil, id and owned[id])
        r.name.Text = id and AutoPlay.unitName(i):gsub("%s*%b()", "") or "Empty"
        r.name.TextColor3 = id and D.WHITE or D.DIM
        local skip = id and P.get("limit", i) == -1
        r.state.Text = not id and "" or skip and "Not placed" or s and ("%d of %d placed"):format(s.n, s.cap) or ""
        r.state.TextColor3 = s and s.n > 0 and not skip and D.MINT or D.DIM
        for _, set in r.fields do
            set(id ~= nil)
        end
        r.drawTarget()
    end
    drawUpgrade()
    nowText.Text = Hub.mode == "match" and capital(AutoPlay.last or "Starting") or "Starts in the next match"
end

-- ---- Order: the two lists side by side, each with what belongs to it ----
local placeBox, upBox = T.Groupboxes["Place Order"], T.Groupboxes["Upgrade Order"]
for _, o in {
    { placeBox, P.orders.order, LEFT, "Place", "who goes down first", BLUE, { toggles.AutoPlayOpening } },
    { upBox, P.orders.uorder, RIGHTCOL, "Upgrade", "who gets the yen first", ORANGE, { options.AP_Method, toggles.AP_UpgradeOne } },
} do
    local box, list = o[1], o[2]
    bare(box)
    local holder = box.BoxHolder
    holder.Parent = o[3]
    local edge = holder:FindFirstChildWhichIsA("UIStroke")
    if edge then
        edge.Color = o[6]
    end
    local head = D.new("Frame", { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 46), BackgroundTransparency = 1 }, holder)
    D.text(head, at(12, 5), at(140, 20), o[4], 16)
    D.text(head, at(12, 25), at(140, 16), o[5], 11, D.DIM)
    list.seg.Parent, list.seg.Position, list.seg.Size = head, UDim2.new(1, -174, 0, 9), at(166, 28)
    list.hint:SetVisible(false)
    list.pass:SetHeight(264)
    for k, obj in o[7] do
        move(obj, box.Body, 100 + k)
    end
end

-- ---- Placement ----
local PATHH = 132
local path = D.box(pages.Placement, at(1, 1), UDim2.new(1, -2, 0, PATHH), D.DARK, D.PURPLE, 10)
D.text(path, at(12, 6), at(300, 20), "Where your units stand", 16)
D.text(path, UDim2.new(1, -262, 0, 6), at(250, 20), "Drag the marker along the enemy path", 11, D.DIM, RIGHT)
local track = D.box(path, at(66, 53), UDim2.new(1, -132, 0, 6), D.DIM, nil, 3)
for _, e in { { "SPAWN", at(12, 43), D.GREEN }, { "BASE", UDim2.new(1, -64, 0, 43), D.RED } } do
    local b = D.box(path, e[2], at(52, 26), e[3])
    D.text(b, at(0, 0), UDim2.fromScale(1, 1), e[1], 11, D.WHITE, CENTER)
end
local marker = D.box(track, at(0, 0), at(46, 28), D.WHITE, D.PURPLE, 14)
marker.AnchorPoint = Vector2.new(0.5, 0.5)
local markerText = D.text(marker, at(0, 0), UDim2.fromScale(1, 1), "", 13, Color3.new(), CENTER)
do
    local slider = options.AP_Distance
    local hit = D.new("TextButton", { Position = at(66, 34), Size = UDim2.new(1, -132, 0, 44), BackgroundTransparency = 1, Text = "", ZIndex = 10 }, path)
    local from -- the value when the drag began
    local function isPress(io)
        return io.UserInputType == Enum.UserInputType.MouseButton1 or io.UserInputType == Enum.UserInputType.Touch
    end
    local function follow(io)
        if track.AbsoluteSize.X > 0 then
            slider:SetValue(math.clamp((io.Position.X - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1) * 100, true)
            refresh()
        end
    end
    local function stop()
        if from and slider.Value ~= from then
            slider:_fire() -- saved once, on release
        end
        from = nil
    end
    hit.InputBegan:Connect(function(io)
        if isPress(io) then
            from = slider.Value
            follow(io)
        end
    end)
    hit.InputChanged:Connect(function(io)
        if from and (io.UserInputType == Enum.UserInputType.MouseMovement or io.UserInputType == Enum.UserInputType.Touch) then
            follow(io)
        end
    end)
    hit.InputEnded:Connect(stop) -- also when the pointer leaves the bar
end
for k, id in { "AP_Distance", "AP_Hill" } do
    local half = D.new("Frame", { Position = UDim2.new((k - 1) * 0.5, k == 1 and 8 or 3, 0, 91), Size = UDim2.new(0.5, -11, 0, 34), BackgroundTransparency = 1 }, path)
    move(options[id], half)
end
local function card(title, note, order)
    local c = D.box(RIGHTCOL, at(0, 0), UDim2.new(1, -6, 0, 0), D.DARK)
    c.AutomaticSize, c.LayoutOrder = Enum.AutomaticSize.Y, order
    D.new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, c)
    D.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 8) }, c)
    local head = D.new("Frame", { Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1 }, c)
    D.text(head, at(4, 0), UDim2.new(0.6, 0, 1, 0), title, 15)
    D.text(head, UDim2.fromScale(0.5, 0), UDim2.new(0.5, -4, 1, 0), note, 11, D.DIM, RIGHT)
    return c
end
local follow = card("Follow Teammates", "Matchmaking only", 1)
move(toggles.AutoPlayFollow, follow, 1)
move(options.AutoPlayFollowUnits, follow, 2)
move(options.AutoPlayFollowWave, follow, 3)
local shoot = card("Who They Shoot At", "", 2)
move(options.AP_Priority, shoot, 1)
move(options.AP_BossPriority, shoot, 2)
local main = T.Groupboxes["Auto Play"]
bare(main)

-- ---- Map ----
local MAPW = 438
local mapBox = Picker and Picker.box
local slotCells = {}
if mapBox then
    bare(mapBox)
    mapBox.BoxHolder.Parent = RIGHTCOL
    options.MP_Plot:SetVisible(false)
    local frame = D.box(pages.Map, at(1, 1), at(MAPW, MAPW), D.DARK, D.LINE, 10)
    Picker.plot.Parent = frame
    -- narrow column: the controls get the room, not the names
    local drop, zoom = options.MP_Map.Row, options.MP_Zoom.Row
    drop.Title.Size, drop.SettingButton.Size = UDim2.new(0.25, -10, 1, -6), UDim2.new(0.75, -8, 1, -8)
    zoom.Title.Size, zoom.SliderBar.Size = UDim2.new(0.25, -10, 1, -6), UDim2.new(0.7, 0, 1, -4)
    -- the six coloured slot buttons become portraits with a coloured edge
    local line = Picker.slotRow:FindFirstChildWhichIsA("UIListLayout")
    if line then
        line:Destroy()
    end
    D.new("UIGridLayout", { CellSize = at(57, 57), CellPadding = at(6, 6), SortOrder = Enum.SortOrder.LayoutOrder }, Picker.slotRow)
    options.MP_Slots:SetHeight(124)
    for i, s in Picker.slotButtons do
        slotCells[i] = D.cell(s.btn, at(4, 4), 49, function()
            Picker.setSlot(i)
        end)
        local badge = D.box(s.btn, at(1, 1), at(22, 17), s.btn.BackgroundColor3, nil, 6)
        badge.ZIndex = 11
        local label = D.text(badge, at(0, 0), UDim2.fromScale(1, 1), s.btn.Text, 12, Color3.new(), CENTER)
        label.ZIndex = 12
        s.btn:GetPropertyChangedSignal("Text"):Connect(function() -- a dot after the number: this unit has a spot
            label.Text = s.btn.Text
        end)
        s.btn.TextTransparency = 1
    end
end

for _, side in T.Sides do
    D.new("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2) }, side) -- or the boxes' edge is cut off
end

-- ---- pages ----
local current = "Team"
local function draw()
    drawMain()
    if not (T.Frame.Visible and lib:IsShown()) then
        return
    end
    if current == "Team" then
        drawTeam()
    elseif current == "Order" then
        AutoPlay.drawPictures()
    elseif current == "Placement" then
        local d = options.AP_Distance.Value
        marker.Position, markerText.Text = UDim2.fromScale(d / 100, 0.5), d .. "%"
    else
        local owned = D.copies()
        for i, set in slotCells do
            local id = AutoPlay.unitId(i)
            set(id, nil, id and owned[id])
        end
    end
end
refresh = function()
    local ok, err = pcall(draw)
    if not ok then
        Core.log("ERROR auto play tab", err)
    end
end
local SHOWS = { Order = { placeBox, upBox }, Placement = { main }, Map = { mapBox } }
open = function(name)
    current = name
    for n, b in tabs do
        b.BackgroundColor3 = n == name and D.PURPLE or D.ROW
    end
    for n, p in pages do
        p.Visible = n == name
    end
    for _, side in T.Sides do
        for _, c in side:GetChildren() do
            if c:IsA("GuiObject") then
                c.Visible = false
            end
        end
        side.CanvasPosition = Vector2.zero
    end
    for _, box in SHOWS[name] or {} do
        box.BoxHolder.Visible = true -- not SetVisible: hiding with that also hides the settings from the search
    end
    follow.Visible, shoot.Visible = name == "Placement", name == "Placement"
    LEFT.Visible, RIGHTCOL.Visible = name == "Order" or name == "Placement", name ~= "Team"
    local y = BODY + (name == "Placement" and PATHH + 8 or 0)
    LEFT.Position, LEFT.Size = at(0, y), UDim2.new(0.5, -3, 1, -y)
    RIGHTCOL.Position = name == "Map" and at(MAPW + 8, y) or UDim2.new(0.5, 3, 0, y)
    RIGHTCOL.Size = name == "Map" and UDim2.new(1, -MAPW - 8, 1, -y) or UDim2.new(0.5, -3, 1, -y)
    refresh()
end
open("Team")
options.AP_Distance:OnChanged(function()
    refresh()
end)
T.Frame:GetPropertyChangedSignal("Visible"):Connect(refresh)
lib.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(refresh)
task.spawn(function()
    while not lib.Unloaded do
        task.wait(1)
        refresh()
    end
end)
return { open = open }

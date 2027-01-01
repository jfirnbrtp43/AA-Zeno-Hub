-- The Mansion tab's pages: Rooms (this room, its team and why, the rooms played), Results (what each unit did in them), Settings (the box of src/joiner.lua).
-- The rules and the log live in src/mansion.lua, this file only draws.
local Hub = ...
local Core, Game, Mansion = Hub.Core, Hub.Game, Hub.Mansion
local T = Hub.UI and Hub.UI.Tabs and Hub.UI.Tabs.Mansion
local D = Hub.UIKit and Hub.UIKit.draw
if not (T and Mansion and D) then
    return {}
end
local env, lib, Units = getgenv(), Hub.UI.Library, Game.data("Units")
local new, box, text, button, switch, copies, cell = D.new, D.box, D.text, D.button, D.switch, D.copies, D.cell
local at = UDim2.fromOffset
local ROW, DARK, DIM, PURPLE = D.ROW, D.DARK, D.DIM, D.PURPLE
local WHITE, GREEN, RED, AMBER = Color3.new(1, 1, 1), Color3.fromRGB(30, 170, 85), Color3.fromRGB(190, 55, 60), Color3.fromRGB(255, 184, 60)
local MID, RIGHT = Enum.TextXAlignment.Center, Enum.TextXAlignment.Right
local function unitName(id)
    return Units[id] and Units[id].name or id
end
local function named(data, id)
    local ok, all = pcall(Game.data, data)
    return ok and all and all[id] and all[id].name or tostring(id)
end
-- How much of a damage type gets through: resistance n leaves 100 / (100 + n).
local function through(resist)
    return math.floor(10000 / (100 + math.max(resist or 0, 0)) + 0.5)
end
-- Why a unit is in the team, in a few words.
local function why(id, room)
    local u = Units[id] or {}
    if u.farm_amount then
        return "Makes yen"
    elseif id:find("^hoshino") then
        return "No High Cost"
    elseif id == "rukia_bankai_evolved" then
        return "Slows enemies"
    elseif (u.damage or 0) <= 0 or id == "leafa_evolved" then
        return "Helps others"
    end
    local kind = (u._base_damage_type or "physical"):gsub("_damage$", "")
    return kind == "true" and "100% damage" or through(room.resist[kind]) .. "% damage"
end
local function facts(r)
    local out = { ("Physical does %d%%"):format(through(r.resist.physical)), ("Magic %d%%"):format(through(r.resist.magic)) }
    for _, id in r.mods or {} do
        table.insert(out, named("LevelModifiers", id))
    end
    if r.weather then
        table.insert(out, named("Weather", r.weather))
    end
    return table.concat(out, ", ")
end
local function amount(n)
    return n >= 1e9 and ("%.1fB"):format(n / 1e9) or n >= 1e6 and ("%.1fM"):format(n / 1e6) or ("%.0fK"):format(n / 1e3)
end

-- ---- pages ----
local HEAD = 30
local strip = T:AddTopStrip(HEAD)
local BODY = HEAD + 9
local pages, tabs, current, refresh = {}, {}, "Rooms", nil
for _, n in { "Rooms", "Results" } do
    pages[n] =
        new("Frame", { BackgroundTransparency = 1, Position = at(1, BODY), Size = UDim2.new(1, -5, 1, -BODY), Visible = false }, T.Frame)
end
local function open(name)
    current = name
    for n, p in pages do
        p.Visible = n == name
    end
    for _, s in T.Sides do
        s.Visible = name == "Settings"
    end
    for n, b in tabs do
        b.BackgroundColor3 = n == name and PURPLE or ROW
    end
    refresh()
end
for i, n in { "Rooms", "Results", "Settings" } do
    tabs[n] = button(strip, at(4 + (i - 1) * 100, 3), at(96, 24), n, ROW, function()
        open(n)
    end)
end
text(strip, UDim2.new(1, -230, 0, 0), at(166, HEAD), "Auto Join Mansion", 13, DIM, RIGHT)
local joinToggle = lib.Toggles.JoinMansion
local drawJoin = switch(strip, UDim2.new(1, -56, 0, 3), function()
    return Mansion.cfg.enable == true
end, function(v)
    joinToggle:SetValue(v)
end)
local function list(parent, top)
    local f = new("ScrollingFrame", {
        Position = at(0, top),
        Size = UDim2.new(1, 0, 1, -top),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 3,
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, parent)
    new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, f)
    new("UIPadding", { PaddingLeft = UDim.new(0, 2), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 2) }, f)
    return f
end
local function clear(f)
    for _, c in f:GetChildren() do
        if c:IsA("GuiObject") then
            c:Destroy()
        end
    end
end
local function empty(f, str)
    text(box(f, at(0, 0), UDim2.new(1, 0, 0, 44)), at(12, 0), UDim2.new(1, -24, 1, 0), str, 13, DIM)
end

-- ---- Rooms: the card on top ----
local CARD = 138
local card = box(pages.Rooms, at(1, 1), UDim2.new(1, -2, 0, CARD), DARK, PURPLE, 10)
local title = text(card, at(12, 6), UDim2.new(1, -150, 0, 20), "", 15)
local tries = text(card, UDim2.new(1, -140, 0, 6), at(128, 20), "", 13, AMBER, RIGHT)
local sub = text(card, at(12, 27), UDim2.new(1, -24, 0, 16), "", 12, DIM)
local cells = {}
for i = 1, 6 do
    local holder =
        new("Frame", { Position = UDim2.new((i - 1) / 6, 0, 0, 46), Size = UDim2.new(1 / 6, 0, 1, -46), BackgroundTransparency = 1 }, card)
    cells[i] = {
        holder = holder,
        set = cell(holder, UDim2.new(0.5, -26, 0, 0), 52),
        name = text(holder, at(2, 54), UDim2.new(1, -4, 0, 16), "", 11, WHITE, MID),
        why = text(holder, at(2, 69), UDim2.new(1, -4, 0, 16), "", 11, DIM, MID),
    }
end
local roomList = list(pages.Rooms, CARD + 8)
local function drawCard(owned)
    local room, team, now = Mansion.preview()
    title.Text = room and ("%s ROOM %d"):format(now and "THIS" or "NEXT", room.floor) or "Infinity Mansion"
    sub.Text = room and facts(room) or "The next room shows here in the lobby and during a run."
    local lost = room and Mansion.losses(room.floor) or 0
    tries.Text = lost > 0 and ("Lost %d time%s"):format(lost, lost == 1 and "" or "s") or ""
    for i, c in cells do
        local id = team and team[i] or nil
        c.holder.Visible = team ~= nil
        c.set(id, nil, id and owned[id])
        c.name.Text = id and unitName(id) or ""
        c.why.Text = id and why(id, room) or ""
    end
end

-- ---- Rooms: the log ----
local SHOWN = 20
local shownLog, shownUnits
local function stamp(log)
    return #log .. " " .. tostring(log[1] and log[1].at)
end
local function total(e)
    local sum = 0
    for _, u in e.units do
        sum += u.dmg or 0
    end
    return sum
end
local function drawLog(log, owned)
    if shownLog == stamp(log) then
        return
    end
    shownLog = stamp(log)
    clear(roomList)
    if #log == 0 then
        empty(roomList, "Finished rooms show here with the team that played them.")
    end
    for i = 1, math.min(#log, SHOWN) do
        local e, sum = log[i], total(log[i])
        local r = box(roomList, at(0, 0), UDim2.new(1, 0, 0, 66), ROW, e.won and GREEN or RED)
        r.LayoutOrder = i
        text(r, at(12, 5), at(190, 18), ("Room %d"):format(e.floor), 14)
        local took = tonumber(e.time)
        text(
            r,
            at(12, 24),
            at(190, 16),
            os.date("%b %d, %H:%M", e.at) .. (took and (", %d:%02d"):format(took // 60, took % 60) or ""),
            11,
            DIM
        )
        text(r, at(12, 41), at(232, 16), facts(e), 11, DIM)
        for k, u in e.units do
            if k > 7 then
                break
            end
            local x = 246 + (k - 1) * 50
            cell(r, at(x, 4), 42)(u.id, nil, owned[u.id])
            local share = sum > 0 and (u.dmg or 0) / sum or 0
            text(
                r,
                at(x - 4, 47),
                at(50, 15),
                share >= 0.005 and ("%d%%"):format(share * 100 + 0.5) or "-",
                11,
                share >= 0.3 and WHITE or DIM,
                MID
            )
        end
        text(r, UDim2.new(1, -72, 0, 12), at(62, 20), e.won and "WON" or "LOST", 15, e.won and GREEN or RED, RIGHT)
        text(r, UDim2.new(1, -72, 0, 34), at(62, 16), e.wave and "Wave " .. e.wave or "", 11, DIM, RIGHT)
    end
end

-- ---- Results ----
local sumText = text(pages.Results, at(4, 0), UDim2.new(1, -8, 0, 22), "", 13, DIM)
local unitList = list(pages.Results, 24)
local function drawResults(log, owned)
    if shownUnits == stamp(log) then
        return
    end
    shownUnits = stamp(log)
    clear(unitList)
    local rows, won = Mansion.results(log)
    sumText.Text = ("Last %d rooms: %d won, %d lost"):format(#log, won, #log - won)
    if #rows == 0 then
        empty(unitList, "Play a few rooms to see which units work.")
    end
    for i, u in rows do
        local r = box(unitList, at(0, 0), UDim2.new(1, 0, 0, 48), ROW)
        r.LayoutOrder = i
        cell(r, at(6, 4), 40)(u.id, nil, owned[u.id])
        text(r, at(56, 5), at(190, 18), unitName(u.id), 14)
        text(r, at(56, 25), at(190, 16), ("Won %d of %d rooms"):format(u.won, u.rooms), 11, DIM)
        if u.share then
            local track = box(r, at(256, 19), UDim2.new(1, -450, 0, 10), DARK, nil, 5)
            local fill = new("Frame", { BackgroundColor3 = PURPLE, BorderSizePixel = 0, Size = UDim2.fromScale(u.share, 1) }, track)
            new("UICorner", { CornerRadius = UDim.new(0, 5) }, fill)
            text(r, UDim2.new(1, -184, 0, 5), at(172, 18), ("%d%% of the damage"):format(u.share * 100 + 0.5), 13, WHITE, RIGHT)
            text(r, UDim2.new(1, -184, 0, 25), at(172, 16), "Best " .. amount(u.best), 11, DIM, RIGHT)
        end
    end
end

local function draw()
    drawJoin()
    if not T.Frame.Visible or current == "Settings" then
        return
    end
    local log, owned = Mansion.history(), copies()
    if current == "Rooms" then
        drawCard(owned)
        drawLog(log, owned)
    else
        drawResults(log, owned)
    end
end
refresh = function()
    local ok, err = pcall(draw)
    if not ok then
        Core.log("ERROR mansion page", err)
    end
end
open("Rooms")
T.Frame:GetPropertyChangedSignal("Visible"):Connect(refresh)
task.spawn(function()
    while env.ZenoHub == Hub do
        if T.Frame.Visible and lib:IsShown() then
            refresh()
        end
        task.wait(2)
    end
end)
return { open = open }

-- The Dungeon tab's pages: Teams (ranked units per element and role), Settings (the group boxes of src/dungeon.lua), Room Log.
-- Layout chosen by the user (2026-12-31) from four mockups. The rules live in src/dungeon.lua, this file only draws and passes clicks on.
local Hub = ...
local Core, Game, Dungeon = Hub.Core, Hub.Game, Hub.Dungeon
local env = getgenv()
local T = Hub.UI and Hub.UI.Tabs and Hub.UI.Tabs.Dungeon
if not (T and Dungeon) then
    return {}
end
local lib, cfg, Units = Hub.UI.Library, Dungeon.cfg, Game.data("Units")
local S = lib.Scheme
local function alive()
    return env.ZenoHub == Hub
end

local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new()
local ROW, DARK, LINE, DIM =
    Color3.fromRGB(38, 30, 58), Color3.fromRGB(24, 18, 38), Color3.fromRGB(95, 82, 130), Color3.fromRGB(184, 176, 204)
local PURPLE, GREEN, RED, AMBER =
    Color3.fromRGB(140, 70, 225), Color3.fromRGB(30, 170, 85), Color3.fromRGB(190, 55, 60), Color3.fromRGB(255, 184, 60)
local LISTS = {
    { "fire", "Fire", Color3.fromRGB(255, 138, 60) },
    { "water", "Aqua", Color3.fromRGB(79, 184, 255) },
    { "lightning", "Storm", Color3.fromRGB(111, 227, 255) },
    { "air", "Air", Color3.fromRGB(125, 240, 160) },
    { "ice", "Rose", Color3.fromRGB(255, 158, 219) },
    { "light", "Light", Color3.fromRGB(255, 232, 112) },
    { "dark", "Dark", Color3.fromRGB(180, 124, 255) },
    { "any", "Any Element", PURPLE },
    { "support", "Support", Color3.fromRGB(90, 200, 170) },
    { "physical", "Physical Buffer", Color3.fromRGB(255, 138, 138) },
    { "magic", "Magic Buffer", Color3.fromRGB(138, 230, 255) },
}
local COLOR, LABEL = {}, {}
for _, l in LISTS do
    LABEL[l[1]], COLOR[l[1]] = l[2], l[3]
end

-- ---- drawing helpers (shared with the Plan and Joiner tabs) ----
local D = Hub.UIKit.draw
local new, box, text, button, switch, copies, cell = D.new, D.box, D.text, D.button, D.switch, D.copies, D.cell
local at, px = UDim2.fromOffset, UDim2.fromOffset
local okIcons, icons = pcall(function()
    return game:GetService("ReplicatedStorage").packages.assets.DamageTypeUIAssets.DamageTypeIcons
end)
local function elementIcon(parent, pos, size, element)
    local src = okIcons and icons:FindFirstChild(element .. "_damage")
    if src then
        local i = src:Clone()
        i.AnchorPoint, i.Position, i.Size, i.Visible, i.ZIndex = Vector2.zero, pos, px(size, size), true, 3
        i.Parent = parent
    end
end
local function unitName(id)
    return Units[id] and Units[id].name or id
end
-- ---- pages ----
local HEAD = 30
local strip = T:AddTopStrip(HEAD)
local BODY = HEAD + 9
local function page()
    return new("Frame", { BackgroundTransparency = 1, Position = at(1, BODY), Size = UDim2.new(1, -5, 1, -BODY), Visible = false }, T.Frame)
end
local pages = { Teams = page(), ["Room Log"] = page() }
local current, tabs, refresh = "Teams", {}, nil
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
for i, n in { "Teams", "Settings", "Room Log" } do
    tabs[n] = button(strip, at(4 + (i - 1) * 100, 3), px(96, 24), n, ROW, function()
        open(n)
    end)
end
text(strip, UDim2.new(1, -230, 0, 0), px(166, HEAD), "Auto Join Dungeon", 13, DIM, Enum.TextXAlignment.Right)
local drawJoin = switch(strip, UDim2.new(1, -56, 0, 3), Dungeon.getEnabled, Dungeon.setEnabled)

-- ---- Teams ----
local P = pages.Teams
local head = box(P, at(1, 1), UDim2.new(1, -2, 0, 36), DARK, PURPLE)
text(head, at(10, 0), px(130, 36), "Swap Team Per Room", 14)
local ready = text(head, at(376, 0), px(120, 36), "", 13)
local track = box(head, at(212, 13), px(154, 10), ROW, nil, 5)
local fill = new("Frame", { BackgroundColor3 = GREEN, BorderSizePixel = 0, Size = UDim2.fromScale(0, 1) }, track)
new("UICorner", { CornerRadius = UDim.new(0, 5) }, fill)
local autofill = button(head, UDim2.new(1, -122, 0, 5), px(116, 26), "Auto Fill", GREEN, function()
    local col = Game.collection()
    if not col then
        return lib:Notify("Your units are still loading, try again in a moment", 4)
    end
    Dungeon.autofill(col.owned_units)
    refresh()
end)
autofill.TextSize = 13

local picker
local rows, ROWS, PITCH = {}, 6, 49
local CELL = 40
for i, l in LISTS do
    local col, line = math.floor((i - 1) / ROWS), (i - 1) % ROWS
    local r, edge = box(P, UDim2.new(col * 0.5, col == 0 and 1 or 3, 0, 42 + line * PITCH), UDim2.new(0.5, -4, 0, PITCH - 5), ROW, l[3])
    local tint = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = l[3], BorderSizePixel = 0, ZIndex = 0 }, r)
    new("UICorner", { CornerRadius = UDim.new(0, 8) }, tint)
    new("UIGradient", {
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.55),
            NumberSequenceKeypoint.new(0.6, 1),
            NumberSequenceKeypoint.new(1, 1),
        }),
    }, tint)
    local x = i <= #Dungeon.ELEMENTS and 40 or 12
    if x == 40 then
        elementIcon(r, at(8, 9), 26, l[1])
    end
    text(r, at(x, 5), UDim2.new(1, -x - 134, 0, 18), l[2], 14)
    local sub = text(r, at(x, 23), UDim2.new(1, -x - 134, 0, 15), "", 11, DIM)
    local cells = {}
    for k = 1, 3 do
        cells[k] = cell(r, UDim2.new(1, -130 + (k - 1) * 43, 0, 2), CELL, function()
            picker(l[1], k)
        end)
    end
    rows[l[1]] = { edge = edge, sub = sub, cells = cells, color = l[3] }
end
local drawAuto
do -- the free place under the last list
    local note = box(P, UDim2.new(0.5, 3, 0, 42 + 5 * PITCH), UDim2.new(0.5, -4, 0, PITCH - 5), DARK)
    text(note, at(12, 5), UDim2.new(1, -76, 0, 18), "Auto Team", 14)
    text(note, at(12, 23), UDim2.new(1, -76, 0, 15), "Picks your strongest units for each room.", 11, DIM)
    drawAuto = switch(note, UDim2.new(1, -60, 0, 10), function()
        return cfg.auto == true
    end, function(v)
        cfg.auto = v
        Core.save_config()
        refresh()
    end)
end
-- dims the choices while the swap is off; clicks go through
local shade = new("Frame", {
    Position = at(0, 40),
    Size = UDim2.new(1, 0, 0, ROWS * PITCH),
    BackgroundColor3 = BLACK,
    BackgroundTransparency = 0.68,
    BorderSizePixel = 0,
    Active = false,
    ZIndex = 20,
}, P)

local PREVIEW_Y = 42 + ROWS * PITCH + 1
local prev = box(P, at(1, PREVIEW_Y), UDim2.new(1, -2, 1, -PREVIEW_Y - 2), DARK, PURPLE, 10)
local prevTitle = text(prev, at(12, 5), px(136, 18), "", 13)
local prevKind = text(prev, at(12, 60), px(130, 30), "", 11, DIM)
prevKind.TextWrapped, prevKind.TextYAlignment = true, Enum.TextYAlignment.Top
local prevIcons = new("Frame", { Position = at(12, 26), Size = px(136, 30), BackgroundTransparency = 1 }, prev)
local prevNone = text(prev, at(152, 0), UDim2.new(1, -164, 1, 0), "", 13, DIM)
prevNone.TextWrapped = true
local prevCells = {}
for i = 1, 6 do
    local holder = new(
        "Frame",
        { Position = UDim2.new((i - 1) / 6, 152 - (i - 1) * 26, 0, 5), Size = UDim2.new(1 / 6, -26, 1, -5), BackgroundTransparency = 1 },
        prev
    )
    prevCells[i] = {
        holder = holder,
        set = cell(holder, UDim2.new(0.5, -29, 0, 0), 58),
        label = text(holder, at(0, 60), UDim2.new(1, 0, 0, 16), "", 11, WHITE, Enum.TextXAlignment.Center),
    }
end

local drawSwap = switch(head, at(150, 6), function()
    return cfg.swap == true
end, function(v)
    cfg.swap = v
    Core.save_config()
    refresh()
end)

local shownIcons
local function drawPreview(owned)
    local ok, p = pcall(Dungeon.preview)
    if not ok then
        Core.log("ERROR dungeon preview", p)
        p = nil
    end
    prevTitle.Text = p and (p.now and "THIS ROOM" or "NEXT ROOM") or "NEXT ROOM"
    prevNone.Text = not p and "The team for the next fight shows here during a run."
        or not p.team and "No usable unit chosen: your own team stays on."
        or ""
    local ids = {}
    for _, b in p and p.boosts or {} do
        table.insert(ids, b.element)
    end
    local key = table.concat(ids, ",")
    if key ~= shownIcons then
        shownIcons = key
        prevIcons:ClearAllChildren()
        for i, e in ids do
            elementIcon(prevIcons, at((i - 1) * 34, 0), 28, e)
        end
    end
    prevKind.Text = p and (p.name .. (#p.banned > 0 and ", " .. #p.banned .. " banned" or "")) or ""
    local col = Game.collection()
    for i, c in prevCells do
        local uuid = p and p.team and p.team[i]
        local o = uuid and col and col.owned_units[uuid]
        c.holder.Visible = p ~= nil and p.team ~= nil
        if c.holder.Visible then
            c.set(o and o.unit_id, not o and AMBER or nil, o)
            c.label.Text = o and unitName(o.unit_id) or "NOT SET"
            c.label.TextColor3 = o and WHITE or AMBER
        end
    end
end
local function drawTeams()
    local owned, set = copies(), 0
    for list, r in rows do
        local p = cfg.picks[list] or {}
        local auto = cfg.auto and (list == "any" or table.find(Dungeon.ELEMENTS, list) ~= nil) -- Auto Team does not read these
        local first = auto or p[1] ~= nil and p[1] ~= ""
        set += first and 1 or 0
        r.edge.Color, r.edge.Thickness = auto and LINE or first and r.color or AMBER, first and 1.5 or 2.5
        r.sub.Text, r.sub.TextColor3 = auto and "AUTO" or first and unitName(p[1]) or "NOT SET", first and DIM or AMBER
        for k = 1, 3 do
            r.cells[k](p[k], not first and AMBER or nil, owned[p[k]])
        end
    end
    ready.Text = ("%d / %d ready"):format(set, #LISTS)
    fill.Size = UDim2.fromScale(set / #LISTS, 1)
    shade.Visible = not cfg.swap
    drawSwap()
    drawAuto()
    drawPreview(owned)
end

-- ---- the unit picker: a searchable grid; an element list offers only units of that element ----
picker = function(list, slot)
    local col = Game.collection()
    if not col then
        return lib:Notify("Your units are still loading, try again in a moment", 4)
    end
    local ids, owned = {}, copies()
    if table.find(Dungeon.ELEMENTS, list) then
        ids = Dungeon.rank(col.owned_units, list)
    else
        for id in owned do
            if Units[id] then
                table.insert(ids, id)
            end
        end
        table.sort(ids, function(a, b)
            local x, y = Hub.Skins.score(owned[a]), Hub.Skins.score(owned[b])
            if x ~= y then
                return x > y
            end
            return a < b
        end)
    end
    local p = cfg.picks[list] or {}
    D.pickUnit({
        title = ("%s: %s choice"):format(LABEL[list], ({ "1st", "2nd", "3rd" })[slot]),
        note = #ids .. " units, strongest first.",
        ids = ids,
        owned = owned,
        place = function(id)
            return table.find(p, id)
        end,
        done = function(id)
            Dungeon.setPick(list, slot, id)
            T:Show()
            refresh()
        end,
    })
end

-- ---- Room Log ----
local LOG_SHOWN = 12
local logList = new("ScrollingFrame", {
    Size = UDim2.fromScale(1, 1),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, pages["Room Log"])
new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, logList)
new("UIPadding", { PaddingLeft = UDim.new(0, 2), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 2) }, logList)
local shownLog
local function drawLog()
    local v, log = Dungeon.view(), cfg.log
    local key = ("%s %s %s %s %s"):format(#log, log[1] and log[1].at or 0, v and v.floor or "-", v and v.coins or "-", v and v.luck or "-")
    if key == shownLog then
        return
    end
    shownLog = key
    for _, c in logList:GetChildren() do
        if c:IsA("GuiObject") then
            c:Destroy()
        end
    end
    local won = 0
    for _, e in log do
        won += e.won and 1 or 0
    end
    local top = box(logList, at(0, 0), UDim2.new(1, 0, 0, 48), DARK, PURPLE)
    local facts = {
        { "Floor", v and ("%s / %s"):format(v.floor, v.floors) or "-" },
        { "Coins", v and tostring(v.coins) or "-" },
        { "Luck", v and ("x%.2f"):format(v.luck or 1) or "-" },
        { "Chests", v and v.chests and ("%d + %d rare"):format(v.chests.treasure or 0, v.chests.rare or 0) or "-" },
        { "Won / Lost", ("%d / %d"):format(won, #log - won) },
    }
    for i, f in facts do
        text(top, UDim2.new((i - 1) / #facts, 0, 0, 5), UDim2.new(1 / #facts, 0, 0, 16), f[1], 11, DIM, Enum.TextXAlignment.Center)
        text(top, UDim2.new((i - 1) / #facts, 0, 0, 22), UDim2.new(1 / #facts, 0, 0, 20), f[2], 15, WHITE, Enum.TextXAlignment.Center)
    end
    if #log == 0 then
        local e = box(logList, at(0, 0), UDim2.new(1, 0, 0, 44))
        e.LayoutOrder = 2
        text(e, at(12, 0), UDim2.new(1, -24, 1, 0), "Finished rooms show here with the team that played them.", 13, DIM)
    end
    local owned = copies()
    for i = 1, math.min(#log, LOG_SHOWN) do
        local e = log[i]
        local r = box(logList, at(0, 0), UDim2.new(1, 0, 0, 52), ROW, e.won and GREEN or RED)
        r.LayoutOrder = i + 1
        text(r, at(12, 6), px(140, 20), e.name, 14)
        local took = tonumber(e.time)
        local when = ("Floor %s, %s"):format(tostring(e.floor), os.date("%H:%M", e.at))
        text(r, at(12, 27), px(140, 16), when .. (took and (", %d:%02d"):format(took // 60, took % 60) or ""), 11, DIM)
        for k, el in e.boosts do
            elementIcon(r, at(156 + (k - 1) * 28, 14), 24, el)
        end
        for k, id in e.team do
            cell(r, at(250 + (k - 1) * 48, 4), 44)(id, nil, owned[id])
        end
        text(
            r,
            UDim2.new(1, -92, 0, 0),
            UDim2.new(0, 80, 1, 0),
            e.won and "WON" or "LOST",
            15,
            e.won and GREEN or RED,
            Enum.TextXAlignment.Right
        )
    end
end

local function draw()
    drawJoin()
    if not T.Frame.Visible then
        return
    end
    if current == "Teams" then
        drawTeams()
    elseif current == "Room Log" then
        drawLog()
    end
end
refresh = function()
    local ok, err = pcall(draw)
    if not ok then
        Core.log("ERROR room teams", err)
    end
end
open("Teams")
T.Frame:GetPropertyChangedSignal("Visible"):Connect(refresh)
task.spawn(function()
    local asked = false
    while alive() do
        if T.Frame.Visible and lib:IsShown() then
            if not asked and not Dungeon.view() then
                asked = true
                Dungeon.refresh() -- a run may be waiting; the server only pushes changes
            end
            refresh()
        end
        task.wait(2)
    end
end)
return { open = open, pick = picker }

-- The pages of the event tabs (Stadium, Summer, Misty, Halloween): Play / Team / Shop, a picture on top, the main switch top right.
-- Layout A, picked by the user from three mockups (2027-01-01, docs/features/tab-redesign.md). The settings are the real rows of each tab's own module,
-- moved into cards here; their boxes stay behind, hidden, for the settings search and the Plan tab's "Change this" lists.
-- Runs after src/layout.lua: when this file fails, the four tabs show their plain boxes.
local Hub = ...
local Core = Hub.Core
local Tabs = Hub.UI and Hub.UI.Tabs
local D = Hub.UIKit and Hub.UIKit.draw
if not (Tabs and D) then
    return {}
end
local lib = Hub.UI.Library
local config = Core.config
local Game = Hub.Game
local Items, Units = Game.data("Items"), Game.data("Units")
local at = UDim2.fromOffset
local CENTER, RIGHT = Enum.TextXAlignment.Center, Enum.TextXAlignment.Right
local HEAD, BODY = 30, 39
local WIDE = UDim2.new(1, 0, 0, 0)

local function clear(parent, props, class) -- a frame nobody sees
    local f = D.new(class or "Frame", { Size = WIDE, BackgroundTransparency = 1, BorderSizePixel = 0 }, nil)
    for k, v in props or {} do
        f[k] = v
    end
    f.Parent = parent
    return f
end
local function stack(f, gap, across)
    D.new("UIListLayout", {
        Padding = UDim.new(0, gap),
        SortOrder = Enum.SortOrder.LayoutOrder,
        FillDirection = across and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical,
    }, f)
end
local function nextOrder(parent)
    return parent and #parent:GetChildren() or 0
end
local function thousands(n)
    return (tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local draws -- the page being built: what to redraw while it is open
local function onDraw(fn)
    table.insert(draws, fn)
end
local refresh

-- ---- the real rows ----
-- A toggle row with ON / OFF in words instead of the pill.
local function inWords(toggle)
    toggle.Row.SettingButton.Visible = false
    local draw = D.switch(toggle.Row, UDim2.new(1, -58, 0.5, -12), function()
        return toggle.Value
    end, function(v)
        toggle:SetValue(v)
        task.defer(refresh)
    end, nil, D.GREY)
    local set = toggle.SetValue
    function toggle:SetValue(v, quiet)
        set(self, v, quiet)
        draw()
    end
end
local function words(id, list)
    local o = lib.Options[id]
    if o then
        o.Words = list
        o:SetValue(o.Value, true) -- draws it again
    end
end
-- rows: option ids, or rows themselves. o = { switch = toggle id shown in the title, map = picture behind the title, note, when() }
local function card(parent, title, rows, o)
    o = o or {}
    local f = D.box(parent, at(0, 0), WIDE, D.DARK, nil, 10)
    f.AutomaticSize, f.LayoutOrder = Enum.AutomaticSize.Y, nextOrder(parent)
    stack(f, 4)
    D.new("UIPadding", {
        PaddingLeft = UDim.new(0, 8),
        PaddingRight = UDim.new(0, 8),
        PaddingTop = UDim.new(0, 5),
        PaddingBottom = UDim.new(0, 8),
    }, f)
    local head = clear(f, { Size = UDim2.new(1, 0, 0, o.map and 46 or 22), LayoutOrder = 0 })
    if o.map then
        D.mapPicture(head, 8, { 0.1, 0.8 })(o.map, true)
    end
    local name = D.text(head, at(o.map and 10 or 4, 0), UDim2.new(1, -64, 1, 0), title, o.map and 17 or 14)
    if o.map then
        D.over(name)
    end
    if o.note then
        D.text(head, at(70, 0), UDim2.new(1, -74, 1, 0), o.note, 11, D.DIM, RIGHT)
    end
    local toggle = o.switch and lib.Toggles[o.switch]
    if toggle then
        local draw = D.switch(head, UDim2.new(1, -56, 0.5, -12), function()
            return toggle.Value
        end, function(v)
            toggle:SetValue(v)
        end, nil, D.GREY)
        onDraw(draw)
    end
    local used = {}
    for i, r in rows do
        local opt = type(r) == "string" and lib.Options[r]
        if opt and opt.Type == "Toggle" then
            inWords(opt)
        end
        local row = opt and opt.Row or typeof(r) == "Instance" and r
        if row then
            row.LayoutOrder, row.Parent = i, f
            table.insert(used, row)
        end
    end
    onDraw(function()
        local any = #used == 0
        for _, r in used do
            any = any or r.Visible
        end
        f.Visible = any and (not o.when or o.when())
    end)
    return f, name
end
-- Rows without an id of their own: a box's buttons and its text lines.
local function buttonRow(tab, box, text)
    for _, it in lib.Items do
        if it.box.Tab == tab and it.box.Name == box and it.obj.Type == "Button" and it.obj.Text == text then
            return it.row
        end
    end
end
local function textLine(tab, box, start)
    local b = tab.Groupboxes[box]
    for _, c in b and b.Body:GetChildren() or {} do
        if c:IsA("TextLabel") and c.Text:sub(1, #start) == start then
            return c
        end
    end
end

-- ---- drawn pieces ----
local function columns(parent)
    local f = clear(parent, { AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = nextOrder(parent) })
    local out = {}
    for i = 1, 2 do
        out[i] = clear(
            f,
            { Position = UDim2.fromScale((i - 1) * 0.5, 0), Size = UDim2.new(0.5, -4, 0, 0), AutomaticSize = Enum.AutomaticSize.Y }
        )
        if i == 2 then
            out[i].Position = UDim2.new(0.5, 4, 0, 0)
        end
        stack(out[i], 8)
    end
    return out[1], out[2]
end
-- o = { map, title, sub (text or function), state() -> text, colour, button = { toggle id, text on, text off } }
local function hero(parent, o)
    local f = D.box(parent, at(0, 0), UDim2.new(1, 0, 0, 88), D.DARK, D.PURPLE, 10)
    f.LayoutOrder = nextOrder(parent)
    D.mapPicture(f, 10, { 0.05, 0.7 })(o.map)
    D.over(D.text(f, at(14, 7), UDim2.new(1, -28, 0, 28), o.title, 23))
    local sub = D.over(D.text(f, at(14, 36), UDim2.new(1, -28, 0, 18), "", 14))
    local state = D.over(D.text(f, at(14, 62), UDim2.new(1, -160, 0, 18), "", 12))
    local b
    if o.button then
        local toggle = lib.Toggles[o.button[1]]
        b = toggle
            and D.button(f, UDim2.new(1, -132, 0, 54), at(120, 26), "", D.PURPLE, function()
                toggle:SetValue(not toggle.Value)
                refresh()
            end)
    end
    onDraw(function()
        sub.Text = type(o.sub) == "function" and o.sub() or o.sub
        local line, color = o.state()
        state.Text, state.TextColor3 = line, color or D.MINT
        if b then
            b.Text = lib.Toggles[o.button[1]].Value and o.button[2] or o.button[3]
        end
    end)
end
-- A dropdown as a row of buttons.
local function choices(parent, id, perRow)
    local dd = lib.Options[id]
    if not dd then
        return nil
    end
    local f = clear(parent, { Size = UDim2.new(1, 0, 0, math.ceil(#dd.Values / perRow) * 38 - 4), LayoutOrder = nextOrder(parent) })
    local list = {}
    for i, v in dd.Values do
        local b = D.button(
            f,
            UDim2.new(((i - 1) % perRow) / perRow, 2, 0, math.floor((i - 1) / perRow) * 38),
            UDim2.new(1 / perRow, -4, 0, 32),
            v,
            D.ROW,
            function()
                dd:SetValue(v)
                refresh()
            end
        )
        b.TextSize = 13
        list[v] = b
    end
    onDraw(function()
        for v, b in list do
            local on = dd.Value == v
            b.BackgroundColor3, b.TextColor3 = on and D.PURPLE or D.ROW, on and D.WHITE or D.DIM
        end
    end)
    return f
end
-- The whole order with `id` as number `place` among the things to buy; what is skipped goes last.
local function reorder(order, on, id, place)
    local first, rest = {}, {}
    for _, x in order do
        if x ~= id then
            table.insert(on(x) and first or rest, x)
        end
    end
    table.insert(first, math.clamp(place, 1, #first + 1), id)
    return table.move(rest, 1, #rest, #first + 1, first)
end
-- Things to buy as pictures. o = { ids(), name(id), price(id), on(id), set(id, on), text(id), order(), setOrder(keys) }; with an order each tile to
-- buy carries its number, which can be typed over.
local TILE, PER_ROW = Vector2.new(103, 122), 6
local function tiles(parent, o)
    local f = clear(parent, { AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = nextOrder(parent) })
    stack(f, 6)
    local grid = clear(f, { AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 1 })
    D.new("UIGridLayout", {
        CellSize = at(TILE.X, TILE.Y),
        CellPadding = at(5, 6),
        SortOrder = Enum.SortOrder.LayoutOrder,
    }, grid)
    local HINT = "Click a picture to buy or skip it." .. (o.order and " Type over a number to change the order." or "")
    local info = D.text(f, at(0, 0), UDim2.new(1, 0, 0, 30), HINT, 12, D.DIM)
    info.LayoutOrder, info.TextWrapped = 2, true
    local made = {}
    local function bought() -- the ids to buy, first to last
        local out = {}
        for _, id in o.order() do
            if o.on(id) then
                table.insert(out, id)
            end
        end
        return out
    end
    local function moveTo(id, place)
        o.setOrder(reorder(o.order(), o.on, id, place))
    end
    local function make(id)
        local t = {}
        t.frame, t.edge = D.box(grid, at(0, 0), at(TILE.X, TILE.Y))
        t.art = clear(t.frame, { Position = UDim2.new(0.5, -37, 0, 6), Size = at(74, 74) })
        t.name = D.text(t.frame, at(3, 83), UDim2.new(1, -6, 0, 15), o.name(id), 11, nil, CENTER)
        t.price = D.text(t.frame, at(7, 101), UDim2.new(1, -48, 0, 15), "", 11, D.DIM)
        t.state = D.text(t.frame, UDim2.new(1, -42, 0, 101), at(36, 15), "", 11, nil, RIGHT)
        local hit = D.new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", ZIndex = 10 }, t.frame)
        hit.MouseButton1Click:Connect(function()
            o.set(id, not o.on(id))
            refresh()
        end)
        if o.text then
            hit.MouseEnter:Connect(function()
                info.Text = o.text(id)
            end)
            hit.MouseLeave:Connect(function()
                info.Text = HINT
            end)
        end
        if o.order then
            t.number = D.new("TextBox", {
                Position = at(5, 5),
                Size = at(26, 22),
                BackgroundColor3 = D.PURPLE,
                TextColor3 = D.WHITE,
                FontFace = lib.Scheme.Font,
                TextSize = 13,
                Text = "",
                BorderSizePixel = 0,
                ZIndex = 12,
            }, t.frame)
            D.round(t.number, 6)
            t.number.FocusLost:Connect(function()
                local n = tonumber(t.number.Text)
                if n and o.on(id) then
                    moveTo(id, math.floor(n))
                end
                refresh()
            end)
        end
        made[id] = t
        return t
    end
    onDraw(function()
        local list = o.order and o.order() or o.ids()
        local place = o.order and bought()
        for i, id in list do
            local t, on = made[id] or make(id), o.on(id) == true
            if not t.picture then
                t.picture = D.itemPicture(t.art, id)
            end
            t.frame.LayoutOrder = i
            t.edge.Color, t.edge.Thickness = on and D.GREEN or Color3.new(), on and 2 or 1.5
            t.name.TextColor3 = on and D.WHITE or D.DIM
            t.price.Text = o.price(id) or ""
            t.state.Text, t.state.TextColor3 = on and "BUY" or "SKIP", on and D.MINT or D.DIM
            if t.number then
                t.number.Visible = on
                if not t.number:IsFocused() then
                    t.number.Text = on and tostring(table.find(place, id)) or ""
                end
            end
        end
    end)
    return f
end
-- Ticks one entry of a shop list and the same entry of its dropdown (in the settings search).
local function tick(list, id, on, ddId, label)
    list[id] = on or nil
    Core.save_config()
    local dd = lib.Options[ddId]
    if dd then
        local v = table.clone(dd.Value)
        v[label] = on or nil
        dd:SetValue(v, true) -- quiet: its callback would only write the same again
    end
end
local function itemName(id)
    return Items[id] and Items[id].name or id
end
-- "Switched off ..." or what the module says it is doing
local function stateOf(toggleId, label, line)
    return function()
        if not lib.Toggles[toggleId].Value then
            return "Switched off. Turn on " .. label .. " to start.", D.AMBER
        end
        return line() or "Switched on"
    end
end

-- ---- one tab: its strip and pages ----
-- list = { { name, switch = { label, toggle id }, build(page) } }
local function build(key, list)
    local T = Tabs[key]
    if not (T and next(T.Groupboxes)) then
        return
    end
    local strip = T:AddTopStrip(HEAD)
    for _, s in T.Sides do
        s.Visible = false
    end
    local label = D.text(strip, UDim2.new(1, -250, 0, 0), at(186, HEAD), "", 13, D.DIM, RIGHT)
    local pages, current = {}, nil
    local function draw()
        for _, fn in current.draws do
            fn()
        end
    end
    local function redraw()
        if not (T.Frame.Visible and lib:IsShown()) then
            return
        end
        local ok, err = pcall(draw)
        if not ok and err ~= current.err then
            current.err = err -- once, not every two seconds
            Core.log("ERROR event page", key, current.name, err)
        end
    end
    local function open(p)
        current = p
        for _, x in pages do
            x.frame.Visible, x.switch.Visible = x == p, x == p
            x.button.BackgroundColor3 = x == p and D.PURPLE or D.ROW
        end
        label.Text = p.label
        redraw()
    end
    for i, d in list do
        local p = { name = d.name, draws = {}, label = d.switch[1] }
        draws = p.draws
        p.frame = clear(T.Frame, {
            Position = at(1, BODY),
            Size = UDim2.new(1, -2, 1, -BODY),
            ScrollBarThickness = 3,
            CanvasSize = UDim2.new(),
            AutomaticCanvasSize = Enum.AutomaticSize.Y,
            ScrollingDirection = Enum.ScrollingDirection.Y,
            Visible = false,
        }, "ScrollingFrame")
        stack(p.frame, 8)
        D.new("UIPadding", {
            PaddingLeft = UDim.new(0, 2),
            PaddingRight = UDim.new(0, 7),
            PaddingTop = UDim.new(0, 2),
            PaddingBottom = UDim.new(0, 4),
        }, p.frame)
        p.button = D.button(strip, at(4 + (i - 1) * 90, 3), at(86, 24), d.name, D.ROW, function()
            open(p)
        end)
        p.switch = clear(strip, { Position = UDim2.new(1, -56, 0, 3), Size = at(52, 24) })
        local toggle = lib.Toggles[d.switch[2]]
        onDraw(D.switch(p.switch, at(0, 0), function()
            return toggle.Value
        end, function(v)
            toggle:SetValue(v)
            task.defer(redraw)
        end))
        d.build(p.frame, T)
        pages[i] = p
    end
    open(pages[1])
    T.Frame:GetPropertyChangedSignal("Visible"):Connect(redraw)
    lib.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(redraw)
    return redraw
end

local redraws = {}
refresh = function()
    for _, fn in redraws do
        fn()
    end
end
local function tab(key, list)
    local ok, err = pcall(build, key, list)
    if ok then
        table.insert(redraws, err)
        return
    end
    Core.log("ERROR event pages", key, err)
    for _, s in Tabs[key].Sides do -- the plain boxes again, with whatever is still in them
        s.Visible = true
    end
end

-- ---- Stadium ----
local Stadium, AP, HW = Hub.Stadium, Hub.AutoPlay, config.halloween
-- What - and + step through: words for the special values, the game's own limit at the top.
local function placeSteps(id)
    local out = { -1 }
    for n = 1, math.min(Units[id].spawn_cap or 11, 11) - 1 do
        table.insert(out, n)
    end
    table.insert(out, 0)
    return out
end
local function upgradeSteps(id)
    local out = { -2, -1 }
    for n = 1, math.min(Units[id].upgrade and #Units[id].upgrade or 13, 13) - 1 do
        table.insert(out, n)
    end
    table.insert(out, 0)
    return out
end
local PLACE_WORDS, UPGRADE_WORDS = { [0] = "Max", [-1] = "None" }, { [0] = "Max", [-1] = "Last", [-2] = "Never" }
local function step(list, value, by) -- a value the list does not have (above the game's limit) counts as the top one
    local i = table.find(list, value) or #list
    return list[math.clamp(i + by, 1, #list)]
end

local function unitCards(page)
    local f = clear(page, { Size = UDim2.new(1, 0, 0, 164), LayoutOrder = nextOrder(page) })
    local cells = {}
    for i = 1, 6 do
        local c = {}
        c.frame, c.edge = D.box(f, UDim2.new((i - 1) / 6, 2, 0, 1), UDim2.new(1 / 6, -5, 1, -2))
        c.set = D.cell(c.frame, UDim2.new(0.5, -35, 0, 6), 70, function()
            Stadium.pickUnit(i)
            refresh()
        end)
        for k, w in { { "limit", "Place", placeSteps, PLACE_WORDS }, { "ulimit", "Upgrade", upgradeSteps, UPGRADE_WORDS } } do
            local y = 78 + (k - 1) * 41
            D.text(c.frame, at(0, y), UDim2.new(1, 0, 0, 14), w[2], 10, D.DIM, CENTER)
            local value = D.text(c.frame, at(30, y + 15), UDim2.new(1, -60, 0, 22), "", 13, nil, CENTER)
            for _, by in { -1, 1 } do
                D.button(
                    c.frame,
                    by < 0 and at(6, y + 15) or UDim2.new(1, -30, 0, y + 15),
                    at(24, 22),
                    by < 0 and "-" or "+",
                    D.GREY,
                    function()
                        local id = AP.slotUnit(i)
                        if not (id and Units[id]) then
                            return
                        end
                        AP.stadiumView[w[1]][i] = step(w[3](id), AP.stadiumView[w[1]][i], by)
                        Core.save_config()
                        AP.refreshLists()
                        Stadium.pickUnit(i)
                        refresh()
                    end
                )
            end
            c[w[1]] = function()
                local v = AP.stadiumView[w[1]][i]
                value.Text = not AP.slotUnit(i) and "-" or w[4][v] or tostring(v)
            end
        end
        cells[i] = c
    end
    onDraw(function()
        local owned = D.copies()
        for i, c in cells do
            local id = AP.slotUnit(i)
            c.set(id, nil, owned[id])
            c.limit()
            c.ulimit()
            local picked = Stadium.pickedUnit() == i
            c.edge.Color, c.edge.Thickness = picked and D.WHITE or Color3.new(), picked and 2 or 1.5
        end
    end)
end
-- One of the two order lists as six pictures. Click a picture to use or skip the unit.
local function orderCard(parent, title, list)
    if not list then
        return
    end
    local body = clear(nil, { Size = UDim2.new(1, 0, 0, 88) })
    local f = card(parent, title, { body })
    local mode = {}
    for i, n in { "Script", "Custom" } do
        mode[i] = D.button(f:FindFirstChildWhichIsA("Frame"), UDim2.new(1, -140 + (i - 1) * 70, 0, 0), at(67, 21), n, D.ROW, function()
            list.def.setCustom(i == 2)
            list.refresh()
            refresh()
        end)
        mode[i].TextSize = 12
    end
    local cells = {}
    for k = 1, 6 do
        local c = { holder = clear(body, { Position = UDim2.fromScale((k - 1) / 6, 0), Size = UDim2.fromScale(1 / 6, 1) }) }
        c.set = D.cell(c.holder, UDim2.new(0.5, -22, 0, 0), 44, function()
            list.def.toggle(c.slot)
            list.refresh()
            refresh()
        end)
        c.label = D.text(c.holder, at(0, 46), UDim2.new(1, 0, 0, 14), "", 11, nil, CENTER)
        c.arrows = {}
        for i, by in { -1, 1 } do
            c.arrows[i] = D.button(
                c.holder,
                UDim2.new(0.5, i == 1 and -23 or 1, 0, 63),
                at(22, 22),
                by < 0 and "<" or ">",
                D.GREY,
                function()
                    list.move(k, by)
                    refresh()
                end
            )
        end
        cells[k] = c
    end
    onDraw(function()
        local custom, owned = list.def.isCustom(), D.copies()
        body.Size = UDim2.new(1, 0, 0, custom and 88 or 62) -- the arrows only with an order of your own
        for i, b in mode do
            b.BackgroundColor3 = (i == 2) == custom and D.PURPLE or D.ROW
        end
        for k, slot in list.slots() do
            local c, id = cells[k], AP.slotUnit(slot)
            local skip = list.def.skipped(slot)
            c.slot = slot
            c.set(id, nil, owned[id])
            c.label.Text, c.label.TextColor3 = skip and "SKIP" or tostring(k), skip and D.AMBER or D.WHITE
            c.arrows[1].Visible, c.arrows[2].Visible = custom and k > 1, custom and k < 6
        end
    end)
end

if Stadium and AP and AP.stadiumView and HW and HW.shop and Hub.Halloween and Hub.Halloween.stadiumShop then
    words("Stadium_limit", PLACE_WORDS)
    words("Stadium_ulimit", UPGRADE_WORDS)
    words("Stadium_wave", { [0] = "Start" })
    words("Stadium_uwave", { [0] = "Start" })
    words("StadiumHordeWave", { [0] = "Never" })
    words("StadiumWallReserve", { [0] = "None" })
    words("StadiumBuyMax", { [0] = "No limit" })
    words("StadiumRing", { [0] = "Closest" })
    words("HalloweenShopKeep", { [0] = "None" })
    local auto = { "Auto Play", "StadiumOn" }
    tab("Stadium", {
        {
            name = "Play",
            switch = auto,
            build = function(page, T)
                local status = textLine(T, "Stadium Auto Play", "")
                hero(page, {
                    map = "heavens_arena",
                    title = "Heaven's Stadium",
                    sub = function()
                        return lib.Options.StadiumMode.Value
                    end,
                    state = stateOf("StadiumOn", "Auto Play", function()
                        return status and status.Text ~= "off" and (status.Text:gsub("^%l", string.upper))
                    end),
                    button = { "StadiumPlan", "Hide Plan", "Show Plan" },
                })
                choices(page, "StadiumMode", 5)
                local l, r = columns(page)
                card(l, "Floor and Group", { "StadiumHighest", "StadiumFloor", "StadiumGroup" })
                card(l, "In the Match", {
                    "StadiumDefenses",
                    "StadiumCharm",
                    "StadiumHeal",
                    "StadiumMoves",
                    "StadiumBoosts",
                    "StadiumHordeWave",
                    "StadiumHordeThen",
                })
                card(r, "Survival Walls", {
                    "StadiumFunnel",
                    "StadiumWalls",
                    "StadiumRepairWalls",
                    "StadiumWallReserve",
                    "StadiumBuyWalls",
                    "StadiumBuyMax",
                })
                card(r, "NPC Challenges", { "HalloweenChallenge", "HalloweenChallengeIds" })
                card(r, "Charms", { "StadiumAutoCharms", "StadiumCharmPreset", "StadiumDelCharms", "StadiumDelRarity" })
            end,
        },
        {
            name = "Team",
            switch = auto,
            build = function(page)
                unitCards(page)
                local l, r = columns(page)
                orderCard(l, "Place Order", Stadium.placeList)
                orderCard(r, "Upgrade Order", Stadium.upgradeList)
                local _, title = card(l, "", { "Stadium_limit", "Stadium_ulimit", "Stadium_wave", "Stadium_uwave" })
                onDraw(function()
                    local id = AP.slotUnit(Stadium.pickedUnit())
                    title.Text = id and Units[id] and Units[id].name or "Slot " .. Stadium.pickedUnit()
                end)
                card(r, "Upgrades", { "StadiumUpgrade", "StadiumMethod", "StadiumUpgradeOne", "StadiumRing" })
            end,
        },
        {
            name = "Shop",
            switch = { "Auto Buy", "HalloweenShop" },
            build = function(page)
                local shop, asked = Hub.Halloween.stadiumShop, false
                hero(page, {
                    map = "heavens_arena_lobby",
                    title = "Stadium Shop",
                    sub = "Paid with Arena Tickets",
                    state = stateOf("HalloweenShop", "Auto Buy", function()
                        return "Buys number 1 first, then 2, 3 ..."
                    end),
                })
                tiles(page, {
                    name = itemName,
                    price = function(id)
                        local p = HW.shop.price and HW.shop.price[id]
                        return p and thousands(p)
                    end,
                    on = function(id)
                        return HW.shop.items[id]
                    end,
                    set = function(id, on)
                        tick(HW.shop.items, id, on, "HalloweenShopItems", itemName(id))
                        HW.shop.items[id] = on -- false, not nil: nil means "never seen" and comes back ticked
                        Core.save_config()
                    end,
                    order = shop.order,
                    setOrder = shop.setOrder,
                })
                card(page, "Limits", { "HalloweenShopKeep" })
                onDraw(function()
                    if not asked and Hub.mode == "lobby" then
                        asked = true
                        task.spawn(function()
                            shop.readPrices()
                            refresh()
                        end)
                    end
                end)
            end,
        },
    })
end

-- ---- Summer ----
local Summer, SU = Hub.Summer, config.summer
local function teamRows(page)
    local teams = Summer.teams
    local function pick(id, slot)
        local col = Game.collection()
        if not col then
            return lib:Notify("Your units are still loading, try again in a moment", 4)
        end
        local owned, ids = D.copies(), {}
        for u in owned do
            if Units[u] then
                table.insert(ids, u)
            end
        end
        table.sort(ids, function(a, b)
            local x, y = Hub.Skins.score(owned[a]), Hub.Skins.score(owned[b])
            if x ~= y then
                return x > y
            end
            return a < b
        end)
        D.pickUnit({
            title = ("%s: slot %d"):format(id == "default" and "Default Team" or teams.name(id), slot),
            note = #ids .. " units, strongest first.",
            ids = ids,
            owned = owned,
            place = function(u)
                return table.find(SU.teams[id] or {}, u)
            end,
            done = function(u)
                SU.teams[id] = SU.teams[id] or {}
                SU.teams[id][slot] = u or "" -- "" and not nil, so the saved list has no holes
                teams.changed()
                Tabs.Summer:Show()
                refresh()
            end,
        })
    end
    for _, id in teams.ids do
        local f, edge = D.box(page, at(0, 0), UDim2.new(1, 0, 0, 50))
        f.LayoutOrder = nextOrder(page)
        D.text(f, at(14, 6), at(230, 20), id == "default" and "Default Team" or teams.name(id), 15)
        local sub = D.text(f, at(14, 27), at(260, 16), "", 11, D.DIM)
        local cells = {}
        for k = 1, 6 do
            cells[k] = { holder = clear(f, { Position = UDim2.new(1, -364 + (k - 1) * 46, 0, 4), Size = at(42, 42) }) }
            cells[k].set = D.cell(cells[k].holder, at(0, 0), 42, function()
                pick(id, k)
            end)
        end
        local sure = 0
        local b
        b = D.button(f, UDim2.new(1, -80, 0, 12), at(70, 26), "", D.GREY, function()
            if not SU.teams[id] then
                SU.teams[id] = table.clone(SU.teams.default or {})
            elseif os.clock() - sure > 3 then
                sure = os.clock()
                b.Text, b.BackgroundColor3 = "Sure?", D.RED
                task.delay(3, refresh)
                return
            else
                sure = 0
                SU.teams[id] = nil
            end
            teams.changed()
            refresh()
        end)
        b.TextSize = 12
        onDraw(function()
            local t, owned = SU.teams[id], D.copies()
            for k, c in cells do
                c.holder.Visible = t ~= nil
                if t then
                    c.set(t[k], nil, owned[t[k]])
                end
            end
            edge.Color, edge.Thickness = t and D.GREEN or Color3.new(), t and 2 or 1.5
            sub.Text = id == "default" and (t and "For every weather without its own team" or "Empty: the planner picks")
                or t and "Own team"
                or "Uses the Default Team"
            if os.clock() - sure > 3 then
                b.Text, b.BackgroundColor3 = t and "Clear" or "+ Team", D.GREY
            end
        end)
    end
end
if Summer and Summer.teams and SU and SU.merchant then
    words("SummerShopKeep", { [0] = "None" })
    words("SummerMerchantGems", { [0] = "None" })
    local auto = { "Auto Summer Hunt", "SummerHunt" }
    tab("Summer", {
        {
            name = "Play",
            switch = auto,
            build = function(page, T)
                local weather, plan = textLine(T, "Summer Hunt", "Weather:"), textLine(T, "Summer Hunt", "Plan:")
                hero(page, {
                    map = "golden_city",
                    title = "Summer Hunt",
                    sub = function()
                        return weather and weather.Text ~= "Weather: -" and weather.Text or "The weather shows here in the lobby"
                    end,
                    state = stateOf("SummerHunt", "Auto Summer Hunt", function()
                        return plan and plan.Text ~= "Plan: -" and plan.Text
                    end),
                })
                local l, r = columns(page)
                card(l, "When to Join", { "SummerStarfall", "SummerMM", "SummerRole" })
                card(l, "With Matchmaking", { "SummerFollow", "SummerFollowUnits", "SummerFollowWave" })
                card(r, "Cards", { choices(nil, "SummerCardMode", 3), "SummerStarCards", "SummerHpCap", "SummerSpeedCap" })
                local function custom()
                    return lib.Options.SummerCardMode.Value == "Custom"
                end
                card(
                    l,
                    "Custom Card Priority",
                    { "SummerCardPriorityList", buttonRow(T, "Custom Card Priority", "Reset Custom Priority") },
                    { when = custom, note = "Top card is picked first" }
                )
                card(
                    r,
                    "Weather Cards",
                    { "SummerWeatherPriorityList", buttonRow(T, "Custom Weather Card Priority", "Reset Weather Priority") },
                    { when = custom, note = "Among themselves" }
                )
            end,
        },
        {
            name = "Teams",
            switch = auto,
            build = function(page, T)
                local l, r = columns(page)
                card(l, "Saved Teams", { "SummerManual" }, { note = "Off: the planner picks" })
                card(r, "Fill", {
                    buttonRow(T, "Weather Teams", "Fill Teams from Planner (double-click)"),
                    buttonRow(T, "Weather Teams", "Use My Equipped Team"),
                })
                teamRows(page)
            end,
        },
        {
            name = "Shop",
            switch = { "Auto Buy", "SummerMerchantBuy" },
            build = function(page)
                hero(page, {
                    map = "namek_summer",
                    title = "Summer Merchant",
                    sub = "Gems to pearls first, then the pearl items",
                    state = stateOf("SummerMerchantBuy", "Auto Buy", function()
                        return "Buys while you are in the lobby"
                    end),
                })
                tiles(page, {
                    ids = function()
                        local ids = {}
                        for id in SU.merchant.known do
                            table.insert(ids, id)
                        end
                        table.sort(ids)
                        return ids
                    end,
                    name = Summer.merchantName,
                    price = function(id)
                        local p = SU.merchant.price and SU.merchant.price[id]
                        return p and (p:gsub("(%d%d)000 ", "%1k ")) -- "10000 pearls" does not fit
                    end,
                    on = function(id)
                        return SU.merchant.items[id]
                    end,
                    set = function(id, on)
                        tick(SU.merchant.items, id, on, "SummerMerchantItems", Summer.merchantName(id))
                    end,
                })
                local l, r = columns(page)
                card(l, "Summer Banner", { "SummerShopStars", "SummerShopKeep", "SummerSellSkins", "SummerSellRarity" })
                card(r, "Limits", { "SummerMerchantGems" })
                card(r, "Bingo", { "SummerBingo" })
            end,
        },
        {
            name = "Skins",
            switch = auto,
            build = function(page, T)
                hero(page, {
                    map = "7ds_summer",
                    title = "Summer Skins",
                    sub = "Puts each skin you own on your best copy of its unit",
                    state = function()
                        return "Works in the lobby"
                    end,
                })
                card(
                    page,
                    "Skins",
                    { "SkinsAll", buttonRow(T, "Summer Skins", "Show Plan"), buttonRow(T, "Summer Skins", "Equip Summer Skins") }
                )
            end,
        },
    })
end

-- ---- Misty ----
local Misty, MI = Hub.Misty, config.misty
if Misty and Misty.shop and MI then
    words("MistyKeep", { [0] = "None" })
    local auto = { "Auto Join Village", "JoinMisty" }
    local prices = Game.data("GameplaySettings").DEFENSE_PRICES or {}
    tab("Misty", {
        {
            name = "Play",
            switch = auto,
            build = function(page)
                hero(page, {
                    map = "swordsmith_night",
                    title = "Misty Village",
                    sub = function()
                        return lib.Options.JoinMistyStage.Value
                    end,
                    state = stateOf("JoinMisty", "Auto Join Village", function()
                        local why = Hub.Plan and Hub.Plan.reason and Hub.Plan.reason("Misty Village")
                        return why or "Joins when its turn comes in your plan"
                    end),
                })
                choices(page, "JoinMistyStage", 5)
                local l, r = columns(page)
                card(l, "Village Stages", {
                    "JoinMistyLeave",
                    "JoinMistyFallback",
                    "JoinMistyMM",
                    "JoinMistyIdol",
                    "JoinMistyIdolSlot",
                    "JoinMistySkip",
                })
                card(r, "Misty Tower", { "JoinTowerReplay", "JoinTowerFloor", "JoinTowerMM" }, { switch = "JoinTower", map = "swordsmith" })
            end,
        },
        {
            name = "Village",
            switch = auto,
            build = function(page, T)
                local l, r = columns(page)
                card(l, "Forge", {
                    textLine(T, "Village Forge", "Forge:"),
                    "MistyFeed",
                    "MistySell",
                    "MistyUpgradeSpeed",
                    "MistyUpgradeQuality",
                    "MistyUpgradeFirst",
                })
                card(l, "Evolve Materials", { "MistyCraft" })
                card(r, "Defenses", {
                    "MistyEquip",
                    "MistyRepair",
                    "MistyPlace",
                    "MistyPlaceTraps",
                    "MistyPlaceShrines",
                    "MistyPlaceDay",
                })
                card(r, "Which Defenses per Stage", { "MistyDef_day", "MistyDef_night", "MistyDef_blood", "MistyDef_tower" })
            end,
        },
        {
            name = "Shop",
            switch = { "Auto Buy", "MistyBuy" },
            build = function(page)
                hero(page, {
                    map = "swordsmith",
                    title = "Village Shop",
                    sub = "Paid with Scarlet Ore, opens after a Day Stage win",
                    state = stateOf("MistyBuy", "Auto Buy", function()
                        return "Buys one Defense from your list each time"
                    end),
                })
                local grid = lib.Options.MistyBuyGrid
                grid.Row.LayoutOrder, grid.Row.Parent = nextOrder(page), page
                grid:SetHeight(math.ceil(#Misty.shop.ids / PER_ROW) * (TILE.Y + 6) + 30)
                grid.Instance.Size, grid.Instance.BackgroundTransparency = UDim2.fromScale(1, 1), 1
                tiles(grid.Instance, {
                    ids = function()
                        return Misty.shop.ids
                    end,
                    name = function(id)
                        return (itemName(id):gsub("%s*%b()", ""))
                    end,
                    price = function(id)
                        local p = Items[id] and prices[Items[id].rarity]
                        return p and thousands(p) .. " ore"
                    end,
                    on = function(id)
                        return MI.buyList[id]
                    end,
                    set = function(id, on)
                        MI.buyList[id] = on or nil
                        Core.save_config()
                    end,
                    text = function(id)
                        return Misty.shop.text[id] or ""
                    end,
                })
                card(page, "Scarlet Ore", { "MistyOrePriority", "MistyKeep" })
            end,
        },
    })
end

-- ---- Halloween ----
if Hub.Halloween and HW and HW.candy then
    words("HalloweenBannerKeep", { [0] = "None" })
    words("HalloweenCandyKeep", { [0] = "None" })
    local sale = Game.data("ItemsForSaleEvent")
    local function cost(id)
        local rc = sale[id] and sale[id].resource_cost
        return rc and rc.amount or 0
    end
    tab("Halloween", {
        {
            name = "Shop",
            switch = { "Auto Summon", "HalloweenBanner" },
            build = function(page)
                hero(page, {
                    map = "lobby_halloween",
                    title = "Halloween",
                    sub = "Banner and Candy Shop",
                    state = stateOf("HalloweenBanner", "Auto Summon", function()
                        local keep = lib.Options.HalloweenBannerKeep.Value
                        return keep > 0 and ("Summons while you have more than %s Candies"):format(thousands(keep))
                            or "Summons with every Candy you have"
                    end),
                })
                local l, r = columns(page)
                card(l, "Banner", { "HalloweenBannerKeep", "HalloweenSellSkins", "HalloweenSellRarity" })
                card(r, "Candy Shop", { "HalloweenCandy", "HalloweenCandyKeep" })
                tiles(page, {
                    ids = function()
                        local ids = {}
                        for id in HW.candy.known do
                            table.insert(ids, id)
                        end
                        table.sort(ids)
                        return ids
                    end,
                    name = itemName,
                    price = function(id)
                        return thousands(cost(id))
                    end,
                    on = function(id)
                        return HW.candy.items[id]
                    end,
                    set = function(id, on)
                        tick(HW.candy.items, id, on, "HalloweenCandyItems", ("%s (%d)"):format(itemName(id), cost(id)))
                    end,
                })
            end,
        },
        {
            name = "Skins",
            switch = { "Auto Equip", "HalloweenEquip" },
            build = function(page, T)
                hero(page, {
                    map = "morioh_halloween",
                    title = "Halloween Skins",
                    sub = "Puts each skin you own on your best copy of its unit",
                    state = stateOf("HalloweenEquip", "Auto Equip", function()
                        return "Works in the lobby"
                    end),
                })
                card(page, "Skins", {
                    "HalloweenEquipAll",
                    buttonRow(T, "Halloween Skins", "Show Plan"),
                    buttonRow(T, "Halloween Skins", "Equip Halloween Skins"),
                })
            end,
        },
    })
end

task.spawn(function()
    while not lib.Unloaded do
        task.wait(2)
        refresh()
    end
end)
return {}

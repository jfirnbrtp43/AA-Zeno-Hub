-- Shared visual widgets (docs/features/ui-kit.md).
-- Kit.rankList: a ranked list with a number badge, the name, an optional counter and up / down arrows.
-- Kit.unitPicture / Kit.savedPicture: the game's own picture of a unit, and the saved PNG for when the game cannot draw it.
local Hub = ...
local Core = Hub.Core
local Kit = {}

local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in props do
        o[k] = v
    end
    o.Parent = parent
    return o
end

-- Calls into the game's GUIService code lower this thread's identity (every UI call after it failed with "lacking capability Plugin", 2026-11-17),
-- so every such call is wrapped.
function Kit.keepIdentity(fn, ...)
    local ident = getthreadidentity and getthreadidentity() or 8
    local res = table.pack(pcall(fn, ...))
    if setthreadidentity then
        pcall(setthreadidentity, math.max(ident, 8))
    end
    return table.unpack(res, 1, res.n)
end

-- The game's GUIService, or nil: in a match it is not there yet right after the hub loads, so every call looks again.
local GUI
function Kit.gui()
    if not GUI then
        Kit.keepIdentity(function()
            GUI = Hub.Game.loader().load_client_service(script, "GUIService")
        end)
    end
    return GUI
end

-- The game's own unit picture widget (GUIService.make_unit_frame: ImageButton with a ViewportFrame and the rarity frame), stripped of its extras.
-- Returns the button and whether it is the game's gray "unselected_unit" placeholder (no model on the client).
-- owned: the player's copy, for its skin (a skinned unit's plain model is not on the client in a match).
function Kit.unitPicture(id, owned)
    local g = Kit.gui()
    if not g then
        return nil, true
    end
    local ok, f = Kit.keepIdentity(g.make_unit_frame, id, 0, nil, owned or {}, true, { hide_extra_info = true, _from_moving_ui = true })
    if not (ok and typeof(f) == "Instance") then
        return nil, true
    end
    for _, k in f:GetChildren() do
        if k:IsA("UIScale") or k:IsA("UIAspectRatioConstraint") then
            k:Destroy()
        end
    end
    for _, n in { "TradeIcon", "BlackedOut", "EquippedList", "LockIcon", "Cost", "SellIcon", "FuseIcon", "EvolveArrow", "NEW", "name" } do
        local o = f:FindFirstChild(n)
        if o then
            o.Visible = false
        end
    end
    f.AutoButtonColor = false
    local view = f:FindFirstChild("View", true)
    local wm = view and view:FindFirstChildWhichIsA("WorldModel")
    local model = wm and wm:FindFirstChildWhichIsA("Model")
    return f, not model or model.Name == "unselected_unit"
end

-- Saved pictures (Data/unit_icons/<unit>.png, cropped from a screenshot on an account that owns the unit): shown where the game cannot draw the unit
-- (a unit this account does not own, or a match that has not loaded the model yet). Returns the image, or nil.
local saved = {}
function Kit.savedPicture(id)
    if saved[id] == nil then
        saved[id] = false
        pcall(function()
            local path = Core.paths.data .. "/unit_icons/" .. id .. ".png"
            if isfile(path) then
                saved[id] = getcustomasset(path)
            end
        end)
    end
    return saved[id] or nil
end

-- ---- pieces of the drawn tabs (Dungeon, Plan, Joiner) ---------------------------------------------------------------------------------------------
do
    local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new()
    local ROW, DARK, LINE, DIM =
        Color3.fromRGB(38, 30, 58), Color3.fromRGB(24, 18, 38), Color3.fromRGB(95, 82, 130), Color3.fromRGB(184, 176, 204)
    local GREEN, RED = Color3.fromRGB(30, 170, 85), Color3.fromRGB(190, 55, 60)
    local function round(o, r, line, th)
        new("UICorner", { CornerRadius = UDim.new(0, r) }, o)
        return new("UIStroke", { Color = line or BLACK, Thickness = th or 1.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, o)
    end
    local function box(parent, pos, size, color, line, r)
        local f = new("Frame", { Position = pos, Size = size, BackgroundColor3 = color or ROW, BorderSizePixel = 0 }, parent)
        return f, round(f, r or 8, line)
    end
    local function text(parent, pos, size, str, px, color, align)
        return new("TextLabel", {
            Position = pos,
            Size = size,
            BackgroundTransparency = 1,
            Text = str,
            TextSize = px,
            TextColor3 = color or WHITE,
            FontFace = Hub.UI.Library.Scheme.Font,
            TextXAlignment = align or Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
            ZIndex = 3,
        }, parent)
    end
    local function button(parent, pos, size, str, color, fn)
        local b = new("TextButton", {
            Position = pos,
            Size = size,
            BackgroundColor3 = color,
            Text = str,
            TextSize = 14,
            TextColor3 = WHITE,
            FontFace = Hub.UI.Library.Scheme.Font,
            AutoButtonColor = true,
            BorderSizePixel = 0,
        }, parent)
        round(b, 8)
        b.MouseButton1Click:Connect(fn)
        return b
    end
    -- State in words as well as colour.
    local function switch(parent, pos, get, set, onColor, offColor)
        local b
        local function draw()
            b.Text, b.BackgroundColor3 = get() and "ON" or "OFF", get() and (onColor or GREEN) or offColor or RED
        end
        b = button(parent, pos, UDim2.fromOffset(50, 24), "", RED, function()
            set(not get())
            draw()
        end)
        draw()
        return draw
    end
    -- unit id -> the best owned copy (its skin is what the picture shows)
    local function copies()
        local col, out = Hub.Game.collection(), {}
        for _, o in col and col.owned_units or {} do
            local cur = out[o.unit_id]
            if not cur or Hub.Skins.score(o) > Hub.Skins.score(cur) then
                out[o.unit_id] = o
            end
        end
        return out
    end
    -- A square that shows a unit, or a "+" while it is empty. set(id, color, copy) redraws only what changed.
    local function cell(parent, pos, size, onClick)
        local f, line = box(parent, pos, UDim2.fromOffset(size, size), DARK, LINE, 7)
        local plus = text(f, UDim2.fromOffset(0, 0), UDim2.fromScale(1, 1), "+", math.floor(size * 0.5), DIM, Enum.TextXAlignment.Center)
        if onClick then
            local hit = new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", ZIndex = 10 }, f)
            hit.MouseButton1Click:Connect(onClick)
        end
        local shown, picture
        return function(id, color, copy)
            id = id ~= "" and id or nil
            plus.TextColor3, line.Color = color or DIM, not id and color or LINE
            if id and id == shown and picture then
                return
            end
            if picture then
                picture:Destroy()
            end
            shown, picture, plus.Text = id, nil, id and "" or "+"
            if not id then
                return
            end
            local pic, missing = Kit.unitPicture(id, copy)
            local saved = (missing or not pic) and Kit.savedPicture(id)
            if saved then
                if pic then
                    pic:Destroy()
                end
                pic = new("ImageLabel", { Image = saved, BackgroundTransparency = 1, ScaleType = Enum.ScaleType.Fit }, f)
            end
            if pic then
                for _, d in pic:GetDescendants() do
                    if d:IsA("TextLabel") then
                        d.Visible = false
                    end
                end
                pic.AnchorPoint, pic.Position, pic.Size, pic.Visible = Vector2.zero, UDim2.fromOffset(0, 0), UDim2.fromScale(1, 1), true
                pic.Parent = f
            else
                plus.Text = "?"
            end
            if missing and not saved then
                picture, shown = pic, nil -- the model was not there yet: drawn again next time
            else
                picture = pic
            end
        end
    end
    -- The game's scenic picture of a map, cropped to fill. set(map, dark) changes it; fade = transparency from left to right { from, to }.
    local function mapPicture(parent, r, fade)
        local i = new("ImageLabel", {
            Size = UDim2.fromScale(1, 1),
            ScaleType = Enum.ScaleType.Crop,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
        }, parent)
        new("UICorner", { CornerRadius = UDim.new(0, r) }, i)
        if fade then
            new("UIGradient", { Transparency = NumberSequence.new(fade[1], fade[2]) }, i)
        end
        return function(map, dark)
            local ok, image = pcall(function()
                return game:GetService("ReplicatedStorage").packages.assets.MapIcons[map].main.Image
            end)
            i.Image = ok and image or ""
            i.ImageColor3 = dark and Color3.fromRGB(120, 115, 135) or WHITE
        end
    end
    -- black edge, for text on a picture
    local function over(label)
        new("UIStroke", { Color = BLACK, Thickness = 1.5 }, label)
        return label
    end
    -- The six units of a saved team. set(units): a list of owned uuids (Joiner.teamUnits), nil = all empty.
    local function teamCells(parent, pos, size, gap)
        local cells = {}
        for i = 1, 6 do
            cells[i] = cell(parent, pos + UDim2.fromOffset((i - 1) * (size + gap), 0), size)
        end
        return function(units)
            local col = Hub.Game.collection()
            for i, set in cells do
                local o = units and units[i] and col and col.owned_units[units[i]]
                set(o and o.unit_id or nil, nil, o or nil)
            end
        end
    end
    -- A searchable grid of units over the window. o = { title, note, ids, owned = copies(), place(id) -> its number now or nil, done(id or nil) }
    local MAX_CELLS = 120
    local function pickUnit(o)
        local shown = true
        local function name(id)
            local d = Hub.Game.data("Units")[id]
            return d and d.name or id
        end
        Hub.UI.Library:ShowPage(o.title, o.note, function(holder)
            local bar = new("Frame", { Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1, LayoutOrder = 1 }, holder)
            local search = new("TextBox", {
                Position = UDim2.fromOffset(1, 2),
                Size = UDim2.new(1, -130, 0, 28),
                BackgroundColor3 = ROW,
                TextColor3 = WHITE,
                FontFace = Hub.UI.Library.Scheme.Font,
                TextSize = 14,
                PlaceholderText = "Search units",
                PlaceholderColor3 = DIM,
                Text = "",
                ClearTextOnFocus = false,
                BorderSizePixel = 0,
            }, bar)
            round(search, 8)
            button(bar, UDim2.new(1, -121, 0, 2), UDim2.fromOffset(120, 28), "Leave Empty", RED, function()
                o.done(nil)
            end)
            local grid = new(
                "Frame",
                { Size = UDim2.fromScale(1, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = 2 },
                holder
            )
            new("UIGridLayout", {
                CellSize = UDim2.fromOffset(86, 96),
                CellPadding = UDim2.fromOffset(6, 6),
                SortOrder = Enum.SortOrder.LayoutOrder,
            }, grid)
            local made = {}
            local function fits(id)
                return name(id):lower():find(search.Text:lower(), 1, true) ~= nil
            end
            search:GetPropertyChangedSignal("Text"):Connect(function()
                for id, f in made do
                    f.Visible = fits(id)
                end
            end)
            task.spawn(function() -- a few pictures per frame, so opening the page does not freeze the game
                for i = 1, math.min(#o.ids, MAX_CELLS) do
                    if not shown or Hub.UI.Library.Unloaded then
                        return
                    end
                    local id = o.ids[i]
                    local place = o.place(id)
                    local f = new("Frame", { BackgroundTransparency = 1, LayoutOrder = i }, grid)
                    f.Visible = fits(id)
                    cell(f, UDim2.fromOffset(8, 2), 70, function()
                        o.done(id)
                    end)(id, nil, o.owned[id])
                    text(
                        f,
                        UDim2.fromOffset(0, 74),
                        UDim2.fromOffset(86, 18),
                        (place and place .. ". " or "") .. name(id),
                        11,
                        place and Color3.fromRGB(255, 184, 60) or WHITE,
                        Enum.TextXAlignment.Center
                    )
                    made[id] = f
                    if i % 6 == 0 then
                        task.wait()
                    end
                end
            end)
        end, function()
            shown = false
        end, "Back")
    end
    -- The game's own picture of an item (model and rarity frame) filling `parent`; nil while the game's picture code is not loaded.
    local function itemPicture(parent, id)
        local g = Kit.gui()
        if not g then
            return nil
        end
        local ok, f = Kit.keepIdentity(g.make_item_frame, id)
        if not (ok and typeof(f) == "Instance") then
            return nil
        end
        for _, d in f:GetDescendants() do
            if d:IsA("TextLabel") or d.Name == "BlackedOut" and d:IsA("GuiObject") then
                d.Visible = false
            end
        end
        for _, k in f:GetChildren() do
            if k:IsA("UIScale") or k:IsA("UIAspectRatioConstraint") then
                k:Destroy()
            end
        end
        f.AnchorPoint, f.Position, f.Size, f.Visible = Vector2.zero, UDim2.new(), UDim2.fromScale(1, 1), true
        f.Parent = parent
        return f
    end
    local function portrait(parent, pos, size, unit, click)
        local at = UDim2.fromOffset
        local frame, edge = box(parent, pos, at(size, size), DARK, LINE, 8)
        cell(frame, at(2, 2), size - 4, click)(unit.unit_id, nil, unit)
        return function(active)
            edge.Color, edge.Thickness = active and WHITE or LINE, active and 2.5 or 1
        end
    end
    local function field(parent, y, title, value, color, item)
        local at = UDim2.fromOffset
        local row = box(parent, at(8, y), UDim2.new(1, -16, 0, 54), ROW, LINE, 7)
        local x = 10
        if item and itemPicture(box(row, at(6, 6), at(42, 42), DARK, LINE, 6), item) then
            x = 56
        end
        text(row, at(x, 4), UDim2.new(1, -x-6, 0, 17), title, 11, DIM)
        local label = text(row, at(x, 20), UDim2.new(1, -x-6, 0, 31), value, 13, color)
        label.TextWrapped = true
    end
    Kit.draw = {
        portrait = portrait,
        field = field,
        pickUnit = pickUnit,
        itemPicture = itemPicture,
        new = new,
        round = round,
        box = box,
        text = text,
        button = button,
        switch = switch,
        copies = copies,
        cell = cell,
        mapPicture = mapPicture,
        over = over,
        teamCells = teamCells,
        WHITE = WHITE,
        ROW = ROW,
        DARK = DARK,
        LINE = LINE,
        DIM = DIM,
        GREEN = GREEN,
        RED = RED,
        GREY = Color3.fromRGB(74, 66, 98),
        PURPLE = Color3.fromRGB(140, 70, 225),
        AMBER = Color3.fromRGB(255, 184, 60),
        MINT = Color3.fromRGB(150, 255, 185),
    }
end

-- o.items   = { { key, text } ... } (every row that can exist)
-- o.get()   -> keys in priority order (first = top); keys missing from it are appended in item order
-- o.set(keys)
-- o.counter = optional { min, max, get(key), set(key, v), none = text shown for 0 } shown as  - N +  on every row
-- o.allowed = optional { get(key), set(key, on) }: an ON / OFF button at the end of every row
function Kit.rankList(lib, box, id, o)
    local S = lib.Scheme
    local byKey = {}
    for _, it in o.items do
        byKey[it.key] = it
    end
    local frame = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
    new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, frame)
    local rows, L, find = {}, {}, ""

    local function order()
        local out, seen = {}, {}
        for _, k in o.get() or {} do
            if byKey[k] and not seen[k] then
                seen[k] = true
                out[#out + 1] = k
            end
        end
        for _, it in o.items do
            if not seen[it.key] then
                out[#out + 1] = it.key
            end
        end
        return out
    end
    local function small(parent, text, x)
        return new(
            "TextButton",
            {
                AnchorPoint = Vector2.new(1, 0.5),
                Position = UDim2.new(1, x, 0.5, 0),
                Size = UDim2.fromOffset(18, 18),
                Text = text,
                TextSize = 14,
                FontFace = S.Font,
                TextColor3 = S.FontColor,
                BackgroundColor3 = S.OutlineColor,
                AutoButtonColor = false,
                BorderSizePixel = 0,
            },
            parent
        )
    end
    local function arrow(text, x, parent)
        return new(
            "TextButton",
            {
                Size = UDim2.fromOffset(22, 22),
                AnchorPoint = Vector2.new(1, 0.5),
                Position = UDim2.new(1, x, 0.5, 0),
                Text = text,
                TextSize = 14,
                BackgroundTransparency = 1,
                TextColor3 = S.FontColor,
                FontFace = S.Font,
            },
            parent
        )
    end

    -- Move the row at k to position to (the rows in between shift by one).
    local function moveTo(k, to)
        local keys = order()
        to = math.clamp(math.floor(to), 1, #keys)
        if to == k then
            return L.refresh()
        end
        table.insert(keys, to, table.remove(keys, k))
        o.set(keys)
        L.refresh()
    end
    -- Arrow: one step; Shift: five; Ctrl: straight to the top / bottom (a 40-row list is slow one step at a time).
    local UIS = game:GetService("UserInputService")
    local function move(k, dir)
        local step = 1
        if UIS:IsKeyDown(Enum.KeyCode.LeftShift) or UIS:IsKeyDown(Enum.KeyCode.RightShift) then
            step = 5
        end
        if UIS:IsKeyDown(Enum.KeyCode.LeftControl) or UIS:IsKeyDown(Enum.KeyCode.RightControl) then
            step = 1e6
        end
        moveTo(k, k + dir * step)
    end
    local side = o.allowed and -70 or 0 -- room for the ON / OFF button
    local wide = o.counter and o.counter.none and 62 or 18 -- room for the number, or for the word in its place
    local reserve = 60 - side + (o.counter and 58 + wide or 0)
    for k, it in o.items do
        local r = { k = k }
        r.frame = new("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = S.MainColor, LayoutOrder = k }, frame)
        new("UICorner", { CornerRadius = UDim.new(0, 8) }, r.frame)
        -- The number is a box: type where the card should go and press Enter (it jumps there, the rows in between shift).
        r.num = new(
            "TextBox",
            {
                Size = UDim2.fromOffset(22, 22),
                Position = UDim2.new(0, 5, 0.5, -11),
                BackgroundColor3 = S.OutlineColor,
                TextColor3 = S.FontColor,
                TextSize = 13,
                FontFace = S.Font,
                ClearTextOnFocus = true,
                PlaceholderText = "",
                BorderSizePixel = 0,
            },
            r.frame
        )
        new("UICorner", { CornerRadius = UDim.new(0, 6) }, r.num)
        r.num.FocusLost:Connect(function()
            local n = tonumber(r.num.Text)
            if n and r.k and rows[r.k] == r then
                moveTo(r.k, n)
            else
                L.refresh()
            end
        end)
        r.name = new(
            "TextLabel",
            {
                Position = UDim2.fromOffset(36, 0),
                Size = UDim2.new(1, -(36 + reserve), 1, 0),
                BackgroundTransparency = 1,
                Text = it.text,
                TextColor3 = S.FontColor,
                TextSize = 14,
                TextScaled = true,
                FontFace = S.Font,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextTruncate = Enum.TextTruncate.AtEnd,
            },
            r.frame
        )
        -- a narrow window shrinks the name (down to 9) before it is cut short
        new("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 9 }, r.name)
        r.up, r.down = arrow("^", side - 30, r.frame), arrow("v", side - 6, r.frame)
        if o.counter then
            local c = o.counter
            r.minus, r.plus = small(r.frame, "-", side - 74 - wide), small(r.frame, "+", side - 54)
            new("UICorner", { CornerRadius = UDim.new(0, 5) }, r.minus)
            new("UICorner", { CornerRadius = UDim.new(0, 5) }, r.plus)
            r.val = new(
                "TextLabel",
                {
                    AnchorPoint = Vector2.new(1, 0.5),
                    Position = UDim2.new(1, side - 74, 0.5, 0),
                    Size = UDim2.fromOffset(wide, 18),
                    BackgroundTransparency = 1,
                    TextColor3 = S.FontColor,
                    TextSize = 13,
                    FontFace = S.Font,
                },
                r.frame
            )
            r.minus.MouseButton1Click:Connect(function()
                c.set(r.key, math.max(c.min, c.get(r.key) - 1))
                L.refresh()
            end)
            r.plus.MouseButton1Click:Connect(function()
                c.set(r.key, math.min(c.max, c.get(r.key) + 1))
                L.refresh()
            end)
        end
        if o.allowed then
            r.allowed = Kit.draw.switch(r.frame, UDim2.new(1, -56, 0.5, -12), function()
                return r.key ~= nil and o.allowed.get(r.key)
            end, function(v)
                o.allowed.set(r.key, v)
                L.refresh()
            end, nil, Kit.draw.GREY)
        end
        r.up.MouseButton1Click:Connect(function()
            move(r.k, -1)
        end)
        r.down.MouseButton1Click:Connect(function()
            move(r.k, 1)
        end)
        rows[k] = r
    end
    function L.refresh()
        local keys = order()
        local n = #keys
        for i, key in keys do
            local r, it = rows[i], byKey[key]
            r.key = key
            r.num.Text = tostring(i)
            r.name.Text = it.text
            r.up.Visible, r.down.Visible = i > 1, i < n
            if r.val then
                local v = o.counter.get(key)
                r.val.Text = v == 0 and o.counter.none or tostring(v)
            end
            if r.allowed then
                r.allowed()
                r.name.TextColor3 = o.allowed.get(key) and S.FontColor or Kit.draw.DIM
            end
            r.frame.Visible = find == "" or it.text:lower():find(find, 1, true) ~= nil
        end
    end
    function L.filter(text) -- only the rows with this (lower case) text in their name
        find = text
        L.refresh()
    end
    box:AddUIPassthrough(id, { Instance = frame, Height = #o.items * 34 })
    L.refresh()
    return L
end

return Kit

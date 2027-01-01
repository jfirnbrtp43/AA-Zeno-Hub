-- Units tab (docs/features/units-tab.md): a grid of unit pictures on the left, your team first, ON / OFF on each card (picked by the user from two
-- mockups, 2027-01-01); the selected unit's page on the right with a header (picture, name, tagline, whether the account owns it), what its special ability does (text) and its options. Other modules put their controls on a unit's page
-- with Hub.Units.box(id). To add a unit: one entry in ENTRIES (its page appears at once; the module that owns the feature adds the controls).
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local Units = {}

local UI = Hub.UI
if not (UI and UI.Tabs.Units) then
    return Units
end -- safe mode (no window): Units.box returns nil and callers use their old box

local Kit = Hub.UIKit
local defs = Game.data("Units")
local lib = UI.Library
local S = lib.Scheme
local D = Kit.draw

-- id = the game's unit id (the picture comes from it), title = page name when the game's name is not the one to show, tag = the line under the name,
-- toggle = its main switch when that is not AbilitySmart_<id>, parts = the units that make it (in the team when all of them are), status = replaces the owned / not owned line (for a unit nobody owns: it only exists in a match), look = the unit whose picture is shown instead.
local ENTRIES = {
    { id = "erwin", tag = "Buff chain", text = "Casts a team damage buff. Smart casts four copies in a chain to keep it up." },
    { id = "wendy", tag = "Buff chain", text = "Casts a team buff. Smart casts four copies in a chain to keep it up." },
    { id = "leafa_evolved", tag = "Buff chain", text = "Casts a team buff. Smart casts four copies in a chain to keep it up." },
    {
        id = "kisuke_evolved",
        tag = "Team buff",
        text = "Buffs every unit for 30 s: +20% range, 10% faster attacks. Smart casts a copy as soon as the buff ends.",
    },
    { id = "homura_evolved", tag = "Time stop", text = "Stops time. Smart takes turns between copies while enemies are in range." },
    {
        id = "rukia_bankai_evolved",
        tag = "Freeze meter",
        text = "Freezes enemies while on, until her meter runs out. Smart keeps one copy on at a time.",
    },
    {
        id = "femto_egg",
        tag = "Sacrifice",
        text = "Sacrifices every unit in his range and ascends once they cost 100k yen. Smart feeds him the buff unit you have equipped, and Auto Play keeps everyone else out of his range.",
    },
    {
        id = "megumin_evolved",
        tag = "Nuke",
        text = "Picks where she attacks. Smart sets it to her own spot as soon as she is placed, and again whenever it is off cooldown.",
    },
    {
        id = "vegito",
        look = "goku_ssj3_evolved",
        parts = { "goku_ssj3_evolved", "vegeta_majin_evolved" },
        toggle = "AutoPlayFuse",
        title = "Vegito (Fusion)",
        tag = "Fusion",
        status = "Made in a match by fusing Carrot and Vego",
        text = "Fuses Carrot and Vego. Auto Fuse casts the fusion on the better one; Auto Upgrade does the upgrading.",
    },
    {
        id = "buddha_evolved",
        tag = "Weapon forms",
        text = "From upgrade 3 his ability switches his weapon: Staff attacks every 3.4 s, Scythe is 1.5x slower, Sword hits 50% harder and reaches 50% further but is 2x slower. Smart keeps every copy in the weapon you pick.",
    },
    {
        id = "enel_evolved",
        tag = "Storm Ark",
        text = "Calls the Storm Ark, a ship that fights beside him (one at a time, 60 s cooldown). Smart casts it as soon as he is placed and again whenever the ship is gone.",
    },
    {
        id = "megumi2_evolved",
        tag = "Ritual",
        text = "At upgrade 8 his ability sacrifices him and summons the Holy Warlord, one at a time. Smart casts it, picks the Warlord's mode and his adaptations.",
    },
    { id = "marco_evolved", toggle = "PhoenixReincarnate", tag = "Reincarnation", text = "Sold at max upgrade he is reborn: every Phoenix placed after that hits 50% harder. Smart does this only in matches long enough to pay it back, and plays him normally in the others." },
}

local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in props do
        o[k] = v
    end
    o.Parent = parent
    return o
end
local function nameOf(e)
    return e.title or (defs[e.id] and defs[e.id].name) or e.id
end
local function shortName(e)
    return (nameOf(e):gsub("%s*%b()", ""))
end

local tab = UI.Tabs.Units
local GRIDW = 396
tab.Sides[1].Visible = false
tab.Sides[2].Position, tab.Sides[2].Size = UDim2.fromOffset(GRIDW + 8, 0), UDim2.new(1, -GRIDW - 8, 1, 0)

-- Which unit ids the account owns (the game only has the models of those on the client).
local owned = {}
local function refreshOwned()
    local col
    local pd = Game.profile()
    col = pd and pd.collection
    if not col then
        Kit.keepIdentity(function()
            col = Kit.gui().session.collection.collection_profile_data
        end)
    end
    if not col then
        return
    end
    local out = {}
    for _, u in col.owned_units do
        out[u.unit_id] = true
    end
    owned = out
end
pcall(refreshOwned)

local holder = new("ScrollingFrame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = UDim2.new(0, GRIDW, 1, 0),
    CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    ScrollingDirection = Enum.ScrollingDirection.Y,
    ScrollBarThickness = 3,
    ScrollBarImageColor3 = S.AccentColor,
}, tab.Frame)
new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, holder)
new("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 6) }, holder)
local function section(title, order)
    local head = D.text(holder, UDim2.new(), UDim2.new(1, 0, 0, 20), title, 14)
    head.LayoutOrder = order
    local grid = new(
        "Frame",
        { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = order + 1 },
        holder
    )
    new("UIGridLayout", { CellSize = UDim2.fromOffset(89, 89), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder }, grid)
    return { head = head, grid = grid }
end
local teamPart, restPart = section("In your team now", 1), section("All other units", 3)

local pages, cells, heroes, selected = {}, {}, {}, nil

local function buildPicture(e)
    local ok, owned = pcall(D.copies) -- the skin you use; not known yet while the hub loads
    return Kit.unitPicture(e.look or e.id, ok and owned[e.look or e.id] or nil)
end
local function iconButton(e)
    local image = Kit.savedPicture(e.look or e.id)
    if not image then
        return nil
    end
    local b = new("ImageButton", { Image = image, ScaleType = Enum.ScaleType.Fit, BackgroundColor3 = S.MainColor, AutoButtonColor = false })
    new("UICorner", { CornerRadius = UDim.new(0, 8) }, b)
    return b
end

-- Grid cell: picture, name bar, outline that lights up on hover and stays lit when selected.
local cards = {} -- id -> { frame, badge, on }
local placeholders = {} -- id -> true while the cell still shows the placeholder (or a saved picture) instead of the game's own
local function paint(id)
    local line = cells[id]
    if line then
        line.Thickness = id == selected and 3 or 2
        line.Color = id == selected and D.WHITE or cards[id].on and D.GREEN or S.OutlineColor
    end
end
local function makeCell(e, order, built, builtPlaceholder)
    local f, placeholder = built, builtPlaceholder
    if not built then
        f, placeholder = buildPicture(e)
    end
    if not f or placeholder then
        local ic = iconButton(e)
        if ic then
            if f then
                f:Destroy()
            end
            f = ic
        end
    end
    if not f then
        f = new("TextButton", { Text = "", BackgroundColor3 = S.MainColor })
        new("UICorner", { CornerRadius = UDim.new(0, 8) }, f)
    end
    f.Name, f.LayoutOrder = e.id, order
    for _, d in f:GetDescendants() do
        if d:IsA("TextLabel") then
            d.Visible = false -- a level without a number
        end
    end
    -- the game's evolved glow (the colored halo its own frames get): Mythic and Secret units, and whatever the game itself counts as evolved
    local def, gui = defs[e.look or e.id], Kit.gui()
    if
        gui
        and def
        and (def.rarity == "Mythic" or def.rarity == "Secret" or select(2, Kit.keepIdentity(gui._is_unit_evolved, def)) == true)
    then
        local old = f:FindFirstChild("EvolvedGlow")
        if old then
            old.Visible = true
        else
            Kit.keepIdentity(gui.add_glow_border, f, def.rarity)
        end
    end
    new(
        "TextLabel",
        {
            AnchorPoint = Vector2.new(0, 1),
            Position = UDim2.fromScale(0, 1),
            Size = UDim2.new(1, 0, 0, 22),
            BackgroundColor3 = Color3.new(0, 0, 0),
            BackgroundTransparency = 0.3,
            BorderSizePixel = 0,
            Text = shortName(e),
            TextWrapped = true,
            TextSize = 12,
            FontFace = S.Font,
            TextColor3 = Color3.new(1, 1, 1),
            ZIndex = 20,
        },
        f
    )
    local badge = new("TextLabel", {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -4, 0, 4),
        Size = UDim2.fromOffset(36, 19),
        BackgroundColor3 = D.GREY,
        Text = "OFF",
        TextSize = 12,
        FontFace = S.Font,
        TextColor3 = D.WHITE,
        ZIndex = 21,
    }, f)
    D.round(badge, 7)
    local was = cards[e.id]
    cards[e.id] = { frame = f, badge = badge, on = false }
    cells[e.id] = new("UIStroke", { Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = S.OutlineColor }, f)
    f.MouseButton1Click:Connect(function()
        Units.select(e.id)
    end)
    f.MouseEnter:Connect(function()
        if e.id ~= selected then
            cells[e.id].Color = S.AccentColor
            cells[e.id].Transparency = 0.45
        end
    end)
    f.MouseLeave:Connect(function()
        cells[e.id].Transparency = 0
        paint(e.id)
    end)
    f.Parent = was and was.frame.Parent or restPart.grid
    placeholders[e.id] = placeholder or nil
    paint(e.id)
    return f
end

-- Page header: a bigger picture, the name, the tagline, and whether the account owns the unit.
local function statusText(e)
    if e.status then
        return e.status, S.FontColor
    end
    if owned[e.id] then
        return "In your collection", S.AccentColor
    end
    return "You don't own this unit yet. Picture unavailable.", S.FontColor
end
local function makeHero(e)
    local frame = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
    local slot = new(
        "Frame",
        { BackgroundColor3 = S.MainColor, Size = UDim2.fromOffset(76, 76), Position = UDim2.fromOffset(0, 4), ClipsDescendants = true },
        frame
    )
    new("UICorner", { CornerRadius = UDim.new(0, 10) }, slot)
    new("UIStroke", { Thickness = 2, Color = S.OutlineColor }, slot)
    new(
        "TextLabel",
        {
            BackgroundTransparency = 1,
            Position = UDim2.fromOffset(90, 4),
            Size = UDim2.new(1, -90, 0, 24),
            Text = shortName(e),
            TextSize = 16,
            FontFace = S.Font,
            TextColor3 = S.FontColor,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
        },
        frame
    )
    new(
        "TextLabel",
        {
            BackgroundTransparency = 1,
            Position = UDim2.fromOffset(90, 30),
            Size = UDim2.new(1, -90, 0, 16),
            Text = e.tag or "",
            TextSize = 13,
            FontFace = S.Font,
            TextColor3 = S.AccentColor,
            TextXAlignment = Enum.TextXAlignment.Left,
        },
        frame
    )
    local state = new(
        "TextLabel",
        {
            BackgroundTransparency = 1,
            Position = UDim2.fromOffset(90, 50),
            Size = UDim2.new(1, -90, 0, 32),
            TextSize = 11,
            FontFace = S.Font,
            TextTransparency = 0.25,
            TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextYAlignment = Enum.TextYAlignment.Top,
            Text = "",
        },
        frame
    )
    heroes[e.id] = { slot = slot, state = state, e = e }
    return frame
end
-- The big picture is built when its page is first opened (a viewport costs rendering), and again when the model turns up.
local function fillHero(id, force)
    local h = heroes[id]
    if not h then
        return
    end
    local text, color = statusText(h.e)
    h.state.Text, h.state.TextColor3 = text, color
    if h.built and not force then
        return
    end
    if h.pic then
        h.pic:Destroy()
        h.pic = nil
    end
    local f, placeholder = buildPicture(h.e)
    if not f or placeholder then
        local ic = iconButton(h.e)
        if ic then
            if f then
                f:Destroy()
            end
            f = ic
        end
    end
    if f then
        f.Size, f.Position, f.AnchorPoint, f.Active = UDim2.fromScale(1, 1), UDim2.new(), Vector2.zero, false
        for _, c in f:GetChildren() do
            if c:IsA("TextLabel") then
                c.Visible = false
            end
        end
        f.Parent = h.slot
    end
    h.pic, h.built = f, f ~= nil -- a failed build is tried again at the next refresh (this used to store `true` and then crashed on :Destroy())
end

function Units.select(id)
    local prev = selected
    selected = id
    for _, e in ENTRIES do
        if pages[e.id] and pages[e.id].SetVisible then
            pages[e.id]:SetVisible(e.id == id)
        end
    end
    if prev then
        paint(prev)
    end
    paint(id)
    fillHero(id)
end

-- The groupbox of a unit's page: modules add its controls there.
function Units.box(id)
    return pages[id]
end

for i, e in ENTRIES do
    makeCell(e, i)
    local page = tab:AddRightGroupbox(shortName(e), "user")
    local bar = page.BoxHolder:FindFirstChildWhichIsA("TextButton")
    if bar then
        bar.Visible = false -- the header below it says the name
    end
    page:AddUIPassthrough("UnitHero_" .. e.id, { Instance = makeHero(e), Height = 86 })
    page:AddLabel(e.text, true)
    pages[e.id] = page
end
Units.select(ENTRIES[1].id)

-- ON / OFF on the cards, and the units of the equipped team in the first section.
local function inTeam(e)
    local have = {}
    for i = 1, 6 do
        local id = Hub.AutoPlay and Hub.AutoPlay.unitId and Hub.AutoPlay.unitId(i)
        if id then
            have[id] = true
        end
    end
    for _, id in e.parts or { e.id } do
        if not have[id] then
            return false
        end
    end
    return true
end
local function drawCards()
    local team = 0
    for _, e in ENTRIES do
        local c, t = cards[e.id], lib.Toggles[e.toggle or "AbilitySmart_" .. e.id]
        c.on = t ~= nil and t.Value == true
        c.badge.Text, c.badge.BackgroundColor3 = c.on and "ON" or "OFF", c.on and D.GREEN or D.GREY
        paint(e.id)
        local mine = inTeam(e)
        team += mine and 1 or 0
        local to = mine and teamPart.grid or restPart.grid
        if c.frame.Parent ~= to then
            c.frame.Parent = to
        end
    end
    teamPart.head.Visible, teamPart.grid.Visible = team > 0, team > 0
end
task.spawn(function()
    while not lib.Unloaded do
        if lib:IsShown() and tab.Frame.Visible then
            local ok, err = pcall(drawCards)
            if not ok then
                Core.log("ERROR units cards", err)
                task.wait(10)
            end
        end
        task.wait(0.3)
    end
end)

-- Every 3 s for the first minute (a match loads the unit models seconds after the hub), then every 10 s: the owned list is read again, and a cell
-- that is not the game's own picture is tried again (the model arrives when the account owns the unit or it is placed in a match). Every step is
-- protected: one error used to end this loop and leave the cells blank for the rest of the match.
task.spawn(function()
    local started = os.clock()
    while not lib.Unloaded do
        task.wait((os.clock() - started < 60 or not lib:IsShown()) and 3 or 10)
        if not lib:IsShown() then
            continue
        end -- nobody sees the pictures
        pcall(refreshOwned)
        for i, e in ENTRIES do
            local ok, err = pcall(function()
                if placeholders[e.id] then
                    local f, placeholder = buildPicture(e)
                    if f and not placeholder then
                        local old = cards[e.id].frame
                        makeCell(e, i, f, false)
                        old:Destroy()
                        if heroes[e.id] and heroes[e.id].built then
                            fillHero(e.id, true)
                        end
                    elseif f then
                        f:Destroy()
                    end
                end
            end)
            if not ok then
                Core.log("ERROR units picture", e.id, err)
            end
        end
        local ok, err = pcall(function()
            if selected then
                fillHero(selected)
            end
        end)
        if not ok then
            Core.log("ERROR units hero", err)
        end
    end
end)

return Units

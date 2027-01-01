-- Info tab: AA-styled dashboard with Account & Currencies, Heaven's Stadium, Equipped Units (portraits, worthiness, takedowns & evolve progress),
-- and Lifetime counters (docs/features/info-tab.md). src/hubpages.lua shows the boxes page by page.
local Hub = ...
local Game = Hub.Game
local Players = game:GetService("Players")
local LP = Players.LocalPlayer
local env = getgenv()
local Info = {}

local UI = Hub.UI
if not (UI and UI.Tabs and UI.Tabs.Info) then
    return Info
end

local okDefs, defs = pcall(Game.data, "Units")
defs = okDefs and type(defs) == "table" and defs or {}

-- ---- Styling helpers (matches src/native_ui.lua AA look) ---------------------------------------------------------------------------------------
local FONT = Font.new("rbxasset://fonts/families/FredokaOne.json")
local CARD_DARK = Color3.fromRGB(23, 18, 37)
local CARD_BG = Color3.fromRGB(33, 26, 51)
local WHITE = Color3.new(1, 1, 1)
local BLACK = Color3.new(0, 0, 0)
local DIM = Color3.fromRGB(184, 176, 204)
local GREEN = Color3.fromRGB(0, 232, 88)
local PURPLE = Color3.fromRGB(154, 86, 245)
local WORTH_COL = Color3.new(1, 0.914, 0.573)
local TD_COL = Color3.new(1, 0.663, 0.667)

local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in props do
        o[k] = v
    end
    o.Parent = parent
    return o
end
local function corner(o, r)
    return new("UICorner", { CornerRadius = UDim.new(0, r or 8) }, o)
end
local function border(o, th, col)
    return new("UIStroke", { Color = col or BLACK, Thickness = th or 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, o)
end
local function outline(l, th)
    new("UIStroke", { Color = BLACK, Thickness = th or 1.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual }, l)
    return l
end
local function label(parent, props, strokeTh)
    props.BackgroundTransparency = 1
    props.FontFace = props.FontFace or FONT
    props.TextColor3 = props.TextColor3 or WHITE
    props.TextSize = props.TextSize or 14
    local l = new("TextLabel", props, parent)
    if strokeTh ~= false then
        outline(l, strokeTh or 1.5)
    end
    return l
end

-- Identity guard: calls into GUIService (especially make_unit_frame) lower this thread's identity and break later UI calls.
local function keepIdentity(fn, ...)
    local ident = getthreadidentity and getthreadidentity() or 8
    local res = table.pack(pcall(fn, ...))
    if setthreadidentity then
        pcall(setthreadidentity, math.max(ident, 8))
    end
    return table.unpack(res, 1, res.n)
end

local commas = Hub.Core.commas

-- ---- Safe game data readers --------------------------------------------------------------------------------------------------------------------
local GUI, HAC

local function getGUI()
    if not GUI then
        keepIdentity(function()
            GUI = Game.loader().load_client_service(script, "GUIService")
        end)
    end
    return GUI
end

local function getHAC()
    if not HAC then
        local ok, core = pcall(function()
            return Game.loader().load_core_service(script, "HeavensArenaCore")
        end)
        if ok and core then
            HAC = core
        end
    end
    return HAC
end

local profile = Hub.RunLog.profile

local function collection()
    local col
    local g = getGUI()
    if g then
        keepIdentity(function()
            col = g.session.collection.collection_profile_data
        end)
    end
    if not col then
        local pd = profile()
        col = pd and pd.collection
    end
    return col
end

local function statVal(name)
    local ok, v = pcall(function()
        local st = LP and LP:FindFirstChild("_stats")
        local o = st and st:FindFirstChild(name)
        return o and tonumber(o.Value)
    end)
    return ok and v or 0
end

local function itemVal(pd, id)
    local ok, v = pcall(function()
        local items = pd and pd.inventory and pd.inventory.normal_items
        local raw = type(items) == "table" and items[id] or nil
        if type(raw) == "number" then
            return raw
        end
        if type(raw) == "table" then
            return tonumber(raw.amount or raw.count or raw.quantity) or 0
        end
        return 0
    end)
    return ok and v or 0
end

-- ---- Stat tile builder (shared by Currencies & Stadium) ----------------------------------------------------------------------------------------
local function makeTile(parent, order, title, accent, height)
    local card = new("Frame", {
        LayoutOrder = order,
        BackgroundColor3 = CARD_BG,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, height or 38),
        ClipsDescendants = true,
    }, parent)
    corner(card, 8)
    border(card, 2, BLACK)
    local bar = new("Frame", {
        BackgroundColor3 = accent,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(4, 5),
        Size = UDim2.new(0, 4, 1, -10),
    }, card)
    corner(bar, 3)
    local name = label(card, {
        Position = UDim2.fromOffset(13, 3),
        Size = UDim2.new(1, -16, 0, 13),
        Text = title,
        TextSize = 11,
        TextColor3 = DIM,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, 1)
    local val = label(card, {
        Position = UDim2.fromOffset(13, 16),
        Size = UDim2.new(1, -16, 0, (height or 38) - 19),
        Text = "-",
        TextSize = 15,
        TextColor3 = WHITE,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, 1.5)
    return val, card, name
end
Info.makeTile = makeTile -- src/session.lua
-- A row of equal tiles; page headers (src/hubpages.lua) and the stadium box.
function Info.tileRow(count)
    local row = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
    new("UIGridLayout", {
        CellSize = UDim2.new(1 / count, -5, 0, 50),
        CellPadding = UDim2.fromOffset(6, 5),
        SortOrder = Enum.SortOrder.LayoutOrder,
    }, row)
    return row
end

-- ================================================================================================================================================
-- Account & Currencies
-- ================================================================================================================================================
local CURRENCIES = {
    { label = "Gems", kind = "stat", key = "gem_amount", accent = Color3.fromRGB(56, 189, 248) },
    { label = "Gold", kind = "stat", key = "gold_amount", accent = Color3.fromRGB(250, 204, 21) },
    { label = "Candies", kind = "stat", key = "_resourceHalloweenCandies", accent = Color3.fromRGB(251, 146, 60) },
    { label = "Stadium Tickets", kind = "item", key = "arena_ticket", accent = Color3.fromRGB(239, 68, 68) },
    { label = "Dawn Coins", kind = "item", key = "swordsmith_dawn_coin", accent = Color3.fromRGB(245, 158, 11) },
    { label = "Summer Pearls", kind = "stat", key = "_resourceSummerPearls", accent = Color3.fromRGB(103, 232, 249) },
    { label = "Star Remnants", kind = "item", key = "star_remnant_limited", accent = Color3.fromRGB(192, 132, 252) },
    { label = "Summon Tickets", kind = "item", key = "summon_ticket", accent = Color3.fromRGB(96, 165, 250) },
    { label = "Dungeon Keys", kind = "item", key = "dungeon_key", accent = Color3.fromRGB(52, 211, 153) },
    { label = "Texture Gum", kind = "item", key = "arena_stretchy_band", accent = Color3.fromRGB(244, 114, 182) },
    { label = "Candy Buckets", kind = "item", key = "arena_candy_bucket", accent = Color3.fromRGB(234, 179, 8) },
    { label = "Fortune Teacups", kind = "item", key = "arena_fortune_teacup", accent = Color3.fromRGB(45, 212, 191) },
}

local curBox = UI.Tabs.Info:AddLeftGroupbox("Currencies", "coins")
local curGrid = Info.tileRow(4)
local curVals = {}
for i, c in CURRENCIES do
    curVals[i] = makeTile(curGrid, i, c.label, c.accent, 50)
end
curBox:AddUIPassthrough("InfoCurrencies", { Instance = curGrid, Height = 3 * 55 })

local function refreshCurrencies()
    local pd = profile()
    for i, c in CURRENCIES do
        local v = c.kind == "stat" and statVal(c.key) or Hub.Webhook and Hub.Webhook.total(c.key) or itemVal(pd, c.key)
        curVals[i].Text = commas(v)
    end
end

-- ================================================================================================================================================
-- Heaven's Stadium
-- ================================================================================================================================================
local stadBox = UI.Tabs.Info:AddLeftGroupbox("Heaven's Stadium", "trophy")
local stadRow = Info.tileRow(5)
local stadClimb = makeTile(stadRow, 1, "Climb Floor", Color3.fromRGB(239, 68, 68), 50)
local stadFight = makeTile(stadRow, 2, "Fight Top", Color3.fromRGB(245, 158, 11), 50)
local stadHP = makeTile(stadRow, 3, "Saved / Max HP", Color3.fromRGB(34, 197, 94), 50)
local stadKeys = makeTile(stadRow, 4, "Host Keys", Color3.fromRGB(250, 204, 21), 50)
local stadCharms = makeTile(stadRow, 5, "Equipped Charms", Color3.fromRGB(168, 85, 247), 50)
stadBox:AddUIPassthrough("InfoStadium", { Instance = stadRow, Height = 52 })

local function safeHAC(fn, ha, now)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, v = pcall(fn, ha, now)
    return ok and v or nil
end

local function refreshStadium()
    local pd = profile()
    local ha = pd and pd._heavens_arena
    local hac = getHAC()
    if not (ha and hac) then
        stadClimb.Text, stadFight.Text, stadHP.Text, stadKeys.Text, stadCharms.Text = "-", "-", "-", "-", "-"
        return
    end

    local climb = tonumber(safeHAC(hac.read, ha))
    local fight = tonumber(safeHAC(hac.fight_top, ha))
    local maxHp = tonumber(safeHAC(hac.max_hp, ha))
    local savedHp = tonumber(ha.saved_hp ~= nil and ha.saved_hp or ha.hp)
    local keysMax = tonumber(safeHAC(hac.survival_keys_max, ha))
    local keysUsed = tonumber(safeHAC(hac.survival_keys_used, ha, workspace:GetServerTimeNow()))
    local eq = safeHAC(hac.equipped, ha)

    stadClimb.Text = climb and ("Floor " .. commas(climb)) or "-"
    stadFight.Text = fight and ("Floor " .. commas(fight)) or "-"
    if savedHp and maxHp then
        stadHP.Text = ("%s / %s"):format(commas(savedHp), commas(maxHp))
    elseif maxHp then
        stadHP.Text = ("- / %s"):format(commas(maxHp))
    elseif savedHp then
        stadHP.Text = commas(savedHp)
    else
        stadHP.Text = "-"
    end
    if keysMax and keysUsed then
        local left = math.max(keysMax - keysUsed, 0)
        stadKeys.Text = ("%d / %d"):format(left, keysMax)
    elseif keysMax then
        stadKeys.Text = ("- / %d"):format(keysMax)
    else
        stadKeys.Text = "-"
    end

    local charmCount = 0
    if type(eq) == "table" then
        for _, v in eq do
            if v ~= nil and v ~= false and v ~= "" then
                charmCount += 1
            end
        end
    end
    stadCharms.Text = tostring(charmCount)
end

-- ================================================================================================================================================
-- Equipped Units (portraits, worthiness %, takedowns, evolve progress bar)
-- ================================================================================================================================================
local unitBox = UI.Tabs.Info:AddLeftGroupbox("Equipped Units", "swords")
local unitList = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
new("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }, unitList)

local function buildPortrait(unitId)
    local g = getGUI()
    if not g then
        return nil, true
    end
    local ok, f = keepIdentity(g.make_unit_frame, unitId, 0, nil, {}, true, { hide_extra_info = true, _from_moving_ui = true })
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
    for _, c in f:GetChildren() do
        if c:IsA("TextLabel") then
            c.Visible = false
        end
    end
    pcall(function()
        f.AutoButtonColor = false
    end)
    f.Active = false
    f.Size = UDim2.fromScale(1, 1)
    f.Position = UDim2.new()
    f.AnchorPoint = Vector2.zero
    local view = f:FindFirstChild("View", true)
    local wm = view and view:FindFirstChildWhichIsA("WorldModel")
    local model = wm and wm:FindFirstChildWhichIsA("Model")
    return f, (not model or model.Name == "unselected_unit")
end

local unitRows = {}
for slot = 1, 6 do
    local row = new("Frame", {
        LayoutOrder = slot,
        BackgroundColor3 = CARD_BG,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 47),
    }, unitList)
    corner(row, 8)
    border(row, 2, BLACK)

    local pSlot = new("Frame", {
        BackgroundColor3 = CARD_DARK,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(4, 4),
        Size = UDim2.fromOffset(39, 39),
        ClipsDescendants = true,
    }, row)
    corner(pSlot, 6)
    border(pSlot, 2, BLACK)

    local badge = label(pSlot, {
        Size = UDim2.fromScale(1, 1),
        Text = "#" .. slot,
        TextSize = 14,
        TextColor3 = DIM,
        ZIndex = 2,
    }, 1.5)

    local infoArea = new("Frame", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(51, 2),
        Size = UDim2.new(1, -57, 1, -4),
    }, row)

    local nameLbl = label(infoArea, {
        Position = UDim2.fromOffset(0, 0),
        Size = UDim2.new(1, -66, 0, 20),
        Text = ("Slot %d: -"):format(slot),
        TextSize = 14,
        TextColor3 = WHITE,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, 1.5)

    local worthPill = new("Frame", {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, 0, 0, 1),
        Size = UDim2.fromOffset(62, 18),
        BackgroundColor3 = CARD_DARK,
        BorderSizePixel = 0,
    }, infoArea)
    corner(worthPill, 5)
    border(worthPill, 1.5, BLACK)
    local worthLbl = label(worthPill, {
        Size = UDim2.fromScale(1, 1),
        Text = "-",
        TextSize = 11,
        TextColor3 = WORTH_COL,
    }, 1.2)

    local barBg = new("Frame", {
        Position = UDim2.fromOffset(0, 22),
        Size = UDim2.new(1, 0, 0, 18),
        BackgroundColor3 = CARD_DARK,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Visible = false,
    }, infoArea)
    corner(barBg, 5)
    border(barBg, 1.5, BLACK)
    local barFill = new("Frame", {
        Size = UDim2.fromScale(0, 1),
        BackgroundColor3 = PURPLE,
        BorderSizePixel = 0,
    }, barBg)
    corner(barFill, 4)
    local barTxt = label(barBg, {
        Size = UDim2.fromScale(1, 1),
        Text = "",
        TextSize = 11,
        TextColor3 = WHITE,
        ZIndex = 2,
    }, 1.3)

    local tdLbl = label(infoArea, {
        Position = UDim2.fromOffset(0, 22),
        Size = UDim2.new(1, 0, 0, 18),
        Text = "Empty slot",
        TextSize = 12,
        TextColor3 = DIM,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, 1.2)

    unitRows[slot] = {
        pSlot = pSlot,
        badge = badge,
        pic = nil,
        picId = nil,
        picPlaceholder = false,
        name = nameLbl,
        worthPill = worthPill,
        worth = worthLbl,
        barBg = barBg,
        barFill = barFill,
        barTxt = barTxt,
        td = tdLbl,
    }
end

unitBox:AddUIPassthrough("InfoEquippedUnits", { Instance = unitList, Height = 6 * 47 + 5 * 5 + 2 })
if Hub.Badges and Hub.Badges.addToggle then
    Hub.Badges.addToggle(unitBox)
end

local function setRowPortrait(r, unitId)
    if not unitId then
        if r.pic then
            r.pic:Destroy()
            r.pic = nil
        end
        r.picId, r.picPlaceholder = nil, false
        r.badge.Visible = true
        return
    end
    if r.picId == unitId and not r.picPlaceholder then
        return
    end
    local f, placeholder = buildPortrait(unitId)
    if f and not placeholder then
        if r.pic then
            r.pic:Destroy()
        end
        r.pic = f
        r.picId = unitId
        r.picPlaceholder = false
        r.badge.Visible = false
        f.Parent = r.pSlot
    else
        if f then
            f:Destroy()
        end
        if r.picId ~= unitId then
            if r.pic then
                r.pic:Destroy()
                r.pic = nil
            end
            r.picId = unitId
        end
        r.picPlaceholder = true
        r.badge.Visible = true
    end
end

-- Takedowns of a unit with this match's, and how many its evolve needs (nil: none). Sends the evolve message.
local function progress(u, uuid)
    local d = defs[u.unit_id]
    local live = Game.takedowns(u.uuid or uuid)
    local total = (tonumber(u.total_takedowns) or 0) + live
    local ev = d and d.evolve and (u.shiny and d.evolve.shiny or d.evolve.normal)
    local need = ev and tonumber(ev._takedown_requirement)
    if need and need > 0 and total >= need and Hub.Webhook then
        Hub.Webhook.evolveReady(u.uuid or uuid, d.name or u.unit_id, total, need)
    end
    return total, need, live
end

local function checkEvolve() -- the only part of this tab that matters while the window is closed
    local col = collection()
    for _, uuid in col and type(col.equipped_units) == "table" and col.equipped_units or {} do
        local u = type(col.owned_units) == "table" and col.owned_units[uuid]
        if u then
            progress(u, uuid)
        end
    end
end

local function refreshUnits()
    local col = collection()
    local owned = col and col.owned_units
    local equipped = col and col.equipped_units
    for slot = 1, 6 do
        local r = unitRows[slot]
        local uuid = type(equipped) == "table" and equipped[tostring(slot)] or nil
        local u = uuid and type(owned) == "table" and owned[uuid] or nil
        if u then
            local d = defs[u.unit_id]
            local name = (d and d.name) or tostring(u.unit_id or "?")
            setRowPortrait(r, u.unit_id)

            local total, need, liveTd = progress(u, uuid)
            local rawWorth = tonumber(u.worthiness) or tonumber(u.stat_luck) or 0
            local worth = math.min(400, rawWorth + (liveTd / 100))

            r.name.Text = name
            r.name.TextColor3 = WHITE
            r.worthPill.Visible = true
            r.worth.Text = ("%d%%"):format(math.floor(worth)) -- floored like the game

            if need and need > 0 then
                local pct = math.clamp(total / need, 0, 1)
                r.barBg.Visible = true
                r.td.Visible = false
                r.barFill.Size = UDim2.fromScale(pct, 1)
                r.barFill.BackgroundColor3 = total >= need and GREEN or PURPLE
                if total >= need then
                    r.barTxt.Text = ("%s / %s  (READY)"):format(commas(total), commas(need))
                else
                    r.barTxt.Text = ("%s / %s  (%s left)"):format(commas(total), commas(need), commas(need - total))
                end
            else
                r.barBg.Visible = false
                r.td.Visible = true
                r.td.TextColor3 = TD_COL
                r.td.Text = ("%s takedowns"):format(commas(total))
            end
        else
            setRowPortrait(r, nil)
            r.name.Text = ("Slot %d: -"):format(slot)
            r.name.TextColor3 = DIM
            r.worthPill.Visible = false
            r.barBg.Visible = false
            r.td.Visible = true
            r.td.TextColor3 = DIM
            r.td.Text = "Empty slot"
        end
    end
end

-- ================================================================================================================================================
-- Lifetime
-- ================================================================================================================================================
-- The game keeps no "currency spent" total: remnants only pay trait rerolls, so total_trait_rerolls is the remnant spend;
-- pulls = sum of _hatched_unit_stats; per-banner opens come from pity_data / capsule_pity_data.
Info.lifeTop = Info.tileRow(3)
local lifeUnits = makeTile(Info.lifeTop, 1, "Units Summoned", PURPLE, 50)
local lifeShiny = makeTile(Info.lifeTop, 2, "Shiny Units", Color3.fromRGB(250, 204, 21), 50)
local lifeRerolls = makeTile(Info.lifeTop, 3, "Trait Rerolls", Color3.fromRGB(96, 165, 250), 50)
local BANNER_H = 30
local bannerList = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
local bannerBox = UI.Tabs.Info:AddLeftGroupbox("Opens per Banner", "history"):AddUIPassthrough("InfoBanners", { Instance = bannerList, Height = BANNER_H })
local bannerRows, bannerCount = {}, 0
local function bannerRow(i)
    local y = (i - 1) * BANNER_H
    local r = {}
    r.name = label(bannerList, {
        Position = UDim2.fromOffset(6, y),
        Size = UDim2.new(0.25, -6, 0, BANNER_H),
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    })
    local back = new("Frame", {
        Position = UDim2.new(0.25, 0, 0, y + 9),
        Size = UDim2.new(0.62, 0, 0, 12),
        BackgroundColor3 = CARD_DARK,
        BorderSizePixel = 0,
    }, bannerList)
    corner(back, 5)
    border(back, 1.5, BLACK)
    r.fill = new("Frame", { BackgroundColor3 = PURPLE, BorderSizePixel = 0 }, back)
    corner(r.fill, 5)
    r.count = label(bannerList, {
        Position = UDim2.new(0.87, 0, 0, y),
        Size = UDim2.new(0.13, -6, 0, BANNER_H),
        TextXAlignment = Enum.TextXAlignment.Right,
    })
    return r
end

local function bannerName(id) -- the star's own name ("capsule_csm_pity" is the Devil Star); "April2025" -> "April 2025"
    return (Hub.RunLog.itemName(id):gsub("^Capsule ", ""):gsub("(%a)(%d)", "%1 %2"))
end
local function refreshLife()
    local pd = profile()
    if not pd then
        return
    end
    local normal, shiny = 0, 0
    for _, s in type(pd._hatched_unit_stats) == "table" and pd._hatched_unit_stats or {} do
        normal += tonumber(s.normal) or 0
        shiny += tonumber(s.shiny) or 0
    end
    lifeUnits.Text, lifeShiny.Text, lifeRerolls.Text = commas(normal + shiny), commas(shiny), commas(pd.total_trait_rerolls or 0)
    local rows = {}
    for id, p in type(pd.pity_data) == "table" and pd.pity_data or {} do
        if (tonumber(p.opens) or 0) > 0 then
            rows[#rows + 1] = { bannerName(id), tonumber(p.opens) }
        end
    end
    for id, p in type(pd.capsule_pity_data) == "table" and pd.capsule_pity_data or {} do
        if (tonumber(p.total_opens) or 0) > 0 then
            rows[#rows + 1] = { bannerName(id), tonumber(p.total_opens) }
        end
    end
    table.sort(rows, function(a, b)
        return a[2] > b[2]
    end)
    if #rows == 0 then
        rows[1] = { "No banner opened yet", 0 }
    end
    for i, r in rows do
        local b = bannerRows[i] or bannerRow(i)
        bannerRows[i] = b
        b.name.Text, b.count.Text = r[1], commas(r[2])
        b.fill.Size = UDim2.new(r[2] / math.max(rows[1][2], 1), 0, 1, 0)
    end
    if #rows ~= bannerCount then
        bannerCount = #rows
        bannerBox:SetHeight(#rows * BANNER_H)
    end
end

-- ---- Refresh loop (every 3 s) ------------------------------------------------------------------------------------------------------------------
task.spawn(function()
    while env.ZenoHub == Hub do
        if UI.Library:IsShown() then
            pcall(refreshCurrencies)
            pcall(refreshStadium)
            pcall(refreshUnits)
            pcall(refreshLife)
        else
            pcall(checkEvolve)
        end
        task.wait(3)
    end
end)

return Info

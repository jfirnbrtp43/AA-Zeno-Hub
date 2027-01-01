-- Units tab pages: Abilities | Curses | Relics (docs/features/curse-advisor.md).
-- Adds a top strip to the Units tab matching the redesigned tab style (Hub.UIKit.draw), leaving src/units.lua untouched.
local Hub = ...
local Core, Gear = Hub.Core, Hub.Gear
local Tabs = Hub.UI and Hub.UI.Tabs
local D = Hub.UIKit and Hub.UIKit.draw
if not (Tabs and Tabs.Units and D and Gear) then
    return {}
end

local lib = Hub.UI.Library
local T = Tabs.Units
local at = UDim2.fromOffset
local LEFT, CENTER, RIGHT = Enum.TextXAlignment.Left, Enum.TextXAlignment.Center, Enum.TextXAlignment.Right
local HEAD = 30
local BODY = HEAD + 9
local GRIDW = 396

-- Find the existing Abilities unit grid ScrollingFrame created by src/units.lua
local abilitiesGrid
for _, ch in T.Frame:GetChildren() do
    if ch:IsA("ScrollingFrame") and ch ~= T.Sides[1] and ch ~= T.Sides[2] then
        abilitiesGrid = ch
        break
    end
end

-- Create the top strip first (AddTopStrip resets Sides[2].Size to 0.5 width), then position Abilities below it
local strip = T:AddTopStrip(HEAD)
if abilitiesGrid then
    abilitiesGrid.Position = at(0, BODY)
    abilitiesGrid.Size = UDim2.new(0, GRIDW, 1, -BODY)
end
T.Sides[2].Position = at(GRIDW + 8, BODY)
T.Sides[2].Size = UDim2.new(1, -GRIDW - 8, 1, -BODY)

local function pageFrame()
    return D.new("Frame", {
        Position = at(0, BODY),
        Size = UDim2.new(1, 0, 1, -BODY),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Visible = false,
    }, T.Frame)
end

local cursesFrame = pageFrame()
local relicsFrame = pageFrame()

local function scrollBox(parent, pos, size)
    local sc = D.new("ScrollingFrame", {
        Position = pos,
        Size = size,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = lib.Scheme.AccentColor,
    }, parent)
    D.new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, sc)
    D.new("UIPadding", { PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, sc)
    return sc
end

local function clearChildren(frame)
    for _, ch in frame:GetChildren() do
        if not ch:IsA("UIListLayout") and not ch:IsA("UIPadding") then
            ch:Destroy()
        end
    end
end

local selected, expanded, changesOpen, bench
local drawCurses, drawRelics
local function pane(parent)
    local list = scrollBox(parent, at(2, 48), UDim2.new(0, 316, 1, -50))
    local detail = D.box(parent, at(325, 48), UDim2.new(1, -330, 1, -52), D.DARK, D.LINE, 8)
    return list, detail
end
local curseList, curseDetail = pane(cursesFrame)
local relicList, relicDetail = pane(relicsFrame)
local function reset(f)
    for _, v in f:GetChildren() do
        if v:IsA("GuiObject") then
            v:Destroy()
        end
    end
end
local function grid(list, detail, entries, show)
    local marks = {}
    local row, index, initial = nil, 0, nil
    local function pick(e)
        selected = e.u.uuid
        for id, mark in marks do
            mark(id == selected)
        end
        reset(detail)
        D.cell(detail, at(10, 10), 56)(e.u.unit_id, nil, e.u)
        local label = D.text(detail, at(76, 8), UDim2.new(1, -84, 0, 38), e.name, 15, D.WHITE)
        label.TextWrapped = true
        D.text(detail, at(76, 44), UDim2.new(1, -84, 0, 20), e.sub, 12, D.DIM)
        show(e)
    end
    clearChildren(list)
    reset(detail)
    if #entries == 0 then
        D.text(detail, at(10, 10), UDim2.new(1, -20, 0, 32), "No team loaded yet", 14, D.DIM)
        return
    end
    local group
    for _, e in entries do
        if group ~= e.group then
            group = e.group
            local head = D.text(list, at(0, 0), UDim2.new(1, 0, 0, 20), group, 13, D.DIM)
            head.LayoutOrder = group == "Other cursed units" and 6 or 0
            index = 0
        end
        if index == 0 then
            row = D.new("Frame", { Size = UDim2.new(1, 0, 0, 120), BackgroundTransparency = 1, LayoutOrder = #list:GetChildren() }, list)
        end
        local x = index * 103 + 4
        marks[e.u.uuid] = D.portrait(row, at(x, 4), 92, e.u, function()
            pick(e)
        end)
        D.text(row, at(x, 97), at(92, 20), e.verdict, 12, e.color, CENTER)
        if e.item then
            local icon = D.box(row, at(x + 64, 66), at(29, 29), D.DARK, D.LINE, 6)
            icon.ZIndex = 6
            D.itemPicture(icon, e.item)
        end
        if e.u.uuid == selected then
            initial = e
        end
        index = (index + 1) % 3
    end
    if not initial then
        for _, e in entries do
            if e.rec or e.info and e.info.role ~= "farm" then
                initial = e
                break
            end
        end
    end
    pick(initial or entries[1])
end
local function paragraph(parent, y, value)
    local l = D.text(parent, at(12, y), UDim2.new(1, -24, 0, 48), value, 12, D.DIM)
    l.TextWrapped = true
    l.TextYAlignment = Enum.TextYAlignment.Top
end
local curseTop = D.box(cursesFrame, at(1, 1), UDim2.new(1, -6, 0, 38), D.DARK, D.LINE, 8)
D.itemPicture(D.box(curseTop, at(6, 4), at(30, 30), D.ROW, D.LINE, 6), "sukuna_finger")
local curseSummary = D.text(curseTop, at(44, 0), UDim2.new(1, -266, 0, 38), "", 13, D.WHITE)
local settings =
    D.new("Frame", { Position = at(0, 6), Size = UDim2.new(1, 0, 0, 62), BackgroundTransparency = 1, Visible = false }, curseTop)
local settingsButton
settingsButton = D.button(curseTop, UDim2.new(1, -116, 0, 7), at(108, 24), "Roll settings", D.ROW, function()
    expanded = not expanded
    settings.Visible = expanded
    settingsButton.Text = expanded and "Close settings" or "Roll settings"
    local dy = expanded and 34 or 0
    curseTop.Size = UDim2.new(1, -6, 0, 38 + dy)
    curseList.Position, curseList.Size = at(2, 48 + dy), UDim2.new(0, 316, 1, -50 - dy)
    curseDetail.Position, curseDetail.Size = at(325, 48 + dy), UDim2.new(1, -330, 1, -52 - dy)
end)
-- Compact controls row inside settings
D.text(settings, at(12, 34), at(94, 22), "Min Net DPS:", 12, D.DIM, LEFT)
local minGainLbl = D.text(settings, at(132, 34), at(44, 22), "", 12, D.WHITE, CENTER)
local function syncCurseControls()
    minGainLbl.Text = string.format("+%d%%", Gear.cfg.minGain or 5)
end
D.button(settings, at(108, 34), at(22, 22), "-", D.ROW, function()
    Gear.cfg.minGain = math.max(1, (Gear.cfg.minGain or 5) - 1)
    Core.save_config()
    syncCurseControls()
end)
D.button(settings, at(178, 34), at(22, 22), "+", D.ROW, function()
    Gear.cfg.minGain = math.min(15, (Gear.cfg.minGain or 5) + 1)
    Core.save_config()
    syncCurseControls()
end)

D.text(settings, at(216, 34), at(86, 22), "Keep Tokens:", 12, D.DIM, LEFT)
local keepLbl = D.text(settings, at(326, 34), at(30, 22), "", 12, D.WHITE, CENTER)
local function syncKeep()
    keepLbl.Text = tostring(Gear.cfg.keepFingers or 0)
end
D.button(settings, at(302, 34), at(22, 22), "-", D.ROW, function()
    Gear.cfg.keepFingers = math.max(0, (Gear.cfg.keepFingers or 0) - 1)
    Core.save_config()
    syncKeep()
end)
D.button(settings, at(358, 34), at(22, 22), "+", D.ROW, function()
    Gear.cfg.keepFingers = math.min(20, (Gear.cfg.keepFingers or 0) + 1)
    Core.save_config()
    syncKeep()
end)

D.text(settings, at(396, 34), at(104, 22), "Best Combo Only", 12, D.DIM, RIGHT)
local drawBestCombo = D.switch(settings, at(506, 33), function()
    return Gear.cfg.onlyBestCombo
end, function(v)
    Gear.cfg.onlyBestCombo = v
    Core.save_config()
end, nil, D.GREY)

local stopBtn = D.button(curseTop, UDim2.new(1, -218, 0, 7), at(94, 24), "Stop Roll", D.RED, function()
    Gear.stopCurseRoll()
end)
stopBtn.Visible = false

local VERDICT_COLOR = {
    KEEP = D.GREEN,
    DECENT = D.AMBER,
    REROLL = D.RED,
    HURTS = D.RED,
    NONE = D.GREY,
    SKIP = D.GREY,
}

local lastCurse, lastRelic
drawCurses = function(force)
    syncCurseControls()
    syncKeep()
    drawBestCombo()
    stopBtn.Visible = Gear.rolling
    curseSummary.Text = ("%d tokens   /   %s"):format(Gear.fingerCount(), Gear.rollStatus)
    local team, owned = Gear.equippedTeam(), Gear.ownedUnits()
    local entries, seen, extras = {}, {}, {}
    local signature = { tostring(Gear.rolling), tostring(Gear.cfg.minGain) }
    local function add(u, group)
        local info = Gear.curseInfo(u)
        table.insert(
            entries,
            {
                u = u,
                group = group,
                name = info.name,
                sub = info.trait,
                verdict = info.verdict,
                color = VERDICT_COLOR[info.verdict] or D.DIM,
                info = info,
            }
        )
        table.insert(signature, u.uuid .. info.curText .. info.verdict .. info.trait .. group)
    end
    for _, u in team do
        seen[u.uuid] = true
        add(u, "Equipped")
    end
    for _, u in owned do
        if not seen[u.uuid] and u.further_modifiers and u.further_modifiers.cursed then
            table.insert(extras, u)
        end
    end
    table.sort(extras, function(a, b)
        return (a.xp or 0) > (b.xp or 0)
    end)
    if #entries == 0 then
        bench = true
    end
    for i = 1, bench and math.min(20, #extras) or 0 do
        add(extras[i], "Other cursed units")
    end
    local key = table.concat(signature, "|") .. #extras
    if not force and lastCurse == key then
        return
    end
    grid(curseList, curseDetail, entries, function(e)
        local info = e.info
        local now = info.hasCurse and ("%s   (%+.1f%% DPS)"):format(info.curText, info.curDps) or "No curse"
        D.field(curseDetail, 76, "Current", now, info.curDps < 0 and D.RED or D.WHITE)
        D.field(
            curseDetail,
            138,
            "Recommended",
            info.role == "farm" and "Skip" or ("%s   (up to +%.1f%%)"):format(info.bestCombo, info.bestMaxDps),
            D.MINT
        )
        paragraph(curseDetail, 204, info.breakEven or info.reason)
        if info.role ~= "farm" and Hub.mode == "lobby" and not Gear.rolling then
            D.button(curseDetail, at(10, 256), UDim2.new(1, -20, 0, 30), "Roll curse", D.PURPLE, function()
                Gear.startCurseRoll(e.u.uuid)
                drawCurses(true)
            end)
        end
    end)
    if #extras > 0 and #team > 0 then
        local b = D.button(
            curseList,
            at(0, 0),
            UDim2.new(1, 0, 0, 28),
            bench and "Hide other cursed units" or "Other cursed units  (" .. math.min(#extras, 20) .. ")",
            D.ROW,
            function()
                bench = not bench
                drawCurses(true)
            end
        )
        b.LayoutOrder = 5
    end
    lastCurse = key
end
local relicTop = D.box(relicsFrame, at(1, 1), UDim2.new(1, -6, 0, 38), D.DARK, D.LINE, 8)
D.text(relicTop, at(10, 0), at(80, 38), "Auto equip", 13, D.WHITE)
local drawAutoRelics = D.switch(relicTop, at(90, 7), function()
    return Gear.cfg.autoRelics
end, function(v)
    Gear.cfg.autoRelics = v
    Core.save_config()
end, nil, D.GREY)

D.text(relicTop, at(156, 8), at(84, 22), "Spirit Town", 12, D.DIM, LEFT)
local drawSpirit = D.switch(relicTop, at(238, 7), function()
    return Gear.cfg.spiritTown
end, function(v)
    Gear.cfg.spiritTown = v
    Core.save_config()
end, nil, D.GREY)

D.button(relicTop, UDim2.new(1, -126, 0, 7), at(118, 24), "Equip best", D.PURPLE, function()
    task.spawn(function()
        Gear.applyRelics()
    end)
end)

local changesButton
changesButton = D.button(relicTop, UDim2.new(1, -236, 0, 7), at(104, 24), "Changes", D.ROW, function()
    changesOpen = not changesOpen
    drawRelics(true)
end)
drawRelics = function(force)
    drawAutoRelics()
    drawSpirit()
    local team, relics = Gear.equippedTeam(), Gear.ownedRelics()
    local plan = Gear.planRelics(team, relics)
    local defs = Hub.Game.data("Units")
    local byId, entries = {}, {}
    local signature = { Gear.relicStatus, tostring(Gear.cfg.spiritTown) }
    for _, r in relics do
        byId[r.uuid] = r
    end
    local changes = #plan.unequip + #plan.equip
    changesButton.Text = changesOpen and "Back" or ("Changes (%d)"):format(changes)
    for _, u in team do
        local cur, rec = byId[u._equipped_relic], plan.assign[u.uuid]
        local same = (cur and cur.uuid) == (rec and rec.relic.uuid)
        local verdict = same and (rec and "Optimal" or "Ready") or (rec and "Swap" or "Remove")
        local name = (defs[u.unit_id] or {}).name or u.unit_id
        table.insert(entries, {
            u = u,
            name = name,
            group = ("%d / %d equipped   /   %d owned"):format(plan.equippedCount, plan.maxEquipped, #relics),
            sub = verdict,
            verdict = verdict,
            color = same and D.MINT or D.AMBER,
            item = cur and cur.item_id,
            cur = cur,
            rec = rec,
        })
        table.insert(signature, u.uuid .. (cur and cur.uuid or "") .. (rec and rec.relic.uuid or "") .. tostring(rec and rec.pct))
    end
    local key = table.concat(signature, "|") .. #relics .. "/" .. changes
    if not force and lastRelic == key then
        return
    end
    local showChanges = changesOpen
    grid(relicList, relicDetail, entries, function(e)
        changesOpen = false
        changesButton.Text = ("Changes (%d)"):format(changes)
        local cur, rec = e.cur, e.rec
        D.field(relicDetail, 76, "Equipped", cur and cur.name or "None", D.WHITE, cur and cur.item_id)
        D.field(
            relicDetail,
            138,
            rec and ("Recommended   /   +%.1f%%"):format(rec.pct) or "Recommended",
            rec and rec.relic.name or "None",
            D.MINT,
            rec and rec.relic.item_id
        )
        paragraph(
            relicDetail,
            204,
            rec and (rec.why .. (rec.relic.unique_equip and " (unique)" or "")) or "No relic assigned to this unit."
        )
        paragraph(relicDetail, 256, Gear.relicStatus)
    end)
    if showChanges then
        changesOpen = true
        changesButton.Text = "Back"
        reset(relicDetail)
        local sc = scrollBox(relicDetail, at(8, 8), UDim2.new(1, -16, 1, -16))
        local function line(str, color)
            local l = D.text(sc, at(0, 0), UDim2.new(1, 0, 0, 34), str, 13, color)
            l.TextWrapped = true
            l.LayoutOrder = #sc:GetChildren()
        end
        line(changes > 0 and "Planned changes" or "No changes needed", D.WHITE)
        for _, u in plan.unequip do
            line("Remove " .. u.name .. " (" .. u.why .. ")", D.AMBER)
        end
        for _, e in plan.equip do
            line(e.name .. "  >  " .. ((defs[e.unit_id] or {}).name or e.unit_id), D.MINT)
        end
    end
    lastRelic = key
end
-- ---- Top strip navigation ------------------------------------------------------------------------------------------
local activePage = "Abilities"
local btns = {}

local function openPage(name)
    activePage = name
    for k, b in btns do
        b.BackgroundColor3 = (k == name) and D.PURPLE or D.ROW
    end
    local isAb = name == "Abilities"
    if abilitiesGrid then
        abilitiesGrid.Visible = isAb
    end
    T.Sides[2].Visible = isAb
    cursesFrame.Visible = (name == "Curses")
    relicsFrame.Visible = (name == "Relics")
    if name == "Curses" then
        pcall(drawCurses, true)
    elseif name == "Relics" then
        pcall(drawRelics, true)
    end
end

for i, name in { "Abilities", "Curses", "Relics" } do
    btns[name] = D.button(strip, at(4 + (i - 1) * 100, 3), at(96, 24), name, D.ROW, function()
        openPage(name)
    end)
end
openPage("Abilities")

-- Keep active Curses/Relics page refreshed while visible
task.spawn(function()
    while not lib.Unloaded do
        if lib:IsShown() and T.Frame.Visible then
            if activePage == "Curses" then
                pcall(drawCurses)
            elseif activePage == "Relics" then
                pcall(drawRelics)
            end
        end
        task.wait(2)
    end
end)

return { open = openPage, drawCurses = drawCurses, drawRelics = drawRelics }

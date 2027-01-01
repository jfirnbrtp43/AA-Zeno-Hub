-- Section layout (user, 2026-11-20: small sections like Performance sat under huge lists and nobody found them).
-- Runs once after every module has added its boxes. One table says, per tab, which box goes in which column and in what order;
-- tall lists get a height cap (they scroll inside their box instead of pushing everything below them out of sight), setup-once
-- boxes start collapsed (their title stays visible). A box that is not named keeps its side and goes after the named ones; a
-- named box that does not exist in this mode (lobby / match) is skipped. Measured heights: docs/features/ui-layout.md.
local Hub = ...
local Core = Hub.Core
local UI = Hub.UI
if not UI then
    return {}
end

-- left / right = box titles, top first. height = max height in px. collapsed = start closed.
local SPEC = {
    Plan = { left = { "Plan" }, right = { "Modes" } },
    ["AutoPlay"] = { left = { "Auto Play", "Team", "Unit Limits", "Map Picker" } },
    Units = { left = { "Units" } },
    -- Game and Lobby: src/lobbypages.lua shows them page by page
    Game = {
        left = { "Performance", "Gameplay", "Auto Skip Wave", "Abilities", "Auto Sell", "Auto Leave", "Game Finished", "Auto Modifier" },
        right = { "Modifier Priority" },
    },
    Lobby = {
        right = {
            "Auto Summoner - Special",
            "Auto Summoner - Legacy",
            "Auto Summoner - Event",
            "Shop",
            "Gambler's Shop",
            "Inventory",
            "Auto Summon Banner",
        },
    },
    Joiner = {
        left = { "Cycle Farmer", "Party Farming", "Team Loadout" }, -- src/joinerpage.lua shows them page by page
        right = {
            "World Joiner",
            "Legend Joiner",
            "Raid Joiner",
            "Artifact Joiner",
            "Challenge Joiner",
            "Daily Challenge Joiner",
            "Portal Joiner",
            "Relic Farm",
            "Takedown Farm",
            "Auto Join Setting",
            "Server",
        },
    },
    Mansion = { left = { "Infinity Mansion" } },
    Dungeon = {
        left = { "Dungeon Run", "Treasures and Curses" },
        right = { "Rooms" },
    },
    Summer = {
        left = { "Summer Hunt", "Weather Teams" },
        right = { "Summer Shop", "Summer Merchant", "Summer Skins", "Custom Card Priority", "Custom Weather Card Priority" },
        height = { ["Custom Card Priority"] = 320, ["Custom Weather Card Priority"] = 320 },
    },
    Misty = {
        left = { "Village Forge", "Evolve Materials" },
        right = { "Misty Village Joiner", "Defenses" },
    },
    Halloween = {
        left = { "Halloween Banner" },
        right = { "Halloween Candy Shop", "Halloween Skins" },
    },
    Stadium = {
        left = { "Stadium Auto Play", "In the Match", "Survival Walls", "NPC Challenges" },
        right = { "Auto Play Settings", "Team", "Unit Limits", "Stadium Shop", "Place Order", "Upgrade Order", "Stadium Shop Buy Order" },
        height = { ["Place Order"] = 260, ["Upgrade Order"] = 260, ["Stadium Shop Buy Order"] = 260 },
    },
    -- Macro, Info and Settings: src/hubpages.lua shows the boxes page by page
    Macro = { left = { "My Macros", "Timing" }, right = { "Stage Macros", "When It Goes Wrong", "Screen" } },
    Webhook = { left = { "Discord", "Pings You" }, right = { "Posts" } },
    Misc = { left = { "Character", "Recording" }, right = { "Other Players" } },
    Info = {
        left = { "Currencies", "Heaven's Stadium", "Equipped Units", "Opens per Banner" },
        right = { "Earned This Session", "Session Report" },
    },
    Settings = {
        left = { "Window", "About", "Reconnect", "Leave the Match If" },
        right = { "Automatic", "Stuck Games", "Summer Hunt Report" },
    },
}

-- a named groupbox, or a tabbox that has a Name (set by its module)
local function find(tab, n)
    if tab.Groupboxes[n] then
        return tab.Groupboxes[n]
    end
    for _, tb in tab.Tabboxes or {} do
        if tb.Name == n then
            return tb
        end
    end
end

local function arrange(tab, spec)
    local sides = tab.Sides
    local named = {}
    for _, list in { spec.left or {}, spec.right or {} } do
        for _, n in list do
            local gb = find(tab, n)
            if gb then
                named[gb.BoxHolder] = true
            end
        end
    end
    -- boxes nobody named (a tabbox, a new module's box) are collected before anything moves; they stay on their side, after the named ones
    local rest = { {}, {} }
    for i = 1, 2 do
        for _, c in sides[i]:GetChildren() do
            if c:IsA("Frame") and c.LayoutOrder == 0 and not named[c] then
                table.insert(rest[i], c)
            end
        end
    end
    for i, list in { spec.left or {}, spec.right or {} } do
        local order = {}
        for _, n in list do
            local gb = find(tab, n)
            if gb then
                table.insert(order, gb.BoxHolder)
            end
        end
        for _, c in rest[i] do
            table.insert(order, c)
        end
        -- leaving and re-entering the parent puts a box last among equal LayoutOrders, so doing it in order sorts the column
        for _, holder in order do
            holder.Parent = nil
            holder.Parent = sides[i]
        end
    end
    for n, h in spec.height or {} do
        local gb = tab.Groupboxes[n]
        if gb then
            gb.MaxHeight = h
            gb:Resize()
        end
    end
    for n in spec.collapsed or {} do
        local gb = tab.Groupboxes[n]
        if gb then
            gb:SetCollapsed(true)
        end
    end
end

for key, spec in SPEC do
    local tab = UI.Tabs[key]
    if tab and tab.Groupboxes and tab.Sides then
        local ok, err = pcall(arrange, tab, spec)
        if not ok then
            Core.log("ERROR layout", key, err)
        end
    end
end

return {}

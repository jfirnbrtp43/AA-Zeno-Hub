-- Plan tab: Pause Joiners, a live status line, and every joinable mode's on/off switch in priority order.
-- Each switch is the same one the mode's own tab has (Joiner.modeEnabled / setModeEnabled); settings stay in those tabs.
local Hub = ...
local Core = Hub.Core
local Plan = {}

local function J()
    return Hub.Joiner
end
local function call(name, ...)
    local j = J()
    if not (j and j[name]) then
        return nil
    end
    local ok, a = pcall(j[name], ...)
    return ok and a or nil
end

-- Red badge on every tab while paused (own ScreenGui, destroyed on unload).
local badgeGui, badge
local function setBadge(on)
    if not badge then
        return
    end
    badge.Visible = on and true or false
end
pcall(function()
    badgeGui = Instance.new("ScreenGui")
    badgeGui.Name = "ZenoPausedBadge"
    badgeGui.ResetOnSpawn = false
    badgeGui.DisplayOrder = 104
    badgeGui.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
    badge = Instance.new("TextLabel")
    badge.AnchorPoint = Vector2.new(0.5, 0)
    badge.Position = UDim2.new(0.5, 0, 0, 6)
    badge.Size = UDim2.fromOffset(150, 24)
    badge.BackgroundColor3 = Color3.fromRGB(200, 40, 40)
    badge.TextColor3 = Color3.new(1, 1, 1)
    badge.Font = Enum.Font.GothamBold
    badge.TextSize = 13
    badge.Text = "JOINERS PAUSED"
    badge.Visible = false
    Instance.new("UICorner", badge).CornerRadius = UDim.new(0, 6)
    badge.Parent = badgeGui
end)
table.insert(Hub.connections, {
    Disconnect = function()
        pcall(function()
            badgeGui:Destroy()
        end)
    end,
})

-- ---- Why? ------------------------------------------------------------------------------------------------------------------------------------
-- The joiner's own reasons in plain words, with the setting that changes them. fix = option ids, or a tab and box (Library:ShowSettings).
local WHY = {
    ["no world"] = "Pick a world first",
    ["no portal selected"] = "Pick a portal first",
    ["no portal in inventory"] = "No portal left that fits",
    ["done"] = "Already played, waits for the next one",
    ["reward not wanted"] = "The reward is not on your list",
    ["no tries left"] = "No tries left today",
    ["locked"] = "Not unlocked yet",
    ["floor locked"] = "Floor not unlocked yet",
    ["infinite stage locked"] = "Infinite stage not unlocked yet",
    ["no free pad"] = "All pads are taken",
    ["no open stage"] = "No stage is open now",
    ["no key"] = "No Dungeon Run Key",
    ["not started"] = "Auto Start Dungeon is off",
    ["nothing to farm"] = "No unit left to farm",
    ["waiting"] = "Waiting",
    ["error"] = "Error, trying again",
    ["paused"] = "Paused",
}
local FIX = {
    World = { ["no world"] = "JoinWorldWorld" },
    Legend = { ["no world"] = "JoinLegendWorld" },
    Raid = { ["no world"] = "JoinRaidWorld", ["no tries left"] = "JoinRaidWorld" },
    Portal = { ["no portal selected"] = "JoinPortalSelect", ["no portal in inventory"] = "JoinPortalSelect" },
    Challenge = { ["reward not wanted"] = "JoinChallengeReward" },
    ["Dungeon Run"] = { ["not started"] = "DungeonStart", ["no key"] = "DungeonNeedKey" },
    ["Misty Village"] = { ["no open stage"] = "JoinMistyStage" },
}
local JOBS = { -- Lobby.hold's job names
    claim = { "claiming rewards" },
    shop = { "gold shop", "Lobby", "Shop" },
    gambler = { "Gambler's Shop", "Lobby", "Gambler's Shop" },
    stars = { "opening stars", "Lobby" },
    summon = { "summons", "Lobby" },
}
local BOX = {
    ["Infinity Mansion"] = { "Joiner", "Infinity Mansion Joiner" },
    ["Relic Farm"] = { "Joiner", "Relic Farm" },
    ["Takedown Farm"] = { "Joiner", "Takedown Farm" },
    ["Dungeon Run"] = { "Dungeon" },
    ["Misty Village"] = { "Misty", "Misty Village Joiner" },
    ["Misty Tower"] = { "Misty" },
    ["Summer Hunt"] = { "Summer", "Summer Hunt" },
    ["Heaven's Stadium"] = { "Stadium" },
}

local function sentence(s)
    return (tostring(s):gsub("^%l", string.upper))
end
-- Why a mode is not being joined, in words, and the option id that fixes it.
function Plan.reason(name)
    local raw = J() and J().reasons and J().reasons[name]
    if not raw then
        return nil
    end
    return WHY[raw] or sentence(raw), FIX[name] and FIX[name][raw]
end
-- The settings of one mode (Library:ShowSettings): what blocks it, its own box or tab, its team.
function Plan.spec(name)
    local _, id = Plan.reason(name)
    local where = BOX[name] or { "Joiner", name .. " Joiner" }
    local spec = { { tab = where[1], box = where[2] }, { title = "Team", ids = { "JoinTeam" .. tostring(J().mode_keys[name]) } } }
    if name == "Summer Hunt" then
        table.insert(spec, { tab = "Summer", box = "Weather Teams" })
    end -- it has its own teams
    if id then
        table.insert(spec, 1, { title = "Change this", ids = { id } })
    end
    return spec
end
-- The modes that will be played, first to last: { name, sub } (sub only for Cycle Farmer steps).
function Plan.queue()
    local out = {}
    local cyc = Core.config.cycle
    if Hub.Cycle and cyc and Hub.Cycle.active() then
        local list = {}
        for n = 1, #cyc.steps do
            local s = cyc.steps[n]
            if type(s) == "table" and J().mode_keys[s.mode] then
                table.insert(list, s)
            end
        end
        for n = 0, #list - 1 do
            local k = cyc.i + n
            if k > #list and not cyc.loop then
                break
            end
            local s = list[(k - 1) % #list + 1]
            table.insert(out, { name = s.mode, sub = ("%d of %d wins"):format(n == 0 and cyc.wins or 0, s.wins or 1) })
        end
        return out, true
    end
    for _, n in call("orderNames") or {} do
        if call("modeEnabled", n) then
            table.insert(out, { name = n })
        end
    end
    return out, false
end
-- One line for "what is it doing and why", plus the ShowSettings spec that changes it (nil = nothing to change).
function Plan.headline()
    local queue, cycling = Plan.queue()
    if Hub.mode ~= "lobby" then
        for name, m in { ["Summer Hunt"] = Hub.Summer, ["Heaven's Stadium"] = Hub.Stadium, ["Takedown Farm"] = Hub.Takedown } do
            local ok, on = pcall(function()
                return m.piloting()
            end)
            if ok and on then
                return name .. " is playing"
            end
        end
        local auto = Core.config.auto or {}
        if cycling then
            return "Cycle Farmer: " .. queue[1].name .. ", " .. queue[1].sub, { { tab = "Joiner", box = "Cycle Farmer" } }
        end
        if auto.next and auto.replay then
            return "Plays the next stage, or repeats when there is none", { { ids = { "AutoNext", "AutoReplay" } } }
        end
        if auto.replay then
            return "Auto Replay is on, so this stage repeats", { { ids = { "AutoReplay" } } }
        end
        if auto.next then
            return "Auto Next is on, so the next stage follows", { { ids = { "AutoNext" } } }
        end
        return "In a match, the next one starts from the lobby"
    end
    if call("paused") then
        return "Joiners are paused", { { ids = { "PlanPause" } } }
    end
    local waits = Hub.Lobby and Hub.Lobby.waitsFor
    if waits then
        local job = JOBS[waits]
        local event = tostring(waits):match("^(%l+) %l+$") -- "summer merchant", "halloween shop"
        if not job and (event == "summer" or event == "halloween") then
            return "Waiting for " .. waits, { { tab = sentence(event) } }
        end
        return "Waiting for " .. (job and job[1] or tostring(waits)), job and job[2] and { { tab = job[2], box = job[3] } } or nil
    end
    if Hub.Party and Hub.Party.following() then
        return "Following the host", { { tab = "Joiner", box = "Party Farming" } }
    end
    if #queue == 0 then
        return "Nothing to join, switch a mode on"
    end
    local now = tostring((call("status") or {}).now)
    if now:find("%(joining%)") or now:find("%(trying%)") then
        return "Joining " .. now:gsub(" %(.*", "")
    end
    if not cycling then -- the first mode nothing speaks against; all blocked = the reason of the top one
        for _, q in queue do
            if not Plan.reason(q.name) then
                return "Next: " .. q.name
            end
        end
    end
    local why, id = Plan.reason(queue[1].name)
    if why then
        return queue[1].name .. ": " .. why, id and { { ids = { id } } } or nil
    end
    return "Next: " .. queue[1].name
end

-- What a mode is set to, for the Plan and Joiner tabs: where = one line, map = its picture, team = team slot, missing = nothing picked yet.
local MAP = { -- modes without a world of their own, or with none picked yet
    World = "namek_cartoon",
    Legend = "space_center",
    Raid = "west_city",
    Portal = "jjk_finger",
    ["Infinity Mansion"] = "thriller_bark",
    Challenge = "hxhant",
    ["Daily Challenge"] = "karakura3",
    ["Relic Farm"] = "fate",
    ["Takedown Farm"] = "aot",
    ["Dungeon Run"] = "overlord_tomb",
    ["Summer Hunt"] = "golden_city",
    ["Misty Village"] = "swordsmith_night",
    ["Misty Tower"] = "swordsmith",
    ["Heaven's Stadium"] = "heavens_arena",
}
local function mapOf(world, field)
    local found
    for _, w in Hub.Game.data("Worlds") do
        if w.name == world and (not found or field and w[field]) then
            found = w.map
        end
    end
    return found
end
local function picked(set, one, many, none)
    local list = Core.keys(set)
    return #list == 0 and none or #list == 1 and (one or tostring(list[1])) or ("%d %s"):format(#list, many), #list == 0
end
local INFO = {
    World = function(c)
        local w = c.world
        if w.highest and w.act ~= "Infinite" then
            return "Furthest unlocked act" .. (w.hard and ", Hard" or ""), mapOf(w.world) or "namek_cartoon"
        end
        return w.world and ("%s, %s%s"):format(w.world, w.act, w.hard and ", Hard" or "") or "No world picked", mapOf(w.world), not w.world
    end,
    Legend = function(c)
        local w = c.legend
        return w.world and w.world .. ", " .. w.stage or "No world picked", mapOf(w.world, "legend_stage"), not w.world
    end,
    Raid = function(c)
        local w = c.raid
        return w.world and w.world .. ", " .. w.level or "No world picked", mapOf(w.world, "raid_world"), not w.world
    end,
    Artifact = function(c)
        local name = c.artifact.stage
        return name and name:gsub(" %(Artifact%)$", "") or "This week's bonus stage", mapOf(name) or "shibuya"
    end,
    ["Infinity Mansion"] = function(c)
        return "Highest room" .. (c.mansion.hard and ", Hard" or "")
    end,
    Challenge = function(c)
        return (picked(c.challenge.rewards, "1 reward picked", "rewards picked", "Any reward"))
    end,
    ["Daily Challenge"] = function()
        return "Today's challenge"
    end,
    Portal = function(c)
        local p = c.portal
        local name, none = picked(p.portals, nil, "portals", "No portal picked")
        return none and name or ("%s, tier %d to %d"):format(name, p.min, p.max), nil, none
    end,
    ["Relic Farm"] = function()
        local name, none = picked(Core.config.relics and Core.config.relics.want, nil, "relics", "No relic picked")
        return name, nil, none
    end,
    ["Takedown Farm"] = function(c)
        local units = {} -- a saved unit the Takedown list no longer offers does not count
        for _, id in Hub.Takedown and Hub.Takedown.list() or {} do
            units[id] = c.takedown.units and c.takedown.units[id]
        end
        local name, none = picked(units, "1 unit", "units", "No unit picked")
        return none and name or ("%s, %s"):format(name, c.takedown.goal or "Takedowns"), nil, none
    end,
    ["Dungeon Run"] = function()
        return "Settings in the Dungeon tab"
    end,
    ["Summer Hunt"] = function()
        return "Settings in the Summer tab"
    end,
    ["Misty Village"] = function(c)
        return tostring(c.misty.stage)
    end,
    ["Misty Tower"] = function(c)
        return c.tower.replay and "Floor " .. c.tower.floor or "Next floor"
    end,
    ["Heaven's Stadium"] = function()
        return tostring(Core.config.stadium and Core.config.stadium.mode or "Settings in the Stadium tab")
    end,
}
function Plan.info(name)
    local c = Core.config.joiner
    local ok, where, map, missing = pcall(INFO[name], c)
    if not ok then
        Core.log("ERROR plan info", name, where)
        where, map, missing = "-", nil, false
    end
    local key = J().mode_keys[name]
    local team = c.team[key]
    if name == "Heaven's Stadium" and tostring(where):find("Survival") then
        team = c.team.stadium_survival or team
    end
    local own = key == "summer" or key == "takedown" -- both put on their own team
    return { where = where, map = map or MAP[name], missing = missing == true, team = not own and team or nil, own = own }
end
function Plan.teamText(info)
    return info.own and "Its own team" or info.team and "Team " .. info.team or "Your hotbar"
end
-- Can this mode be played? state "OK" (nothing known against it), "WAITS" (the joiner tries again later) or "FIX" (the player has to change something), and why.
function Plan.check(name, info)
    info = info or Plan.info(name)
    if info.missing then
        return "FIX", info.where
    end
    local why, id = Plan.reason(name)
    if why then
        return id and "FIX" or "WAITS", why
    end
    return "OK", Plan.teamText(info)
end

local Tabs = Hub.UI and Hub.UI.Tabs
local T = Tabs and Tabs.Plan
local lib = Hub.UI and Hub.UI.Library
local D = Hub.UIKit and Hub.UIKit.draw
task.spawn(function() -- the team pictures: read in the lobby, also after a team was changed there
    while Hub.mode == "lobby" and getgenv().ZenoHub == Hub do
        call("rememberTeams")
        task.wait(20)
    end
end)
if not (T and lib and D) then
    setBadge(call("paused") == true)
    return Plan
end

-- ---- window: the order of every mode on the left, what is next and a check on the right (the user picked it from three mockups, 2027-01-01) --------
local at, RIGHT = UDim2.fromOffset, Enum.TextXAlignment.Right
local TS, UIS = game:GetService("TweenService"), game:GetService("UserInputService")
-- The real switch and button: not drawn here (the strip and the report card have them), the settings search and Show Me still find them.
local top = T:AddLeftGroupbox("Plan", "list-checks")
local refresh
local pauseTg = top:AddToggle("PlanPause", {
    Text = "Pause Joiners",
    Tooltip = "Stops new matches from starting; a match or queue already under way finishes. Claims and summons keep running.",
    Default = call("paused") == true,
    Callback = function(v)
        call("setPaused", v)
        setBadge(v)
        refresh()
    end,
})
for _, s in T.Sides do
    s.Visible = false
end
local HEAD, GAP = 30, 8
local strip = T:AddTopStrip(HEAD)
D.text(strip, at(12, 0), UDim2.new(1, -240, 1, 0), "Plays from top to bottom", 14)
D.text(strip, UDim2.new(1, -230, 0, 0), at(166, HEAD), "Pause Joiners", 13, D.DIM, RIGHT)
local drawPause = D.switch(strip, UDim2.new(1, -56, 0, 3), function()
    return call("paused") == true
end, function(v)
    pauseTg:SetValue(v)
    call("setPaused", v) -- the toggle's own callback runs a moment later, the switch is drawn now
end, D.RED, D.GREY)
local page = D.new("Frame", { BackgroundTransparency = 1, Position = at(0, HEAD + 9), Size = UDim2.new(1, 0, 1, -HEAD - 9) }, T.Frame)

local function openMode(name)
    lib:ShowSettings(name, (Plan.reason(name)), Plan.spec(name))
end

-- ---- the order ----
local PITCH = 36
local function names()
    local list = call("orderNames")
    return type(list) == "table" and #list > 0 and list or (J() and J().mode_names) or {}
end
local list = D.new("ScrollingFrame", {
    Size = UDim2.new(0.5, 0, 1, 0),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    ScrollingDirection = Enum.ScrollingDirection.Y,
}, page)
local frame = D.new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
local modesBox = T:AddRightGroupbox("Modes", "list")
local holder = modesBox:AddUIPassthrough("PlanModeList", { Instance = frame, Height = #names() * PITCH + 4 })
holder.Row.Parent = list -- the settings search borrows it from here and gives it back

local rows, drag = {}, nil
local function rowAt(i)
    return at(2, 2 + (i - 1) * PITCH)
end
local function drawRows()
    if drag then
        return
    end
    local order = names()
    for i, r in rows do
        local n = order[i]
        r.frame.Visible = n ~= nil
        if n then
            local on = call("modeEnabled", n) == true
            local info = Plan.info(n)
            r.name, r.num.Text, r.label.Text = n, i .. ".", n
            r.label.TextColor3 = on and D.WHITE or D.DIM
            r.picture(info.map, not on)
            r.edge.Color = on and (Plan.check(n, info) == "FIX" and D.AMBER or D.GREEN) or Color3.new()
            r.up.Visible, r.down.Visible = i > 1, i < #order
            r.switch()
            r.frame.Position = rowAt(i)
        end
    end
end
for i = 1, #names() do
    local r = { i = i }
    r.frame, r.edge = D.box(frame, rowAt(i), UDim2.new(1, -12, 0, PITCH - 5))
    local art = D.new("Frame", { Size = UDim2.new(0.55, 0, 1, 0), BackgroundTransparency = 1 }, r.frame)
    r.picture = D.mapPicture(art, 8, { 0.15, 1 })
    r.num = D.over(D.text(r.frame, at(9, 0), UDim2.new(0, 24, 1, 0), "", 13))
    r.label = D.over(D.text(r.frame, at(34, 0), UDim2.new(1, -160, 1, 0), "", 14))
    r.hit = D.new("TextButton", { Size = UDim2.new(1, -122, 1, 0), BackgroundTransparency = 1, Text = "", ZIndex = 4 }, r.frame)
    r.switch = D.switch(r.frame, UDim2.new(1, -55, 0, 3), function()
        return r.name ~= nil and call("modeEnabled", r.name) == true
    end, function(v)
        call("setModeEnabled", r.name, v)
        task.defer(refresh)
    end, nil, D.GREY)
    local function arrow(x, s, dir)
        return D.button(r.frame, UDim2.new(1, x, 0, 3), at(27, 24), s, D.GREY, function()
            call("moveMode", r.name, dir)
            refresh()
        end)
    end
    r.up, r.down = arrow(-118, "^", -1), arrow(-87, "v", 1)
    r.hit.InputBegan:Connect(function(io) -- mouse only: a finger scrolls the list and has the arrows
        if io.UserInputType == Enum.UserInputType.MouseButton1 then
            drag = { r = r, y = io.Position.Y, name = r.name }
        end
    end)
    r.hit.MouseButton1Click:Connect(function()
        if not r.moved then
            openMode(r.name)
        end
    end)
    rows[i] = r
end
table.insert(
    Hub.connections,
    UIS.InputChanged:Connect(function(io)
        if not drag or io.UserInputType ~= Enum.UserInputType.MouseMovement then
            return
        end
        local r = drag.r
        local dy = (io.Position.Y - drag.y) * (PITCH - 5) / r.frame.AbsoluteSize.Y -- the window is scaled with the screen
        if not drag.to and math.abs(dy) < 6 then
            return
        end
        r.moved = true
        r.frame.ZIndex = 5
        r.frame.Position = rowAt(r.i) + at(0, dy)
        drag.to = math.clamp(math.floor(r.i + dy / PITCH + 0.5), 1, #names())
        for i, x in rows do -- the others make room
            if x ~= r then
                local to = i + (i > r.i and i <= drag.to and -1 or i < r.i and i >= drag.to and 1 or 0)
                TS:Create(x.frame, TweenInfo.new(0.12), { Position = rowAt(to) }):Play()
            end
        end
    end)
)
table.insert(
    Hub.connections,
    UIS.InputEnded:Connect(function(io)
        if not drag or io.UserInputType ~= Enum.UserInputType.MouseButton1 then
            return
        end
        local d = drag
        local r = d.r
        r.frame.ZIndex = 1
        if d.to and d.to ~= r.i then
            local before = rows[d.to + (d.to > r.i and 1 or 0)]
            call("placeMode", d.name, before and before.name or nil)
        end
        task.delay(0.13, function() -- after the slide, or it would move the rows once more; a click that ends a drag opens nothing
            r.moved, drag = false, nil
            refresh()
        end)
    end)
)

-- ---- what is next ----
local side = D.new("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.5, 6, 0, 0), Size = UDim2.new(0.5, -10, 1, -2) }, page)
local HERO, AWAY = 132, 58
local hero = D.box(side, at(0, 2), UDim2.new(1, 0, 0, HERO), D.DARK, D.PURPLE, 10)
local heroPicture = D.mapPicture(hero, 10, { 0.1, 0.55 })
local heroTop = D.over(D.text(hero, at(12, 7), UDim2.new(1, -24, 0, 16), "", 12))
local heroName = D.over(D.text(hero, at(12, 22), UDim2.new(1, -24, 0, 28), "", 23))
local heroWhere = D.over(D.text(hero, at(12, 50), UDim2.new(1, -24, 0, 18), "", 14))
local heroTeam = D.over(D.text(hero, at(12, 76), UDim2.new(1, -24, 0, 46), "", 14))
local heroCells = D.new("Frame", { Position = at(12, 78), Size = at(300, 42), BackgroundTransparency = 1 }, hero)
local setCells = D.teamCells(heroCells, at(0, 0), 42, 7)
local heroHit = D.new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", ZIndex = 12 }, hero)
local heroMode
heroHit.MouseButton1Click:Connect(function()
    if heroMode then
        openMode(heroMode)
    end
end)
local function drawHero(queue, cycling)
    local q = queue[1]
    if not cycling then -- the first one nothing speaks against, as the joiner does it
        for _, x in queue do
            if Plan.check(x.name) == "OK" then
                q = x
                break
            end
        end
    end
    heroMode = q and q.name
    heroTop.Text = call("paused") and "JOINERS PAUSED" or cycling and "CYCLE FARMER" or Hub.mode == "lobby" and "UP NEXT" or "NEXT FROM THE LOBBY"
    heroTop.TextColor3 = call("paused") and D.AMBER or D.WHITE
    local info = q and Plan.info(q.name)
    heroPicture(info and info.map or "lobby", not q)
    heroName.Text = q and q.name or "Nothing to play"
    heroWhere.Text = info and info.where .. (q.sub and ", " .. q.sub or "") or "Switch a mode on in the list."
    local units = info and info.team and call("teamUnits", info.team)
    heroCells.Visible = units ~= nil
    heroTeam.Text = info and not units and Plan.teamText(info) or ""
    setCells(units)
end

-- ---- check before bed ----
local check = D.box(side, at(0, HERO + GAP + 2), UDim2.new(1, 0, 1, -HERO - AWAY - 2 * GAP - 4), D.DARK)
D.text(check, at(12, 6), UDim2.new(1, -24, 0, 20), "Check Before Bed", 15)
local lines = D.new("ScrollingFrame", {
    Position = at(8, 30),
    Size = UDim2.new(1, -10, 1, -36),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, check)
D.new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, lines)
D.new("UIPadding", { PaddingLeft = UDim.new(0, 2), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 2) }, lines)
local checks = {}
local function line(i, name, value, state, fn)
    local c = checks[i]
    if not c then
        c = {}
        c.frame, c.edge = D.box(lines, at(0, 0), UDim2.new(1, 0, 0, 31), D.ROW, nil, 7)
        c.frame.LayoutOrder = i
        c.name = D.text(c.frame, at(9, 0), UDim2.new(0, 102, 1, 0), "", 12, D.DIM)
        c.value = D.text(c.frame, at(112, 0), UDim2.new(1, -166, 1, 0), "", 12)
        c.value.TextWrapped = true
        c.state = D.text(c.frame, UDim2.new(1, -56, 0, 0), UDim2.new(0, 48, 1, 0), "", 12, nil, RIGHT)
        local hit = D.new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", ZIndex = 5 }, c.frame)
        hit.MouseButton1Click:Connect(function()
            if c.fn then
                c.fn()
            end
        end)
        checks[i] = c
    end
    local color = (state == "FIX" or state == "WAITS") and D.AMBER or nil
    c.frame.Visible, c.fn = true, fn
    c.name.Text, c.value.Text, c.state.Text = name, value, state
    c.value.TextColor3, c.state.TextColor3 = color or D.WHITE, color or D.MINT
    c.edge.Color = state == "FIX" and D.AMBER or Color3.new()
end
local function afterMatch()
    local auto = Core.config.auto or {}
    return auto.next and auto.replay and "Next stage, or repeat" or auto.replay and "Repeats the stage" or auto.next and "Next stage" or "Back to the lobby"
end
local function drawChecks(queue, cycling)
    local headline, fix = Plan.headline()
    local function show(title, spec)
        return spec and function()
            lib:ShowSettings(title, headline, spec)
        end or nil
    end
    local n = 1
    if Hub.mode == "lobby" then
        line(1, "Now", headline, fix and "FIX" or "OK", show("Why?", fix))
    else
        local ok, stage, where = pcall(function()
            return Hub.Game.stage(Hub.Game.loader().LevelData)
        end)
        line(1, "Now", ok and stage and stage .. (where and ", " .. where:gsub(" %(Artifact%)$", "") or "") or "In a match", "OK")
    end
    for _, q in queue do
        n += 1
        local state, why = Plan.check(q.name)
        line(n, q.name, q.sub and state == "OK" and q.sub or why, state, function()
            openMode(q.name)
        end)
    end
    n += 1
    if #queue == 0 then
        line(n, "Modes", "All switched off", "FIX")
        n += 1
    end
    -- in a match the headline knows when something else decides (Cycle Farmer, a farm that plays on)
    local other = Hub.mode ~= "lobby" and not (fix and fix[1].ids) and not headline:find("^In a match")
    line(n, "After a Match", other and headline or afterMatch(), "OK", show("After a Match", other and fix or { { ids = { "AutoNext", "AutoReplay" } } }))
    for i = n + 1, #checks do
        checks[i].frame.Visible = false
    end
end

-- ---- report ----
local away = D.box(side, UDim2.new(0, 0, 1, -AWAY), UDim2.new(1, 0, 0, AWAY), D.DARK)
D.text(away, at(12, 9), UDim2.new(1, -140, 0, 20), "While You Were Away", 14)
D.text(away, at(12, 30), UDim2.new(1, -140, 0, 16), "Gains, lost time, what to fix.", 12, D.DIM)
D.button(away, UDim2.new(1, -118, 0, 15), at(106, 28), "Show Report", Color3.fromRGB(70, 100, 230), function()
    if Hub.Report and Hub.Report.show then
        Hub.Report.show()
    end
end).TextSize = 13

local function draw()
    drawPause()
    if not (T.Frame.Visible and lib:IsShown()) then
        return
    end
    local queue, cycling = Plan.queue()
    drawRows()
    drawHero(queue, cycling)
    drawChecks(queue, cycling)
end
refresh = function()
    local ok, err = pcall(draw)
    if not ok then
        Core.log("ERROR plan tab", err)
    end
end
refresh()
T.Frame:GetPropertyChangedSignal("Visible"):Connect(refresh)
lib.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(refresh)
task.spawn(function()
    while not lib.Unloaded do
        local p = call("paused") == true
        setBadge(p)
        if pauseTg.Value ~= p then
            pcall(pauseTg.SetValue, pauseTg, p, true)
        end
        refresh()
        task.wait(2)
    end
end)

return Plan

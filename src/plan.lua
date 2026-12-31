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

local Tabs = Hub.UI and Hub.UI.Tabs
local T = Tabs and Tabs.Plan
local lib = Hub.UI and Hub.UI.Library
if not (T and lib) then
    setBadge(call("paused") == true)
    return Plan
end

local top = T:AddLeftGroupbox("Plan", "list-checks")
local pauseTg = top:AddToggle("PlanPause", {
    Text = "Pause Joiners",
    Tooltip = "Stops new matches from starting; a match or queue already under way finishes. Claims and summons keep running.",
    Default = call("paused") == true,
    Callback = function(v)
        call("setPaused", v)
        setBadge(v)
    end,
})
local lblNow = top:AddLabel("Now: -", true)
local lblNext = top:AddLabel("Next: -", true)
local lblNote = top:AddLabel("", true)
lblNote:SetVisible(false)

local box = T:AddRightGroupbox("Modes", "list")
box:AddLabel("The top mode that is on and available is joined first; use the arrows to reorder. Settings are in each mode's own tab.", true)

-- Rows: number, name, ON/OFF button, up / down.
local S = lib.Scheme
local frame = Instance.new("Frame")
frame.BackgroundTransparency = 1
frame.Size = UDim2.fromScale(1, 1)
local lay = Instance.new("UIListLayout")
lay.Padding = UDim.new(0, 4)
lay.SortOrder = Enum.SortOrder.LayoutOrder
lay.Parent = frame

local rows = {}
local function names()
    local list = call("orderNames")
    if type(list) ~= "table" or #list == 0 then
        list = (J() and J().mode_names) or {}
    end
    return list
end
local initial = names()
local function btn(parent, text, x, w)
    local b = Instance.new("TextButton")
    b.AnchorPoint = Vector2.new(1, 0.5)
    b.Position = UDim2.new(1, x, 0.5, 0)
    b.Size = UDim2.fromOffset(w, 20)
    b.Text = text
    b.TextSize = 13
    b.FontFace = S.Font
    b.TextColor3 = S.FontColor
    b.BackgroundColor3 = S.OutlineColor
    b.AutoButtonColor = false
    b.BorderSizePixel = 0
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
    b.Parent = parent
    return b
end
local function refresh()
    local list = names()
    for i, r in rows do
        local n = list[i]
        r.frame.Visible = n ~= nil
        if n then
            r.name = n
            r.num.Text = i .. "."
            r.label.Text = n
            local on = call("modeEnabled", n) == true
            r.tog.Text = on and "ON" or "OFF"
            r.tog.BackgroundColor3 = on and S.AccentColor or S.OutlineColor
            r.up.Visible, r.down.Visible = i > 1, i < #list
        end
    end
end
for i = 1, #initial do
    local r = {}
    r.frame = Instance.new("Frame")
    r.frame.Size = UDim2.new(1, 0, 0, 28)
    r.frame.BackgroundColor3 = S.MainColor
    r.frame.LayoutOrder = i
    Instance.new("UICorner", r.frame).CornerRadius = UDim.new(0, 8)
    r.frame.Parent = frame
    r.num = Instance.new("TextLabel")
    r.num.BackgroundTransparency = 1
    r.num.Position = UDim2.fromOffset(6, 0)
    r.num.Size = UDim2.fromOffset(24, 28)
    r.num.TextSize = 13
    r.num.FontFace = S.Font
    r.num.TextColor3 = S.FontColor
    r.num.Parent = r.frame
    r.label = Instance.new("TextLabel")
    r.label.BackgroundTransparency = 1
    r.label.Position = UDim2.fromOffset(32, 0)
    r.label.Size = UDim2.new(1, -150, 1, 0)
    r.label.TextSize = 14
    r.label.FontFace = S.Font
    r.label.TextColor3 = S.FontColor
    r.label.TextXAlignment = Enum.TextXAlignment.Left
    r.label.TextTruncate = Enum.TextTruncate.AtEnd
    r.label.Parent = r.frame
    r.tog = btn(r.frame, "OFF", -56, 40)
    r.up = btn(r.frame, "^", -30, 20)
    r.down = btn(r.frame, "v", -6, 20)
    r.tog.MouseButton1Click:Connect(function()
        if r.name then
            call("setModeEnabled", r.name, not (call("modeEnabled", r.name) == true))
        end
        refresh()
    end)
    r.up.MouseButton1Click:Connect(function()
        if r.name then
            call("moveMode", r.name, -1)
        end
        refresh()
    end)
    r.down.MouseButton1Click:Connect(function()
        if r.name then
            call("moveMode", r.name, 1)
        end
        refresh()
    end)
    rows[i] = r
end
box:AddUIPassthrough("PlanModeList", { Instance = frame, Height = #initial * 32 })
refresh()

-- ---- Up next: the modes that will be played as blocks; drag to reorder, click for that mode's settings ----------------------------------------------
local UIS = game:GetService("UserInputService")
local TS = game:GetService("TweenService")
local W, GAP, H = 142, 20, 62
local COLOR = {
    now = Color3.fromRGB(0, 170, 75),
    next = Color3.fromRGB(108, 60, 200),
    blocked = Color3.fromRGB(190, 105, 20),
    idle = Color3.fromRGB(70, 62, 92),
}
local function make(class, props, parent)
    local o = Instance.new(class)
    for k, v in props do
        o[k] = v
    end
    o.Parent = parent
    return o
end
local function text(parent, props)
    props.BackgroundTransparency, props.FontFace = 1, S.Font
    props.TextColor3 = props.TextColor3 or S.FontColor
    props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
    return make("TextLabel", props, parent)
end
local strip = T:AddTopStrip(H + 66)
local head = text(
    strip,
    {
        Position = UDim2.fromOffset(12, 6),
        Size = UDim2.new(1, -120, 0, 24),
        TextSize = 17,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Text = "",
    }
)
local show = btn(strip, "Show Me", -10, 84)
show.AnchorPoint, show.Position, show.Size = Vector2.new(1, 0), UDim2.new(1, -10, 0, 7), UDim2.fromOffset(84, 23)
show.BackgroundColor3 = Color3.fromRGB(70, 100, 230)
local lane = make(
    "ScrollingFrame",
    {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(10, 35),
        Size = UDim2.new(1, -20, 0, H + 6),
        ScrollBarThickness = 3,
        ScrollingDirection = Enum.ScrollingDirection.X,
        CanvasSize = UDim2.new(),
    },
    strip
)
local foot = text(
    strip,
    {
        Position = UDim2.new(0, 12, 1, -22),
        Size = UDim2.new(1, -24, 0, 16),
        TextSize = 12,
        TextColor3 = Color3.fromRGB(184, 176, 204),
        Text = "",
    }
)

local headFix
show.MouseButton1Click:Connect(function()
    if headFix then
        lib:ShowSettings("Why?", head.Text, headFix)
    end
end)

local function openMode(name)
    lib:ShowSettings(name, (Plan.reason(name)), Plan.spec(name))
end

local blocks, drag = {}, nil
local function slotX(i)
    return (i - 1) * (W + GAP)
end
local function drawBlocks()
    if drag then
        return
    end
    local queue, cycling = Plan.queue()
    local stopped = Hub.mode == "lobby" and (call("paused") or Hub.Lobby and Hub.Lobby.waitsFor)
    foot.Text = #queue == 0 and "Switch a mode on in the list below."
        or cycling and "Cycle Farmer steps. Click a block for its settings."
        or "Tried from left to right. Drag to reorder, click for settings."
    for i, q in queue do
        local b = blocks[i]
        if not b then
            b = { i = i }
            b.f = make(
                "TextButton",
                {
                    Size = UDim2.fromOffset(W, H),
                    Position = UDim2.fromOffset(slotX(i), 0),
                    BackgroundColor3 = COLOR.idle,
                    AutoButtonColor = false,
                    Text = "",
                    BorderSizePixel = 0,
                },
                lane
            )
            make("UICorner", { CornerRadius = UDim.new(0, 9) }, b.f)
            make("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, b.f)
            b.title = text(
                b.f,
                { Position = UDim2.fromOffset(9, 4), Size = UDim2.new(1, -14, 0, 22), TextSize = 15, TextTruncate = Enum.TextTruncate.AtEnd }
            )
            b.sub = text(
                b.f,
                {
                    Position = UDim2.fromOffset(9, 26),
                    Size = UDim2.new(1, -14, 0, 32),
                    TextSize = 12,
                    TextWrapped = true,
                    TextYAlignment = Enum.TextYAlignment.Top,
                }
            )
            b.arrow = text(
                b.f,
                {
                    Position = UDim2.new(1, 0, 0, 0),
                    Size = UDim2.new(0, GAP, 1, 0),
                    TextSize = 16,
                    Text = ">",
                    TextXAlignment = Enum.TextXAlignment.Center,
                }
            )
            b.f.InputBegan:Connect(function(io)
                if io.UserInputType ~= Enum.UserInputType.MouseButton1 and io.UserInputType ~= Enum.UserInputType.Touch then
                    return
                end
                drag = { b = b, x = io.Position.X, moved = false }
            end)
            blocks[i] = b
        end
        b.name = q.name
        local why = Plan.reason(q.name)
        b.title.Text = i .. ". " .. q.name
        b.sub.Text = (q.sub and q.sub .. (why and i == 1 and ". " or "") or "")
            .. (
                stopped and not q.sub and "On hold"
                or why and (i == 1 or not cycling) and why
                or q.sub and ""
                or i == 1 and "Up next"
                or "Waits its turn"
            )
        b.f.BackgroundColor3 = stopped and COLOR.idle
            or why and (i == 1 or not cycling) and COLOR.blocked
            or i == 1 and COLOR.now
            or COLOR.next
        b.f.Position = UDim2.fromOffset(slotX(i), 0)
        b.arrow.Visible = i < #queue
        b.f.Visible = true
    end
    for i = #queue + 1, #blocks do
        blocks[i].f.Visible = false
    end
    lane.CanvasSize = UDim2.fromOffset(math.max(0, slotX(#queue + 1) - GAP), 0)
    blocks.count, blocks.cycling = #queue, cycling
end
local function drawHead()
    local line, fix = Plan.headline()
    head.Text, headFix = line, fix
    show.Visible = fix ~= nil
end

table.insert(
    Hub.connections,
    UIS.InputChanged:Connect(function(io)
        if not drag or io.UserInputType ~= Enum.UserInputType.MouseMovement and io.UserInputType ~= Enum.UserInputType.Touch then
            return
        end
        local px = drag.b.f.AbsoluteSize.X / W -- the window is scaled with the screen
        local dx = (io.Position.X - drag.x) / px
        if not drag.moved and math.abs(dx) < 6 or blocks.cycling then
            return
        end
        drag.moved = true
        lane.ScrollingEnabled = false
        drag.b.f.ZIndex = 5
        local x = slotX(drag.b.i) + dx
        drag.b.f.Position = UDim2.fromOffset(x, 0)
        drag.to = math.clamp(math.floor(x / (W + GAP) + 0.5) + 1, 1, blocks.count)
        for i = 1, blocks.count do -- the others make room
            if i ~= drag.b.i then
                local at = i + (i > drag.b.i and i <= drag.to and -1 or i < drag.b.i and i >= drag.to and 1 or 0)
                TS:Create(blocks[i].f, TweenInfo.new(0.12), { Position = UDim2.fromOffset(slotX(at), 0) }):Play()
            end
        end
    end)
)
table.insert(
    Hub.connections,
    UIS.InputEnded:Connect(function(io)
        if not drag or io.UserInputType ~= Enum.UserInputType.MouseButton1 and io.UserInputType ~= Enum.UserInputType.Touch then
            return
        end
        local d = drag
        drag = nil
        lane.ScrollingEnabled = true
        d.b.f.ZIndex = 1
        if d.moved then
            if d.to and d.to ~= d.b.i then
                local before = blocks[d.to + (d.to > d.b.i and 1 or 0)]
                call("placeMode", d.b.name, before and before.f.Visible and before.name or nil)
            end
            task.delay(0.13, function()
                pcall(drawBlocks)
            end) -- after the slide, or it would move the blocks once more
            refresh()
        else
            openMode(d.b.name)
        end
    end)
)
drawBlocks()
drawHead()

-- Live status, about every 2 s while the window exists.
local function tick()
    local s = call("status")
    if type(s) == "table" then
        lblNow:SetText("Now: " .. tostring(s.now or "-"))
        lblNext:SetText("Next: " .. tostring(s.next or "-"))
        lblNote:SetText(tostring(s.note or ""))
        lblNote:SetVisible(s.note ~= nil and s.note ~= "")
    end
    local p = call("paused") == true
    setBadge(p)
    if pauseTg and pauseTg.Value ~= p then
        pcall(pauseTg.SetValue, pauseTg, p, true)
    end
    refresh()
    drawBlocks()
    drawHead()
end
task.spawn(function()
    while not lib.Unloaded do
        pcall(tick)
        task.wait(2)
    end
end)

return Plan

-- Plan tab: Pause Joiners, a live status line, and every joinable mode's on/off switch in priority order.
-- Each switch is the same one the mode's own tab has (Joiner.modeEnabled / setModeEnabled); settings stay in those tabs.
local Hub = ...
local Core = Hub.Core
local Plan = {}

local function J() return Hub.Joiner end
local function call(name, ...)
    local j = J()
    if not (j and j[name]) then return nil end
    local ok, a = pcall(j[name], ...)
    return ok and a or nil
end

-- Red badge on every tab while paused (own ScreenGui, destroyed on unload).
local badgeGui, badge
local function setBadge(on)
    if not badge then return end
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
table.insert(Hub.connections, { Disconnect = function() pcall(function() badgeGui:Destroy() end) end })

local Tabs = Hub.UI and Hub.UI.Tabs
local T = Tabs and Tabs.Plan
local lib = Hub.UI and Hub.UI.Library
if not (T and lib) then
    setBadge(call("paused") == true)
    return Plan
end

local top = T:AddLeftGroupbox("Plan", "list-checks")
local pauseTg = top:AddToggle("PlanPause", { Text = "Pause Joiners", Tooltip = "Stops new matches from starting; a match or queue already under way finishes. Claims and summons keep running.", Default = call("paused") == true, Callback = function(v)
    call("setPaused", v)
    setBadge(v)
end })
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
    if type(list) ~= "table" or #list == 0 then list = (J() and J().mode_names) or {} end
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
        if r.name then call("setModeEnabled", r.name, not (call("modeEnabled", r.name) == true)) end
        refresh()
    end)
    r.up.MouseButton1Click:Connect(function() if r.name then call("moveMode", r.name, -1) end refresh() end)
    r.down.MouseButton1Click:Connect(function() if r.name then call("moveMode", r.name, 1) end refresh() end)
    rows[i] = r
end
box:AddUIPassthrough("PlanModeList", { Instance = frame, Height = #initial * 32 })
refresh()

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
    if pauseTg and pauseTg.Value ~= p then pcall(pauseTg.SetValue, pauseTg, p, true) end
    refresh()
end
task.spawn(function()
    while not lib.Unloaded do
        pcall(tick)
        task.wait(2)
    end
end)

return Plan

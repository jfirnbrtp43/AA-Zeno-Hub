-- Morning report: what the hub did while nobody touched it (matches, gains, and the time it lost, biggest first with the setting to change).
-- Opens by itself over the window after an hour or more away and stays until it is closed, also through teleports. Matches come from the run log; this file
-- adds what the run log cannot know: how long the lobby waited and for what, and stalls or kicks (Data/report_<user>.json).
local Hub = ...
local Core = Hub.Core
local HttpService = game:GetService("HttpService")
local user = game:GetService("Players").LocalPlayer.Name
local env = getgenv()

local Report = {}
local file = Core.paths.data .. "/report_" .. user .. ".json"
local AWAY, STEP = 3600, 30
local MIN_WAIT, MIN_OFF = 300, 1200 -- shorter waits and gaps are normal lobby and loading time

local function fresh(since)
    return { since = since, match = 0, lobby = 0, waits = {}, trouble = {} }
end
local st
do
    local ok, d = pcall(function()
        return HttpService:JSONDecode(readfile(file))
    end)
    st = ok and type(d) == "table" and d.since and d or nil
    -- first start: the last 12 hours from the run log, without the parts this file has not recorded yet
    if not st then
        st = fresh(os.time() - 12 * 3600)
        st.partial = true
    end
end
local function save()
    pcall(writefile, file, HttpService:JSONEncode(st))
end

-- ---- numbers (no UI, tested offline) -------------------------------------------------------------------------------------------------------------
local MODE = { Story = "World", ["Infinite"] = "World" }
local function modeOf(r)
    local level = tostring(r.level or "")
    if r.arena or level:find("^heavens_arena") then
        return "Heaven's Stadium"
    end
    if level:find("^summer2_event") then
        return "Summer Hunt"
    end
    if level:find("^event_tower") then
        return "Misty Tower"
    end
    if level:find("^swordsmith") then
        return "Misty Village"
    end
    return MODE[r.stage] or r.stage or "Other"
end
local function span(secs)
    local m = math.max(math.floor(secs / 60 + 0.5), 1)
    if m < 60 then
        return m .. " min"
    end
    return ("%dh %02dm"):format(m // 60, m % 60)
end
Report.span = span

-- runs: run log records inside the period; s: this file's state; to: end of the period. gainsOf(record) -> { id = amount }.
function Report.build(runs, s, to, gainsOf)
    local out = { matches = #runs, wins = 0, counted = 0, play = 0, gains = {}, units = {}, modes = {}, lost = {}, length = to - s.since }
    local byMode, losses = {}, {}
    for _, r in runs do
        local secs = tonumber(r.time) or 0
        local endless = Hub.Game.endless(r) -- always logged as a loss: it only ends when the base falls
        out.play += secs
        local name = modeOf(r)
        local key = endless and (r.arena and "Stadium Survival" or "Infinite") or name
        local m = byMode[key]
        if not m then
            m = { name = key, n = 0, wins = 0, secs = 0, endless = endless, wave = 0 }
            byMode[key] = m
            table.insert(out.modes, m)
        end
        m.n += 1
        m.secs += secs
        m.wave = math.max(m.wave, tonumber(r.waves) or 0)
        if not endless then
            out.counted += 1
            if r.victory then
                m.wins += 1
                out.wins += 1
            else
                losses[name] = losses[name] or { n = 0, secs = 0, of = m }
                losses[name].n += 1
                losses[name].secs += secs
            end
        end
        for id, n in gainsOf(r) do
            out.gains[id] = (out.gains[id] or 0) + n
        end
        for _, id in type(r.new_unit_ids) == "table" and r.new_unit_ids or {} do
            if id then
                table.insert(out.units, id)
            end
        end
    end
    table.sort(out.modes, function(a, b)
        return a.secs > b.secs
    end)

    -- time lost, biggest first
    for name, l in losses do
        if l.n >= 2 then
            table.insert(out.lost, { secs = l.secs, text = ("Lost %d of %d in %s"):format(l.n, l.of.n, name), mode = name })
        end
    end
    for text, w in s.waits do
        if w.secs >= MIN_WAIT then
            table.insert(out.lost, { secs = w.secs, text = text, fix = w.fix })
        end
    end
    if not s.partial then
        -- each match also costs some loading, which no script sees
        local off = out.length - s.match - s.lobby
        if off - #runs * 60 >= MIN_OFF then
            table.insert(out.lost, { secs = off, text = "The hub was not running" })
        end
    end
    table.sort(out.lost, function(a, b)
        if a.secs ~= b.secs then
            return a.secs > b.secs
        end
        return a.text < b.text
    end)
    out.play = math.max(out.play, s.match)
    out.trouble, out.partial = s.trouble, s.partial
    return out
end

-- ---- recording -----------------------------------------------------------------------------------------------------------------------------------
local function alive()
    return env.ZenoHub == Hub
end
local function sample()
    if Hub.mode ~= "lobby" then
        st.match += STEP
        return
    end
    st.lobby += STEP
    local line, fix = Hub.Plan.headline()
    if line:find("^Joining ") or line:find("^Next: ") then
        return
    end
    line = line:gsub(" %(.*%)", "") -- "(now Rain)" changes every hour
    local w = st.waits[line] or { secs = 0 }
    w.secs += STEP
    w.fix = fix
    st.waits[line] = w
end
task.spawn(function()
    while alive() do
        task.wait(STEP)
        if not alive() then
            return
        end
        local ok, err = pcall(sample)
        if not ok then
            Core.log("ERROR report sample", err)
        end
        save()
    end
end)
table.insert(
    Hub.connections,
    {
        Disconnect = Core.on("trouble", function(text)
            table.insert(st.trouble, { at = os.time(), text = tostring(text) })
            if #st.trouble > 50 then
                table.remove(st.trouble, 1)
            end
            save()
        end),
    }
)

local function runsBetween(from, to)
    local path, out = Hub.RunLog and Hub.RunLog.file, {}
    if not (path and isfile(path)) then
        return out
    end
    local a, b = os.date("!%Y-%m-%dT%H:%M:%SZ", from), os.date("!%Y-%m-%dT%H:%M:%SZ", to)
    for line in readfile(path):gmatch("[^\n]+") do
        local date = line:match('"date":"([^"]+)"') -- cheap check first: the file holds thousands of matches
        if date and date >= a and date <= b then
            local ok, r = pcall(HttpService.JSONDecode, HttpService, line)
            if ok and type(r) == "table" then
                table.insert(out, r)
            end
        end
    end
    return out
end

-- Something to report: an hour or more since the window was last used, and the hub did something in it.
local function due()
    if os.time() - st.since < AWAY then
        return false
    end
    return st.match + st.lobby >= 1800 or #runsBetween(st.since, os.time()) > 0
end
-- The period is over: keep it for the Show Last Report button and start a new one.
local function seen()
    local old = st
    old.to, old.last = os.time(), nil
    st = fresh(os.time())
    st.last = old
    save()
end

-- ---- window --------------------------------------------------------------------------------------------------------------------------------------
local lib = Hub.UI and Hub.UI.Library
local plan = Hub.UI and Hub.UI.Tabs.Plan
if not (lib and lib.ShowPage and plan and Hub.Plan and Hub.Session) then
    return Report
end
local S = lib.Scheme
local GREEN, RED, ORANGE, DIM =
    Color3.fromRGB(0, 170, 75), Color3.fromRGB(170, 40, 50), Color3.fromRGB(190, 105, 20), Color3.fromRGB(184, 176, 204)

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
    props.TextTruncate = Enum.TextTruncate.AtEnd
    return make("TextLabel", props, parent)
end
local function card(parent, order, h, color)
    local f = make(
        "Frame",
        { LayoutOrder = order, Size = UDim2.new(1, 0, 0, h), BackgroundColor3 = color or S.MainColor, BorderSizePixel = 0 },
        parent
    )
    make("UICorner", { CornerRadius = UDim.new(0, 8) }, f)
    make("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1.5 }, f)
    return f
end

local isOpen, opening = false, false
local function draw(list, d)
    local n = 0
    local function nextOrder()
        n += 1
        return n
    end
    local function heading(t)
        text(
            list,
            {
                LayoutOrder = nextOrder(),
                Size = UDim2.new(1, 0, 0, 24),
                Text = "  " .. t,
                TextSize = 15,
                TextColor3 = Color3.fromRGB(224, 186, 255),
            }
        )
    end

    -- tiles: matches, win rate, share of the time in a match, then the biggest gains
    local tiles = { { tostring(d.matches), d.matches == 1 and "match" or "matches" } }
    if d.counted > 0 then
        table.insert(tiles, { ("%d%%"):format(d.wins / d.counted * 100 + 0.5), "won" })
    end
    table.insert(tiles, { ("%d%%"):format(math.min(d.play / math.max(d.length, 1), 1) * 100 + 0.5), "of the time in a match" })
    local ids = {}
    for id in d.gains do
        if id ~= "xp" then
            table.insert(ids, id)
        end
    end
    table.sort(ids, function(a, b)
        local ra, rb = a == "gems" and 0 or a == "gold" and 1 or 2, b == "gems" and 0 or b == "gold" and 1 or 2
        if ra ~= rb then
            return ra < rb
        end
        return d.gains[a] > d.gains[b]
    end)
    for i = 1, math.min(#ids, 8 - #tiles) do
        table.insert(tiles, { "+" .. Core.short(d.gains[ids[i]]), Hub.Session.label(ids[i]) })
    end
    local grid = make(
        "Frame",
        { LayoutOrder = nextOrder(), BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, math.ceil(#tiles / 4) * 62 - 6) },
        list
    )
    make(
        "UIGridLayout",
        { CellSize = UDim2.new(0.25, -5, 0, 56), CellPadding = UDim2.fromOffset(6, 6), SortOrder = Enum.SortOrder.LayoutOrder },
        grid
    )
    for i, t in tiles do
        local c = card(grid, i, 56)
        text(c, { Position = UDim2.fromOffset(10, 5), Size = UDim2.new(1, -16, 0, 26), Text = t[1], TextSize = 21 })
        text(c, { Position = UDim2.fromOffset(10, 32), Size = UDim2.new(1, -16, 0, 18), Text = t[2], TextSize = 12, TextColor3 = DIM })
    end
    if #d.units > 0 then
        local names = {}
        for _, id in d.units do
            table.insert(names, Hub.RunLog.unitName(id))
        end
        text(
            card(list, nextOrder(), 30, Color3.fromRGB(108, 60, 200)),
            {
                Position = UDim2.fromOffset(10, 0),
                Size = UDim2.new(1, -20, 1, 0),
                Text = "New units: " .. table.concat(names, ", "),
                TextSize = 14,
            }
        )
    end

    heading("Time lost")
    if #d.lost == 0 then
        text(
            card(list, nextOrder(), 34),
            {
                Position = UDim2.fromOffset(10, 0),
                Size = UDim2.new(1, -20, 1, 0),
                Text = d.partial and "Waiting time is measured from now on." or "Nothing worth fixing. It ran well.",
                TextSize = 14,
            }
        )
    end
    local first = true -- the biggest one with a setting behind it
    for i = 1, math.min(#d.lost, 4) do
        local l = d.lost[i]
        local fix = l.fix or l.mode and Hub.Joiner.mode_keys[l.mode] and Hub.Plan.spec(l.mode) or nil
        local top = first and fix ~= nil
        if top then
            first = false
        end
        local c = card(list, nextOrder(), 38, top and ORANGE or nil)
        text(c, { Position = UDim2.fromOffset(10, 0), Size = UDim2.fromOffset(74, 38), Text = span(l.secs), TextSize = 16 })
        text(
            c,
            {
                Position = UDim2.fromOffset(88, 0),
                Size = UDim2.new(1, fix and -190 or -98, 1, 0),
                Text = (top and "Fix this first: " or "") .. l.text,
                TextSize = 14,
            }
        )
        if fix then
            local b = make(
                "TextButton",
                {
                    AnchorPoint = Vector2.new(1, 0.5),
                    Position = UDim2.new(1, -8, 0.5, 0),
                    Size = UDim2.fromOffset(84, 24),
                    BackgroundColor3 = Color3.fromRGB(70, 100, 230),
                    BorderSizePixel = 0,
                    Text = "Show Me",
                    TextSize = 13,
                    FontFace = S.Font,
                    TextColor3 = S.FontColor,
                },
                c
            )
            make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
            b.MouseButton1Click:Connect(function()
                lib:ShowSettings(l.mode or "Why?", l.text, fix)
            end)
        end
    end
    local tr = d.trouble or {}
    if #tr > 0 then
        local last = tr[#tr]
        text(
            card(list, nextOrder(), 34),
            {
                Position = UDim2.fromOffset(10, 0),
                Size = UDim2.new(1, -20, 1, 0),
                TextSize = 14,
                Text = ("%d stall%s or disconnect%s, last at %s: %s"):format(
                    #tr,
                    #tr == 1 and "" or "s",
                    #tr == 1 and "" or "s",
                    os.date("%H:%M", last.at),
                    last.text
                ),
            }
        )
    end

    if #d.modes > 0 then
        heading("Played")
    end
    for i = 1, math.min(#d.modes, 8) do
        local m = d.modes[i]
        local c = card(list, nextOrder(), 34)
        text(c, { Position = UDim2.fromOffset(10, 0), Size = UDim2.new(0.34, -10, 1, 0), Text = m.name, TextSize = 14 })
        text(
            c,
            { Position = UDim2.fromScale(0.34, 0), Size = UDim2.fromScale(0.16, 1), Text = span(m.secs), TextSize = 13, TextColor3 = DIM }
        )
        text(
            c,
            {
                Position = UDim2.fromScale(0.5, 0),
                Size = UDim2.fromScale(0.25, 1),
                TextSize = 13,
                Text = m.endless and ("%d played, best wave %d"):format(m.n, m.wave) or ("%d of %d won"):format(m.wins, m.n),
            }
        )
        if not m.endless then
            local bar = make(
                "Frame",
                {
                    AnchorPoint = Vector2.new(1, 0.5),
                    Position = UDim2.new(1, -10, 0.5, 0),
                    Size = UDim2.new(0.22, 0, 0, 10),
                    BackgroundColor3 = RED,
                    BorderSizePixel = 0,
                    ClipsDescendants = true,
                },
                c
            )
            make("UICorner", { CornerRadius = UDim.new(1, 0) }, bar)
            local fill = make("Frame", { Size = UDim2.fromScale(m.wins / m.n, 1), BackgroundColor3 = GREEN, BorderSizePixel = 0 }, bar)
            make("UICorner", { CornerRadius = UDim.new(1, 0) }, fill)
        end
    end
end

local shown -- the matches on the page
-- period: st (still running, closing the page ends it) or an ended one (st.last).
-- rec: the match that just ended, added to an open page without reading the whole run log again.
local function open(period, rec)
    local to = period.to or os.time()
    if rec and shown then
        table.insert(shown, rec)
    else
        shown = runsBetween(period.since, to)
    end
    local d = Report.build(shown, period, to, Hub.Session.gainsOf)
    local day = os.date("%x", period.since) == os.date("%x") and "" or os.date("%a ", period.since)
    opening = true -- replacing our own page is not closing it
    lib:ShowPage(
        period.to and "Last report" or "While you were away",
        ("%s, since %s%s"):format(span(d.length), day, os.date("%H:%M", period.since)),
        function(list)
            draw(list, d)
        end,
        function()
            if opening then
                return
            end
            isOpen = false
            if not period.to then
                seen()
            end
        end
    )
    opening = false
    isOpen = not period.to
end
local function show(rec)
    local ok, err = pcall(open, st, rec)
    if not ok then
        opening = false
        Core.log("ERROR report", err)
    end
end

function Report.show()
    open(due() and st or st.last or st)
end
local box = plan.Groupboxes.Plan
if box then
    box:AddButton({
        Text = "Show Report",
        Tooltip = "What the hub did since you last used this window, or the report before that.",
        Func = Report.show,
    })
end

-- A click in the window means somebody is here, unless the report is still waiting to be read.
local UIS = game:GetService("UserInputService")
table.insert(
    Hub.connections,
    UIS.InputBegan:Connect(function(io)
        if isOpen or io.UserInputType ~= Enum.UserInputType.MouseButton1 and io.UserInputType ~= Enum.UserInputType.Touch then
            return
        end
        if os.time() - st.since < 60 or not lib.ScreenGui.Enabled then
            return
        end
        local f = Hub.UI.Window.MainFrame
        local p, a, z = io.Position, f.AbsolutePosition, f.AbsoluteSize
        if p.X < a.X or p.Y < a.Y or p.X > a.X + z.X or p.Y > a.Y + z.Y or due() then
            return
        end
        local last = st.last
        st = fresh(os.time())
        st.last = last
        save()
    end)
)

task.spawn(function()
    task.wait(2) -- the window slides in first
    if alive() and due() then
        show()
    end
end)
table.insert(Hub.connections, { Disconnect = Core.on("run_finished", function(rec)
    if isOpen then
        show(rec)
    end
end) })

return Report

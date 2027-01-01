-- Session tracker (CartiHub parity, 2026-12-01): matches, wins, time and rewards per hour since the session began, in the Info tab and as a timed
-- Discord report. State is a file (the hub reloads on every teleport); a gap of more than an hour between matches starts a new session.
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local HttpService = game:GetService("HttpService")
local user = game:GetService("Players").LocalPlayer.Name
local env = getgenv()

local cfg = Core.config.session or {}
Core.config.session = cfg
if cfg.report_min == nil then
    cfg.report_min = 0
end -- Discord report every N minutes, 0 = off

local Session = {}
local file = Core.paths.data .. "/session_" .. user .. ".json"
local IDLE = 3600
local st

local function fresh()
    return { start = os.time(), last = os.time(), reported = os.time(), matches = 0, wins = 0, secs = 0, modes = {}, gains = {}, units = {} }
end
local function save()
    pcall(writefile, file, HttpService:JSONEncode(st))
end
do
    local ok, d = pcall(function()
        return HttpService:JSONDecode(readfile(file))
    end)
    st = ok and type(d) == "table" and d.start and d or fresh()
    for _, k in { "modes", "gains", "units" } do
        if type(st[k]) ~= "table" then
            st[k] = {}
        end
    end
    if os.time() - (st.last or 0) > IDLE then
        st = fresh()
    end
end

local NAMED = { gems = "Gems", gold = "Gold", xp = "XP" }
local function label(id)
    return NAMED[id] or Hub.RunLog.itemName(id)
end

-- What one run log record gave: { id = amount } (gems, gold, xp, currencies, items).
local function gainsOf(rec)
    local out = {}
    local function add(id, n)
        n = tonumber(n)
        if n and n > 0 then
            out[id] = (out[id] or 0) + n
        end
    end
    add("gems", rec.gems)
    add("gold", rec.gold)
    add("xp", rec.xp)
    for k, v in type(rec.resources) == "table" and rec.resources or {} do
        add(k, v)
    end
    -- item_reward holds the whole match's items; new_items is the fallback for what it does not list
    local items = {}
    for _, d in type(rec.new_items) == "table" and rec.new_items or {} do
        if type(d) == "table" and d.item_id then
            items[d.item_id] = (items[d.item_id] or 0) + (tonumber(d.amount) or 1)
        end
    end
    for k, v in type(rec.item_reward) == "table" and rec.item_reward or {} do
        items[k] = tonumber(v) or items[k]
    end
    for k, v in items do
        add(k, v)
    end
    return out
end
Session.gainsOf, Session.label = gainsOf, label

local unsub = Core.on("run_finished", function(rec)
    local began = os.time() - (tonumber(rec.time) or 0) -- the gap is measured to the start of the match, not to its end
    if began - (st.last or 0) > IDLE then
        st = fresh()
        st.start = began
    end
    st.last = os.time()
    st.matches += 1
    if rec.victory then
        st.wins += 1
    elseif Game.endless(rec) then
        st.endless = (st.endless or 0) + 1
    end -- neither won nor lost
    st.secs += tonumber(rec.time) or 0
    local key = tostring(rec.stage or rec.mode or "?")
    local m = st.modes[key] or { n = 0, w = 0 }
    m.n += 1
    if rec.victory then
        m.w += 1
    end
    st.modes[key] = m
    for k, v in gainsOf(rec) do
        st.gains[k] = (st.gains[k] or 0) + v
    end
    for i, id in type(rec.new_unit_ids) == "table" and rec.new_unit_ids or {} do
        if id then
            table.insert(st.units, Hub.RunLog.unitName(id))
        end
    end
    save()
end)
table.insert(Hub.connections, { Disconnect = unsub })

local function clock(secs)
    secs = math.max(math.floor(secs), 0)
    return ("%dh %02dm"):format(secs // 3600, (secs % 3600) // 60)
end
local short = Core.short

-- Gains sorted biggest first, as "Name total (per hour)".
local function gains(limit) -- { { name, total, per hour } }
    local hours = math.max(os.time() - st.start, 60) / 3600
    local ids = {}
    for id in st.gains do
        table.insert(ids, id)
    end
    table.sort(ids, function(a, b)
        local ra, rb = (NAMED[a] and 0 or 1), (NAMED[b] and 0 or 1) -- gems, gold, xp first
        if ra ~= rb then
            return ra < rb
        end
        return st.gains[a] > st.gains[b]
    end)
    local out = {}
    for i, id in ids do
        if i > limit then
            break
        end
        table.insert(out, { label(id), short(st.gains[id]), short(st.gains[id] / hours) })
    end
    return out
end
local function gainLines(limit)
    local out = {}
    for i, g in gains(limit) do
        out[i] = ("%s **%s** (%s/h)"):format(g[1], g[2], g[3])
    end
    return out
end

function Session.summary()
    local counted = st.matches - (st.endless or 0)
    local lost = counted - st.wins
    local out = { ("Running %s  |  %d matches (%d won, %d lost)"):format(clock(os.time() - st.start), st.matches, st.wins, lost) }
    if st.matches > 0 then
        table.insert(
            out,
            ("%s%s per match"):format(
                counted > 0 and ("Win rate %d%%  |  "):format(math.floor(st.wins / counted * 100 + 0.5)) or "",
                (clock(st.secs / st.matches):gsub("^0h ", ""))
            )
        )
    end
    for _, l in gainLines(8) do
        table.insert(out, (l:gsub("%*%*", "")))
    end
    return table.concat(out, "\n")
end

function Session.embed()
    local fields = {}
    local g = gainLines(12)
    if #g > 0 then
        table.insert(fields, { name = "Rewards (per hour)", value = table.concat(g, "\n"):sub(1, 1000), inline = false })
    end
    local modes = {}
    for k, m in st.modes do
        table.insert(modes, { k, m })
    end
    table.sort(modes, function(a, b)
        return a[2].n > b[2].n
    end)
    local lines = {}
    for i, e in modes do
        if i <= 8 then
            table.insert(lines, ("%s: %d (%d won)"):format(e[1], e[2].n, e[2].w))
        end
    end
    if #lines > 0 then
        table.insert(fields, { name = "Modes", value = table.concat(lines, "\n"), inline = true })
    end
    if #st.units > 0 then
        table.insert(fields, { name = "New Units", value = table.concat(st.units, ", "):sub(1, 1000), inline = true })
    end
    local counted = st.matches - (st.endless or 0)
    local build = Hub.version and Hub.version ~= "" and ("  ·  build " .. Hub.version) or ""
    return {
        username = "Zeno Hub",
        embeds = {
            {
                title = "Session report",
                description = ("Running **%s**  ·  **%d** matches (**%d** won)%s"):format(
                    clock(os.time() - st.start),
                    st.matches,
                    st.wins,
                    counted > 0 and ("  ·  win rate **%d%%**"):format(math.floor(st.wins / counted * 100 + 0.5)) or ""
                ),
                color = 0x5865F2,
                fields = fields,
                footer = { text = user .. build },
                timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
            },
        },
    }
end

function Session.report()
    if not Hub.Webhook then
        return false, "no webhook"
    end
    local ok, code = Hub.Webhook.send(Session.embed())
    Core.log("session: report", ok and "sent" or "failed", tostring(code))
    return ok, code
end

function Session.reset()
    st = fresh()
    save()
end

local UI = Hub.UI
local Info = Hub.Info
if UI and UI.Tabs.Info and Info and Info.makeTile then
    local PURPLE, GREEN = Color3.fromRGB(154, 86, 245), Color3.fromRGB(34, 197, 94)
    Session.top = Info.tileRow(5) -- the tiles above the page (src/hubpages.lua)
    local top = {}
    for i, n in { "Running", "Matches", "Won / Lost", "Win Rate", "Per Match" } do
        top[i] = Info.makeTile(Session.top, i, n, (i == 3 or i == 4) and GREEN or PURPLE, 50)
    end
    local MAX = 12
    local grid = Info.tileRow(2)
    local earned = UI.Tabs.Info:AddRightGroupbox("Earned This Session", "coins"):AddUIPassthrough("InfoEarned", { Instance = grid, Height = 55 })
    local tiles = {}
    for i = 1, MAX do
        local val, card, name = Info.makeTile(grid, i, "", PURPLE, 50)
        tiles[i] = { val = val, card = card, name = name }
    end
    local shown
    local function draw()
        local counted = st.matches - (st.endless or 0)
        top[1].Text, top[2].Text = clock(os.time() - st.start), tostring(st.matches)
        top[3].Text = ("%d / %d"):format(st.wins, counted - st.wins)
        top[4].Text = counted > 0 and ("%d%%"):format(math.floor(st.wins / counted * 100 + 0.5)) or "-"
        top[5].Text = st.matches > 0 and (clock(st.secs / st.matches):gsub("^0h ", "")) or "-"
        local list = gains(MAX)
        for i, t in tiles do
            local g = list[i]
            t.card.Visible = g ~= nil or i == 1
            t.name.Text = g and g[1] or "Nothing yet"
            t.val.Text = g and ("%s  (%s/h)"):format(g[2], g[3]) or "-"
        end
        local rows = math.max(math.ceil(#list / 2), 1)
        if rows ~= shown then
            shown = rows
            earned:SetHeight(rows * 55)
        end
    end
    local box = UI.Tabs.Info:AddRightGroupbox("Session Report", "timer")
    box:AddSlider("SessionReportMin", {
        Text = "Report Every",
        Tooltip = "Posts the session report to the webhook on this schedule. 0 = off.",
        Default = cfg.report_min,
        Min = 0,
        Max = 240,
        Rounding = 0,
        Suffix = "min",
        Callback = function(v)
            cfg.report_min = v
            Core.save_config()
        end,
    })
    box:AddButton("Send Report Now", function()
        local ok, code = Session.report()
        UI.Library:Notify(ok and "session report sent" or ("report failed: " .. tostring(code)), 4)
    end)
    box:AddButton({
        Text = "Reset Session",
        Quiet = true,
        Func = function()
            Session.reset()
            draw()
        end,
    })
    task.spawn(function()
        while env.ZenoHub == Hub do
            local ok, err = pcall(draw)
            if not ok then
                Core.log("ERROR session tiles", err)
            end
            task.wait(5)
        end
    end)
end

-- Timed report. `reported` lives in the state file, so a teleport does not post it again.
task.spawn(function()
    while env.ZenoHub == Hub do
        task.wait(30)
        if cfg.report_min > 0 and os.time() - (st.reported or 0) >= cfg.report_min * 60 then
            st.reported = os.time()
            save()
            pcall(Session.report)
        end
    end
end)

return Session

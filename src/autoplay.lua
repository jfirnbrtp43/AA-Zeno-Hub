-- Auto Play (Auto Play tab): places and upgrades the hotbar units with no recorded macro. docs/features/auto-play.md
-- Options live in Core.config.autoplay (hub.json) so they survive teleports.
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local LP = game:GetService("Players").LocalPlayer
local CS = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local env = getgenv()

local function six(f)
    local t = {}
    for i = 1, 6 do
        t[i] = f(i)
    end
    return t
end
local cfg = Core.config.autoplay or {}
Core.config.autoplay = cfg
-- In the Stadium arena, whatever the Stadium tab's switch says: where units go (base ring, entries, hills) follows the ground.
local function stad()
    return Hub.Stadium ~= nil and Hub.Stadium.inArena()
end
-- While the Stadium tab pilots that match, the unit caps and orders, Auto Upgrade and the upgrade method come from its own copy (src/stadium.lua).
local function stadSet()
    return Hub.Stadium ~= nil and Hub.Stadium.profile()
end
local function store()
    if stadSet() then
        cfg.unit_stadium = cfg.unit_stadium or {}
        return cfg.unit_stadium
    end
    return cfg.unit
end
local function upOn()
    if stadSet() then
        return Hub.Stadium.cfg().upgrade
    end
    return cfg.upgrade
end
local METHODS = {
    "Cheapest first (farms first)",
    "Smart (best value per yen)",
    "Hotbar left to right (until Max)",
    "Customize order (Upgrade Order)",
    "Round robin (lowest level first)",
    "Adaptive (Recommended)",
}
local PRIOS = { "Game default", "first", "last", "strongest", "weakest", "closest", "farthest" }
local UNIT_PRIOS = { "Use global", "first", "last", "strongest", "weakest", "closest", "farthest" } -- per unit; "soaring" is added for units that can stand on a hill
local defaults = {
    enable = false,
    upgrade = false,
    focus_farm = false,
    opening = true,
    fuse = true,
    fuse_on = "Better One",
    fuse_nosoar = false,
    order = six(function(i)
        return i
    end),
    wave = six(function()
        return 0
    end),
    limit = six(function()
        return 0
    end),
    ulimit = six(function()
        return 0
    end),
    uorder = six(function(i)
        return i
    end),
    uwave = six(function()
        return 0
    end),
    method = METHODS[1],
    upgrade_one = false,
    priority = PRIOS[1],
    boss_priority = PRIOS[1],
    mode_preset = {},
    distance = 50,
    best_spot = false, -- Best Spot: the team's center is searched (AutoPlay.bestSpot) instead of taken from Distance
    ground = 60,
    hill = 80,
    pack = true,
    hybrid_hill = true, -- units that can stand on ground or hills (not buffers, not farms) take a hill when one is in reach: only units on a hill hit Soaring enemies
    kind = {},
    mid = {},
    slotpos = {}, -- no longer used (saved positions were removed); kept so the Summer autopilot copies still have the keys
    follow = { enable = true, units = 3, wave = 7 }, -- Follow Teammates' Placement in matchmade matches (see the wrapper after `local hb`)
    unit = {}, -- per unit id: { limit, ulimit, wave, uwave, order, uorder }, saved sparse (v7 below)
    learned = {},
    use_learned = true, -- per map, filled by the Map Picker (key names kept): learned[map][unit id] = { {x, y, z}, ... }, the n-th copy of that unit takes the n-th spot
}
for k, v in defaults do
    if cfg[k] == nil then
        cfg[k] = v
    end
end
-- Place order: Script = hotbar order, Custom = cfg.order. Someone who already moved a number keeps their order (Custom).
if cfg.place_custom == nil then
    cfg.place_custom = false
    for i = 1, 6 do
        if cfg.order[i] ~= i then
            cfg.place_custom = true
        end
    end
end
local function placeOrd(slot)
    return (stadSet() and Hub.Stadium.cfg().place_custom or not stadSet() and cfg.place_custom) and cfg.order[slot] or slot
end
-- Saved positions, Center Units On and Space Between Units were removed (user, 2026-12-19): old saved values are ignored, units always center on the enemy path and stand as tight as the rules allow.
-- v2: the default upgrade method became Smart; the old default was never a deliberate choice.
if (cfg.version or 1) < 2 then
    if cfg.method == METHODS[3] then
        cfg.method = METHODS[1]
    end
    cfg.version = 2
    Core.save_config()
end

-- v3: Ground / Hill Percentage became radii around the path point (share of the unit's range); the old Hill Percentage was a share of units.
if (cfg.version or 1) < 3 then
    cfg.hill, cfg.version = 80, 3
    Core.save_config()
end
-- v4 (user): upgrade whatever is affordable, farms first, cheapest first, within the caps.
if cfg.version < 4 then
    cfg.method, cfg.version = METHODS[1], 4
    Core.save_config()
end
-- v5 (2026-11-10, UI organizing): Focus Farm Units, Upgrade Between Placements, Ground Percentage and the Preset dropdown were removed.
-- Their saved values go back to the defaults so no old choice stays active with no control to change it. (The Summer autopilot still sets focus_farm on its own copy.)
if cfg.version < 5 then
    cfg.focus_farm, cfg.ground, cfg.mode_preset, cfg.version = false, 60, {}, 5
    Core.save_config()
end
-- v6 (2026-11-10): picked spots belong to the unit, not the hotbar slot. Entries keyed by a slot number (recorded by the removed Learn hook) are dropped.
if cfg.version < 6 then
    for _, perMap in cfg.learned do
        for key in perMap do
            if tonumber(key) then
                perMap[key] = nil
            end
        end
    end
    cfg.version = 6
    Core.save_config()
end
-- v7 (2026-11-10, user): Place Cap, Upgrade Cap, Place / Upgrade on Wave and the Place / Upgrade Order belong to the UNIT, not the hotbar slot
-- (a team swap used to move every setting onto another unit). cfg.unit[unit id] = { limit, ulimit, wave, uwave, order, uorder }, saved sparse.
-- The old per-slot arrays are kept in cfg.slot_legacy until the equipped team is known, then moved onto those units (adoptLegacy).
local FIELDS = { "limit", "ulimit", "wave", "uwave", "order", "uorder" }
local function isRank(f)
    return f == "order" or f == "uorder"
end
cfg.unit = cfg.unit or {}
-- cfg.unit[id].priority (per-unit Target) is a string saved beside the FIELDS; it is not a FIELDS view because cfg.priority is the global Target Priority.
if cfg.version < 7 then
    local legacy, any = {}, false
    for _, f in FIELDS do
        legacy[f] = type(cfg[f]) == "table" and table.clone(cfg[f]) or {}
        for i = 1, 6 do
            local v = legacy[f][i]
            if v ~= nil and v ~= (isRank(f) and i or 0) then
                any = true
            end
        end
    end
    if any then
        cfg.slot_legacy = legacy
    end
    cfg.version = 7
    Core.save_config()
end
-- The match code (and the Summer autopilot, with copies of its own) still reads cfg.limit[slot] and so on: these are views that ask which unit stands in
-- that slot. Limits and waves are saved only when they differ from 0; an order is a rank and is always saved, a unit with none ranks by its slot.
local slotUnit = {} -- hotbar slot -> unit id of the equipped team (the Units strip fills it in the lobby, the hotbar read in a match)
local function view(field, own) -- own = getter of a fixed set (each tab edits only its own), nil = whichever set the match uses (store)
    local rank = isRank(field)
    local function st()
        return own and own() or store()
    end
    return setmetatable({}, {
        __index = function(_, slot)
            local id = slotUnit[slot]
            local u = id and st()[id]
            local v = u and u[field]
            if v ~= nil then
                return v
            end
            return rank and slot or 0
        end,
        __newindex = function(_, slot, v)
            local id = slotUnit[slot]
            if not id then
                return
            end -- an empty slot has no unit to remember it for
            local u = st()[id] or {}
            st()[id] = u
            if not rank and v == 0 then
                u[field] = nil
            else
                u[field] = v
            end -- (a and nil or v would keep the 0)
            if next(u) == nil then
                st()[id] = nil
            end
        end,
    })
end
for _, f in FIELDS do
    cfg[f] = view(f)
end
local function stadiumSet()
    cfg.unit_stadium = cfg.unit_stadium or {}
    return cfg.unit_stadium
end
local SV = {} -- the Stadium tab's set, also outside a Stadium match
for _, f in FIELDS do
    SV[f] = view(f, stadiumSet)
end
local function adoptLegacy()
    local L = cfg.slot_legacy
    if not L or not next(slotUnit) then
        return
    end
    for f, arr in L do
        local moved = false
        if isRank(f) then
            for i = 1, 6 do
                if arr[i] ~= nil and arr[i] ~= i then
                    moved = true
                end
            end
        end
        for slot, id in slotUnit do
            local v = arr[slot]
            if v ~= nil and (isRank(f) and moved or (not isRank(f) and v ~= 0)) then
                cfg.unit[id] = cfg.unit[id] or {}
                cfg.unit[id][f] = v
            end
        end
    end
    cfg.slot_legacy = nil
    Core.save_config()
end
local function setTeam(ids) -- ids[slot] = unit id (nil = empty slot)
    for i = 1, 6 do
        slotUnit[i] = ids[i]
    end
    adoptLegacy()
end

local AutoPlay = {}
local function alive()
    return env.ZenoHub == Hub
end

-- LevelData is set a moment after the match loads.
local level
for _ = 1, 30 do
    level = Hub.mode == "match" and Game.loader().LevelData
    if level or Hub.mode ~= "match" then
        break
    end
    task.wait(1)
end
local function stageKey()
    if not level then
        return "-"
    end
    local mode, map = Game.stage(level)
    return ("%s | %s | %s"):format(tostring(mode), tostring(map), tostring(level._difficulty))
end
-- Map coordinates are the same in every mode that uses a map (raid and dungeon room: same spots), so picked spots are per map.
local function mapKey()
    if not level then
        return "-"
    end
    local _, map = Game.stage(level)
    return tostring(level.map or map)
end

------------------------------------------------------------------ UI
local Tabs = Hub.UI and Hub.UI.Tabs
local ui = {}
if Tabs then
    local lib = Hub.UI.Library
    -- The Auto Play tab edits only its own unit settings; the Stadium tab keeps a separate set (cfg.unit_stadium), also inside a Stadium match.
    local V = {}
    for _, f in FIELDS do
        V[f] = view(f, function()
            return cfg.unit
        end)
    end
    local function set(key, after)
        return function(v)
            cfg[key] = v
            Core.save_config()
            if after then
                after(v)
            end
        end
    end
    -- Main panel: what most people touch.
    local main = Tabs.AutoPlay:AddLeftGroupbox("Auto Play", "bot")
    main:AddToggle("AutoPlayEnable", {
        Text = "Enable Auto Play",
        Tooltip = "Places your six units by itself. A macro assigned to the stage runs instead when Play Macro is on.",
        Default = cfg.enable,
        Callback = function(v)
            set("enable")(v)
            if v and AutoPlay.start then
                AutoPlay.start()
            end
        end,
    })
    main:AddToggle(
        "AutoPlayUpgrade",
        {
            Text = "Enable Auto Upgrade",
            Tooltip = "Upgrades the placed units, in the order of Upgrade Method.",
            Default = cfg.upgrade,
            Callback = set("upgrade"),
        }
    )
    main:AddToggle("AutoPlayShowPlan", {
        Text = "Show Plan",
        Tooltip = "Draws the spots the units still to place would take, with the path point and the ground and hill reach.",
        Default = false,
        Callback = function(v)
            if AutoPlay.showPlan then
                AutoPlay.showPlan(v)
            elseif v then
                lib:Notify("Show Plan works inside a match")
            end
        end,
    })
    main:AddSlider(
        "AP_Distance",
        {
            Text = "Distance",
            Tooltip = "Where along the enemy path your units stand, from the enemy spawn to your base.",
            Default = cfg.distance,
            Min = 0,
            Max = 100,
            Rounding = 0,
            Suffix = "%",
            Callback = set("distance"),
        }
    )
    main:AddToggle(
        "AP_BestSpot",
        {
            Text = "Best Spot",
            Tooltip = "Finds where your units reach the most enemy path the soonest, instead of using Distance.",
            Default = cfg.best_spot,
            Callback = set("best_spot"),
        }
    )
    main:AddSlider(
        "AP_Hill",
        {
            Text = "Hill Reach",
            Tooltip = "How far from that point hill units (and units that can use either) may stand on hills, as a share of their range.",
            Default = cfg.hill,
            Min = 0,
            Max = 100,
            Rounding = 0,
            Suffix = "%",
            Callback = set("hill"),
        }
    )
    main:AddToggle(
        "AP_HybridHill",
        {
            Text = "Hybrid Units on Hills",
            Tooltip = "Units that can stand on ground or hills (not buffers, not money units) take a hill spot when one is within Hill Reach, because Soaring enemies only take damage from units on a hill.",
            Default = cfg.hybrid_hill,
            Callback = set("hybrid_hill"),
        }
    )
    -- Same saved key as the old Joiner > Portal Joiner toggle (joiner.portal.lanes), now for every stage.
    local jp = Core.config.joiner and Core.config.joiner.portal
    if jp then
        main:AddToggle("AP_Lanes", {
            Text = "Place Where Lanes Meet",
            Tooltip = "On a map with more than one enemy lane (Sky Island, Shibuya, Assassin Park) the units stand where the lanes come together, instead of at Distance. Maps with one lane are not changed.",
            Default = jp.lanes ~= false,
            Callback = function(v)
                jp.lanes = v
                Core.save_config()
            end,
        })
    end
    main:AddToggle(
        "AP_Pack",
        {
            Text = "Pack Units Tight",
            Tooltip = "Units stand close together and may stand on the road. Needs Place Anywhere on (Settings > Automatic).",
            Default = cfg.pack,
            Callback = set("pack"),
        }
    )
    -- The Map Picker's spots (Map Picker box, saved per map); the key AutoPlayUseLearned is the old name, kept so saved configs still match.
    main:AddToggle(
        "AutoPlayUseLearned",
        {
            Text = "Use Map Picker Spots",
            Tooltip = "Each unit is placed at the spot you picked for it in the Map Picker.",
            Default = cfg.use_learned,
            Callback = set("use_learned"),
        }
    )
    ui.status = main:AddLabel("Status: -", true)
    ui.slots = main:AddLabel("Slots: -", true)

    -- Per unit: a strip of the six hotbar portraits (clones of the game's own hotbar viewports); click one to edit its limits.
    local units = Game.data("Units")
    local sel, loading = 1, false
    local sliders, shown, lastEq = {}, "", {}
    local strip = Tabs.AutoPlay:AddLeftGroupbox("Team", "users")
    local function new(class, props, parent)
        local o = Instance.new(class)
        for k, v in props do
            o[k] = v
        end
        o.Parent = parent
        return o
    end
    local function equipped()
        local ok, col = pcall(function()
            if Hub.mode == "match" then
                return Game.loader().load_client_service(script, "GUIService").session.collection.collection_profile_data
            end
            return Game.profile().collection
        end)
        local out = {}
        if ok and col then
            for i = 1, 6 do
                local uuid = col.equipped_units[i] or col.equipped_units[tostring(i)]
                local u = uuid and col.owned_units[uuid]
                out[i] = u and u.unit_id
            end
        end
        return out
    end
    local function unitName(i, eq)
        local d = eq[i] and units[eq[i]]
        return d and d.name or "empty"
    end
    local extra = {} -- every unit strip: { cells, sel, label }
    local function paintStrip(e, eq)
        for i, c in e.cells do
            c.line.Color = i == e.sel and lib.Scheme.AccentColor or lib.Scheme.OutlineColor
        end
        e.label:SetText(("Unit %d: %s (its settings follow it into any slot or team)"):format(e.sel, unitName(e.sel, eq or equipped())))
    end
    local function portraits(eq, cs)
        local hb = LP:FindFirstChild("PlayerGui") and LP.PlayerGui:FindFirstChild("spawn_units")
        hb = hb and hb:FindFirstChild("Lives") and hb.Lives.Frame.Units
        for i, c in cs do
            local old = c.btn:FindFirstChild("Portrait")
            if old then
                old:Destroy()
            end
            local src = hb and hb:FindFirstChild(tostring(i)) and hb[tostring(i)].Main:FindFirstChild("View")
            if src and eq[i] then
                local v = src:Clone()
                for _, k in v:GetChildren() do
                    if k:IsA("UIScale") or k:IsA("UIAspectRatioConstraint") then
                        k:Destroy()
                    end
                end
                v.Name, v.Size, v.Position, v.AnchorPoint, v.BackgroundTransparency, v.ZIndex, v.Visible =
                    "Portrait", UDim2.fromScale(1, 1), UDim2.new(), Vector2.zero, 1, 2, true
                v.Parent = c.btn
            end
        end
    end
    -- A strip of the six hotbar portraits (clones of the game's own hotbar viewports) in `box`; clicking one calls onPick(slot). The Stadium tab builds its own (src/stadium.lua).
    local function buildStrip(box, id, onPick)
        local e = { cells = {}, sel = 1, label = box:AddLabel("Unit 1", true) }
        local holder = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
        new(
            "UIListLayout",
            { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 5), VerticalAlignment = Enum.VerticalAlignment.Center },
            holder
        )
        for i = 1, 6 do
            local b = new(
                "TextButton",
                {
                    Size = UDim2.new(1 / 6, -5, 1, 0),
                    Text = "",
                    AutoButtonColor = false,
                    ClipsDescendants = true,
                    LayoutOrder = i,
                    BackgroundColor3 = lib.Scheme.MainColor,
                }
            )
            new("UICorner", { CornerRadius = UDim.new(0, 10) }, b)
            new("UIAspectRatioConstraint", { AspectType = Enum.AspectType.FitWithinMaxSize, DominantAxis = Enum.DominantAxis.Width }, b)
            local line = new("UIStroke", { Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, b)
            new(
                "TextLabel",
                {
                    BackgroundTransparency = 1,
                    Size = UDim2.fromOffset(16, 16),
                    Position = UDim2.fromOffset(4, 2),
                    Text = tostring(i),
                    ZIndex = 5,
                    TextColor3 = Color3.new(1, 1, 1),
                    TextSize = 13,
                    FontFace = lib.Scheme.Font,
                    TextXAlignment = Enum.TextXAlignment.Left,
                    TextStrokeTransparency = 0.4,
                },
                b
            )
            b.Parent = holder
            e.cells[i] = { btn = b, line = line }
            b.MouseButton1Click:Connect(function()
                e.sel = i
                paintStrip(e)
                onPick(i)
            end)
        end
        box:AddUIPassthrough(id, { Instance = holder, Height = 62 })
        table.insert(extra, e)
        portraits(lastEq, e.cells)
        paintStrip(e, lastEq)
        return e
    end
    function AutoPlay.addStrip(box, id, onPick)
        return buildStrip(box, id, onPick)
    end
    -- Per-unit Target dropdown (cfg.unit[id].priority). Soaring is listed only for units that can stand on a hill: the game offers it only to a unit with the _on_hill attribute.
    local unitTarget
    local function showTarget()
        if not unitTarget then
            return
        end
        local id = lastEq[sel]
        local d = id and units[id]
        local vals = table.clone(UNIT_PRIOS)
        if d and (d.hill_unit or d.hybrid_placement) then
            table.insert(vals, "soaring")
        end
        local own = id and cfg.unit[id] and cfg.unit[id].priority
        loading = true
        unitTarget:SetValues(vals)
        unitTarget:SetValue(table.find(vals, own) and own or UNIT_PRIOS[1])
        loading = false
    end
    local mainStrip = buildStrip(strip, "AP_UnitStrip", function(i)
        AutoPlay.selectSlot(i)
    end)
    function AutoPlay.selectSlot(i)
        sel = i
        mainStrip.sel = i
        loading = true
        for field, s in sliders do
            s:SetValue(V[field][i])
        end
        loading = false
        showTarget()
        paintStrip(mainStrip)
    end
    -- The hotbar changes when the team does (Teams / Team Equipper): rebuild the portraits when the six ids differ.
    task.spawn(function()
        while not lib.Unloaded do
            local ok, err = pcall(function()
                local eq = equipped()
                setTeam(eq)
                local sig = table.concat({ eq[1] or "-", eq[2] or "-", eq[3] or "-", eq[4] or "-", eq[5] or "-", eq[6] or "-" }, ",")
                if sig ~= shown then
                    shown, lastEq = sig, eq
                    for _, e in extra do
                        portraits(eq, e.cells)
                        paintStrip(e, eq)
                    end
                    AutoPlay.selectSlot(sel) -- the selected slot may hold another unit now: show its settings
                    if AutoPlay.refreshLists then
                        AutoPlay.refreshLists()
                    end
                end
            end)
            if not ok then
                Core.log("ERROR autoplay strip:", err)
                task.wait(10)
            end
            if AutoPlay.drawPictures then
                pcall(AutoPlay.drawPictures)
            end
            task.wait(2)
        end
    end)

    local function perUnit(box, field, title, min, max)
        sliders[field] = box:AddSlider("AP_" .. field, {
            Text = title,
            Default = V[field][1],
            Min = min,
            Max = max,
            Rounding = 0,
            Callback = function(v)
                if loading then
                    return
                end
                V[field][sel] = v
                Core.save_config()
                if AutoPlay.refreshLists then
                    AutoPlay.refreshLists()
                end
            end,
        })
    end
    local per = Tabs.AutoPlay:AddLeftTabbox()
    per.Name = "Unit Limits" -- layout.lua puts it right under the Team box
    local t1 = per:AddTab("Caps")
    t1:AddLabel("Place Cap: copies to place. 0 = as many as allowed, -1 = leave this unit out.", true)
    perUnit(t1, "limit", "Place Cap", -1, 10)
    t1:AddLabel("Upgrade Cap: level to stop at. 0 = maximum, -1 = after the other units, -2 = never.", true)
    perUnit(t1, "ulimit", "Upgrade Cap", -2, 12)
    local t2 = per:AddTab("Waves")
    t2:AddLabel("Wave a unit starts being placed or upgraded. 0 = from the start.", true)
    perUnit(t2, "wave", "Place on Wave", 0, 60)
    perUnit(t2, "uwave", "Upgrade on Wave", 0, 60)
    local t3 = per:AddTab("Target")
    t3:AddLabel("Who this unit shoots at. Use global follows the Target tab on the right.", true)
    unitTarget = t3:AddDropdown("AP_unit_priority", {
        Text = "Target",
        Values = UNIT_PRIOS,
        Default = UNIT_PRIOS[1],
        Callback = function(v)
            local id = lastEq[sel]
            if loading or not id then
                return
            end
            local u = cfg.unit[id] or {}
            cfg.unit[id] = u
            u.priority = v ~= UNIT_PRIOS[1] and v or nil
            if next(u) == nil then
                cfg.unit[id] = nil
            end
            Core.save_config()
        end,
    })
    showTarget()

    -- Everything else, grouped by purpose.
    local adv = Tabs.AutoPlay:AddRightTabbox()
    local a1 = adv:AddTab("Behavior")
    a1:AddToggle(
        "AutoPlayOpening",
        {
            Text = "Smart Opening",
            Tooltip = "When your first unit is too expensive, place farm units first instead of waiting.",
            Default = cfg.opening,
            Callback = set("opening"),
        }
    );
    ((Hub.Units and Hub.Units.box("vegito")) or a1):AddToggle(
        "AutoPlayFuse",
        {
            Text = "Auto Fuse Vegito",
            Tooltip = "With Carrot (Ultra) and Vego (Mage II) both on the hotbar: casts the fusion on the right one (stat potentials, level, relic) once both are ready. Upgrading is left to Auto Upgrade.",
            Default = cfg.fuse,
            Callback = set("fuse"),
        }
    )
    local fb = (Hub.Units and Hub.Units.box("vegito")) or a1
    fb:AddDropdown(
        "AutoPlayFuseOn",
        {
            Text = "Fuse On",
            Tooltip = "Which unit casts the fusion: the stronger one (better stats), Carrot or Vego.",
            Values = { "Better One", "Carrot", "Vego" },
            Default = cfg.fuse_on,
            Callback = set("fuse_on"),
        }
    )
    fb:AddToggle(
        "AutoPlayFuseSoar",
        {
            Text = "Only Fuse on Maps Without Soar Enemies",
            Tooltip = "Skips the fusion for the round once a Soaring enemy shows up.",
            Default = cfg.fuse_nosoar,
            Callback = set("fuse_nosoar"),
        }
    )
    a1:AddDropdown("AP_Method", {
        Text = "Upgrade Method",
        Tooltip = "Adaptive balances farm income and damage, with priority for a threatened base. Upgrade Cap always applies.",
        Values = METHODS,
        Default = cfg.method,
        Callback = set("method", function(v)
            if v ~= METHODS[4] then
                cfg.method_script = v
            end -- what Script mode in the Upgrade Order list returns to
            if AutoPlay.refreshLists then
                AutoPlay.refreshLists()
            end
        end),
    })

    a1:AddToggle("AutoPlayFollow", {
        Text = "Follow Teammates' Placement",
        Tooltip = "Matchmaking only: your damage units wait for the other players' and stand where theirs do.",
        Default = cfg.follow.enable,
        Callback = function(v)
            cfg.follow.enable = v
            Core.save_config()
        end,
    })
    a1:AddSlider("AutoPlayFollowUnits", {
        Text = "Wait for Teammate Units",
        Suffix = " units",
        Tooltip = "Damage units of the other players to wait for before placing yours.",
        Default = cfg.follow.units,
        Min = 1,
        Max = 12,
        Rounding = 0,
        Callback = function(v)
            cfg.follow.units = v
            Core.save_config()
        end,
    })
    a1:AddSlider("AutoPlayFollowWave", {
        Text = "Place Anyway at",
        Suffix = " wave",
        Tooltip = "Your units are placed at this wave even when the others have not placed enough.",
        Default = cfg.follow.wave,
        Min = 1,
        Max = 30,
        Rounding = 0,
        Callback = function(v)
            cfg.follow.wave = v
            Core.save_config()
        end,
    })

    local a4 = adv:AddTab("Target")
    a4:AddDropdown(
        "AP_Priority",
        {
            Text = "Target Priority",
            Tooltip = "Who your units shoot at. Game default leaves it alone. A unit's own Target (Team box) wins.",
            Values = PRIOS,
            Default = cfg.priority,
            Callback = set("priority"),
        }
    )
    a4:AddDropdown(
        "AP_BossPriority",
        {
            Text = "Boss Target Priority",
            Tooltip = "Who your units shoot at while the stage's boss is alive.",
            Values = PRIOS,
            Default = cfg.boss_priority,
            Callback = set("boss_priority"),
        }
    )

    -- Order lists: Script = the hub decides, Custom = your order. Use / Skip leaves a unit in or out, the arrows move it.
    local lists = {}
    local S = lib.Scheme
    local function ranked(field, set)
        set = set or V
        local s = { 1, 2, 3, 4, 5, 6 }
        table.sort(s, function(a, b)
            if set[field][a] ~= set[field][b] then
                return set[field][a] < set[field][b]
            end
            return a < b
        end)
        return s
    end
    local function syncSlider(field, slot)
        if slot ~= sel or not sliders[field] then
            return
        end
        loading = true
        sliders[field]:SetValue(V[field][slot])
        loading = false
    end
    local function arrow(icon, fallback, x, parent)
        local props = { Size = UDim2.fromOffset(22, 22), AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, x, 0.5, 0) }
        local ic = lib:GetIcon(icon)
        local b
        if ic then
            props.ImageColor3 = S.FontColor
            b = lib:CreateIcon(ic, props, true)
        else
            props.Text, props.TextSize, props.BackgroundTransparency, props.TextColor3, props.FontFace =
                fallback, 14, 1, S.FontColor, S.Font
            b = new("TextButton", props)
        end
        b.Parent = parent
        return b
    end
    local USE, SKIP =
        { Color3.fromRGB(34, 72, 54), Color3.fromRGB(120, 230, 160) }, { Color3.fromRGB(78, 38, 48), Color3.fromRGB(240, 120, 130) }
    -- One order list in `box`. def.V = the unit set it edits (default: the Auto Play tab's). The Stadium tab builds its own (src/stadium.lua).
    local function buildList(box, id, def)
        local set = def.V or V
        local hint = box:AddLabel(def.hint, true)
        if def.extra then
            def.extra(box)
        end
        local frame = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
        new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, frame)
        local L, rows, segBtn = { box = box, hint = hint }, {}, {}
        local seg = new("Frame", { Size = UDim2.new(1, 0, 0, 28), BackgroundColor3 = S.MainColor, LayoutOrder = 0 }, frame)
        new("UICorner", { CornerRadius = UDim.new(0, 8) }, seg)
        L.seg = seg
        for n, name in def.names or { "Script", "Custom" } do
            local b = new("TextButton", {
                Size = UDim2.new(0.5, -4, 1, -6),
                Position = UDim2.new((n - 1) * 0.5, n == 1 and 3 or 1, 0, 3),
                Text = name,
                AutoButtonColor = false,
                TextSize = 14,
                FontFace = S.Font,
                BorderSizePixel = 0,
            }, seg)
            new("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
            b.MouseButton1Click:Connect(function()
                def.setCustom(n == 2)
                L.refresh()
            end)
            segBtn[n] = b
        end
        local function move(k, dir)
            if not def.isCustom() or not rows[k + dir] then
                return
            end
            local s = ranked(def.field, set)
            for rank, slot in s do
                set[def.field][slot] = rank
            end -- ties become a strict order first
            set[def.field][s[k]], set[def.field][s[k + dir]] = k + dir, k
            Core.save_config()
            L.refresh()
        end
        for k = 1, 6 do
            local r = { k = k }
            r.frame = new("Frame", { Size = UDim2.new(1, 0, 0, 40), BackgroundColor3 = S.MainColor, LayoutOrder = k }, frame)
            new("UICorner", { CornerRadius = UDim.new(0, 8) }, r.frame)
            r.num = new(
                "TextLabel",
                {
                    Size = UDim2.fromOffset(22, 22),
                    Position = UDim2.new(0, 6, 0.5, -11),
                    BackgroundColor3 = S.OutlineColor,
                    TextColor3 = S.FontColor,
                    TextSize = 13,
                    FontFace = S.Font,
                },
                r.frame
            )
            new("UICorner", { CornerRadius = UDim.new(0, 6) }, r.num)
            r.picture = Hub.UIKit.draw.cell(r.frame, UDim2.fromOffset(34, 3), 34)
            r.name = new("TextLabel", {
                Position = UDim2.fromOffset(76, 0),
                Size = UDim2.new(1, -184, 1, 0),
                BackgroundTransparency = 1,
                TextColor3 = S.FontColor,
                TextSize = 14,
                FontFace = S.Font,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextTruncate = Enum.TextTruncate.AtEnd,
            }, r.frame)
            r.pill = new("TextButton", {
                AnchorPoint = Vector2.new(1, 0.5),
                Position = UDim2.new(1, -58, 0.5, 0),
                Size = UDim2.fromOffset(46, 22),
                AutoButtonColor = false,
                TextSize = 13,
                FontFace = S.Font,
                BorderSizePixel = 0,
            }, r.frame)
            new("UICorner", { CornerRadius = UDim.new(0, 6) }, r.pill)
            r.up, r.down = arrow("chevron-up", "^", -30, r.frame), arrow("chevron-down", "v", -6, r.frame)
            r.pill.MouseButton1Click:Connect(function()
                def.toggle(r.slot)
                L.refresh()
            end)
            r.up.MouseButton1Click:Connect(function()
                move(r.k, -1)
            end)
            r.down.MouseButton1Click:Connect(function()
                move(r.k, 1)
            end)
            rows[k] = r
        end
        function L.refresh()
            local custom = def.isCustom()
            for n, b in segBtn do
                local on = (n == 2) == custom
                b.BackgroundTransparency, b.BackgroundColor3, b.TextColor3 =
                    on and 0 or 1, S.AccentColor, on and S.BackgroundColor or S.FontColor
            end
            for k, slot in custom and ranked(def.field, set) or { 1, 2, 3, 4, 5, 6 } do
                local r, skip = rows[k], def.skipped(slot)
                local d = lastEq[slot] and units[lastEq[slot]]
                r.slot = slot
                r.name.Text = d and d.name:gsub("%s*%b()", "") or ("Slot " .. slot)
                r.name.TextTransparency = (skip or not d) and 0.55 or 0
                r.num.Text = tostring(custom and k or slot)
                r.pill.Text = skip and "Skip" or "Use"
                r.pill.BackgroundColor3, r.pill.TextColor3 = unpack(skip and SKIP or USE)
                r.up.Visible, r.down.Visible = custom and k > 1, custom and k < 6
            end
            L.pictures()
        end
        -- only while the list can be seen: a picture is a 3D view
        function L.pictures()
            if not (lib:IsShown() and box.Tab.Frame.Visible and box.BoxHolder.Visible) then
                return
            end
            local owned = Hub.UIKit.draw.copies()
            for _, r in rows do
                local unit = r.slot and lastEq[r.slot]
                r.picture(unit, nil, unit and owned[unit])
            end
        end
        -- for a page that draws the list its own way (src/eventpages.lua)
        L.def, L.move = def, move
        function L.slots()
            return def.isCustom() and ranked(def.field, set) or { 1, 2, 3, 4, 5, 6 }
        end
        L.pass = box:AddUIPassthrough(id, { Instance = frame, Height = 296 })
        table.insert(lists, L)
        return L
    end
    local orderLists = {}
    local function makeList(title, icon, def)
        orderLists[def.field] = buildList(Tabs.AutoPlay:AddRightGroupbox(title, icon), "AP_" .. def.field .. "_list", def)
    end
    function AutoPlay.addOrderList(box, id, def)
        return buildList(box, id, def)
    end
    makeList("Place Order", "list-ordered", {
        field = "order",
        names = { "Hotbar", "My Order" },
        hint = "Skip leaves the unit out.",
        isCustom = function()
            return cfg.place_custom
        end,
        setCustom = function(v)
            cfg.place_custom = v
            Core.save_config()
        end,
        skipped = function(slot)
            return V.limit[slot] == -1
        end,
        toggle = function(slot)
            V.limit[slot] = V.limit[slot] == -1 and 0 or -1
            Core.save_config()
            syncSlider("limit", slot)
        end,
    })
    makeList("Upgrade Order", "arrow-up-narrow-wide", {
        field = "uorder",
        names = { "Method", "My Order" },
        hint = "Skip never upgrades the unit.",
        extra = function(box)
            box:AddToggle(
                "AP_UpgradeOne",
                {
                    Text = "One at a time",
                    Default = cfg.upgrade_one,
                    Callback = set("upgrade_one"),
                    Tooltip = "Custom order only. On: the first unit in the list is upgraded first and the hub waits for the money, never moving on. Off: buys the first affordable unit in your order, so cheaper units further down still get upgraded while it saves up.",
                }
            )
        end,
        isCustom = function()
            return cfg.method == METHODS[4]
        end,
        setCustom = function(v)
            local m = v and METHODS[4] or (cfg.method_script ~= METHODS[4] and cfg.method_script or METHODS[1])
            lib.Options.AP_Method:SetValue(m) -- the dropdown writes cfg.method and refreshes the lists
        end,
        skipped = function(slot)
            return V.ulimit[slot] == -2
        end,
        toggle = function(slot)
            V.ulimit[slot] = V.ulimit[slot] == -2 and 0 or -2
            Core.save_config()
            syncSlider("ulimit", slot)
        end,
    })
    function AutoPlay.refreshLists()
        for _, L in lists do
            L.refresh()
        end
    end
    function AutoPlay.drawPictures()
        for _, L in lists do
            L.pictures()
        end
    end
    -- For the tab's pages (src/autoplaypage.lua): the same saved settings as the sliders, for any hotbar slot.
    AutoPlay.page = {
        orders = orderLists,
        labels = { ui.status, ui.slots },
        get = function(field, slot)
            return V[field][slot]
        end,
        set = function(field, slot, v)
            V[field][slot] = v
            Core.save_config()
            syncSlider(field, slot)
            AutoPlay.refreshLists()
        end,
        targets = function(slot) -- the values of the unit's Target, the first one means "as all units"
            local d = lastEq[slot] and units[lastEq[slot]]
            local out = table.clone(UNIT_PRIOS)
            if d and (d.hill_unit or d.hybrid_placement) then
                table.insert(out, "soaring")
            end
            return out
        end,
        target = function(slot)
            local u = lastEq[slot] and cfg.unit[lastEq[slot]]
            return u and u.priority or UNIT_PRIOS[1]
        end,
        setTarget = function(slot, v)
            local id = lastEq[slot]
            if not id then
                return
            end
            local u = cfg.unit[id] or {}
            cfg.unit[id] = u
            u.priority = v ~= UNIT_PRIOS[1] and v or nil
            if next(u) == nil then
                cfg.unit[id] = nil
            end
            Core.save_config()
            if slot == sel then
                showTarget()
            end
        end,
    }
    lastEq = equipped()
    setTeam(lastEq)
    AutoPlay.refreshLists()
    function AutoPlay.unitName(i)
        return unitName(i, lastEq)
    end -- for the Map Picker
    function AutoPlay.unitId(i)
        return lastEq[i]
    end -- unit id of hotbar slot i (nil = empty), for the Map Picker
end

local lastStatus
local function status(text)
    if text ~= lastStatus and ui.status then
        ui.status:SetText("Status: " .. text)
    end
    lastStatus = text
    AutoPlay.last = text -- the Black Screen reads it
end

-- Also needed in the lobby (the Stadium tab, src/stadium.lua), so set before the lobby returns below.
AutoPlay.METHODS = METHODS
function AutoPlay.slotUnit(i)
    return slotUnit[i]
end
function AutoPlay.stadiumUnits()
    return stadiumSet()
end
AutoPlay.stadiumView = SV -- slot -> value views of the Stadium set (limit, ulimit, wave, uwave, order, uorder)
if Hub.mode ~= "match" then
    return AutoPlay
end

-- Summer Hunt started by Auto Summer Hunt: its own settings on top of nothing (src/summer.lua); the saved config is not read or written.
do
    -- pilot = the Hunt's own settings (a copy, nothing saved). lanePilot = the saved settings themselves, read and written through a proxy that only
    -- answers Distance Percentage from the lanes on a multi-lane map (in-match toggles used to land on a copy and were gone next match).
    local ok, ov, hunt = pcall(function()
        local p = (Hub.Takedown and Hub.Takedown.pilot(defaults, METHODS)) or (Hub.Summer and Hub.Summer.pilot(defaults, METHODS))
        if p then
            return p, true
        end
        return Hub.Summer and Hub.Summer.lanePilot(cfg), false
    end)
    if ok and ov then
        cfg = ov
        if hunt then
            Core.log("autoplay: Summer autopilot settings")
        end
    elseif not ok then
        Core.log("ERROR autoplay pilot", ov)
    end
end

------------------------------------------------------------------ match side
local StadiumPlay = Hub.require("stadium_play")
local defs = Game.data("Units")
local Traits = Game.data("Traits")
local STEP = 2 -- studs between sampled path points and between candidate cells
local upBlock = setmetatable({}, { __mode = "k" }) -- unit -> os.clock() until which its upgrade is not tried again (it was just refused)
local counts = { placed = 0, refused_pos = 0, refused_silent = 0, upgrades = 0, learned_cap = 0 }
local t0 = os.clock()

-- Hotbar: slot -> { uuid, id, def, owned }. The GUIService session appears a few seconds after the match loads.
local function hotbar()
    local gs = Game.loader().load_client_service(script, "GUIService")
    local col = gs.session.collection.collection_profile_data
    local out = {}
    for slot = 1, 6 do
        local uuid = col.equipped_units[slot] or col.equipped_units[tostring(slot)]
        local u = uuid and col.owned_units[uuid]
        local d = u and defs[u.unit_id]
        if d then
            out[slot] = { uuid = uuid, id = u.unit_id, def = d, owned = u, traits = u.traits }
        end
    end
    local ids = {}
    for slot, h in out do
        ids[slot] = h.id
    end
    setTeam(ids)
    return out
end

local function isFarm(def)
    return (def.farm_amount or 0) > 0
end
local function roleOf(def)
    if isFarm(def) then
        return "farm"
    end
    if def._show_as_buff_unit then
        return "buffer"
    end
    return "dps"
end
local function hitR(def)
    return def.override_hitbox_radius or 1.87
end

-- Whose damage a buff unit raises. Commander / Windsong: the game's attack data (damage_buff__physical / __magic); Elfy: docs/game-rules.md. Idol is global
-- (no reach to care about). Buff units not listed count for every damage type.
local BUFFS = {
    erwin = "physical",
    wendy = "magic",
    leafa = "magic",
    leafa_evolved = "magic",
    hoshino = "none",
    hoshino_evolved = "none",
    hoshino_2 = "none",
    hoshino_2_evolved = "none",
}
local function buffKind(h)
    return roleOf(h.def) == "buffer" and (BUFFS[h.id] or "any") or nil
end
local function covers(buffs, kind)
    return buffs == "any" or (buffs ~= nil and buffs == kind)
end

local function dpsAt(def, level)
    local dmg, cd = def.damage or 0, def.attack_cooldown or 1
    for l = level, 1, -1 do
        local u = def.upgrade and def.upgrade[l]
        if u and u.damage then
            dmg = u.damage
            cd = u.attack_cooldown or cd
            break
        end
    end
    return dmg / math.max(cd, 0.1)
end

-- Level a unit reaches as far as Auto Upgrade takes it, and its range / damage per second there (placement is permanent).
local function plannedLevel(slot, h)
    local lim = cfg.ulimit[slot] or 0
    if not upOn() or lim == -2 or not h.def.upgrade then
        return 0
    end
    return lim > 0 and math.min(lim, #h.def.upgrade) or #h.def.upgrade
end
local function plannedPower(slot, h, level)
    if isFarm(h.def) or buffKind(h) == "none" then
        return 0
    end
    return dpsAt(h.def, level or plannedLevel(slot, h)) * (h.owned and h.owned.trait_stats and h.owned.trait_stats.potency_stat or 1)
end
local function plannedRange(slot, h)
    local lvl = plannedLevel(slot, h)
    local range = h.def.range or 10
    for l = lvl, 1, -1 do
        local up = h.def.upgrade[l]
        if up and up.range then
            range = up.range
            break
        end
    end
    local stat = h.owned and h.owned.trait_stats and h.owned.trait_stats.range_stat or 1
    return range * stat * Game.modifier("player_range_scale")
end

-- spawn_cap (3 when the data has none: Dark Mage, user 2026-10-26; a wrong guess is corrected by the server's refusal, see learnedCap), or 1 for the "unique" trait
-- (the server refuses a second copy, verified 2026-10-25). Other `singular` traits (Divine, Golden, Reaper, Sniper ...) only mean "no tier numeral", not a placement limit.
local learnedCap = {} -- uuid -> cap the server enforced (a silent refusal while that many stand)
local function placementCap(h)
    local cap = h.def.spawn_cap or (h.id == "giselle_evolved" and 4 or 3)
    for _, t in h.traits or {} do
        if t.trait == "unique" then
            cap = 1
        end
    end
    return math.min(cap, learnedCap[h.uuid] or math.huge)
end

------------------------------------------------------------------ path
-- Enemy lanes: _BASES.pve.LANES.<n> holds parts spawn, 1..k, final. Resampled every STEP studs; prog = 0 at the spawn, 1 at the base.
local lanes, laneSig = {}, nil
function AutoPlay.lanes()
    return lanes
end -- src/takedown.lua places its unit from the lane start
local function buildLane(pts) -- pts = Vector3 route points, enemy side first; nil when too short
    if #pts < 2 then
        return nil
    end
    local samples, total = {}, 0
    for i = 1, #pts - 1 do
        total += (pts[i + 1] - pts[i]).Magnitude
    end
    local run = 0
    for i = 1, #pts - 1 do
        local a, b = pts[i], pts[i + 1]
        local len = (b - a).Magnitude
        for d = 0, len - 0.01, STEP do
            table.insert(samples, { p = a:Lerp(b, d / len), prog = (run + d) / total })
        end
        run += len
    end
    table.insert(samples, { p = pts[#pts], prog = 1 })
    return { samples = samples, length = total, base = pts[#pts], first = pts[1] }
end

local function loadLanes()
    local out = StadiumPlay.arenaLanes() -- Stadium: _BASES.pve.LANES holds one placeholder lane there, the arena routes win
    if #out > 0 then
        return out
    end
    local root = workspace:FindFirstChild("_BASES") and workspace._BASES:FindFirstChild("pve")
    root = root and root:FindFirstChild("LANES")
    for _, lane in root and root:GetChildren() or {} do
        local num, spawn, final = {}, nil, nil
        for _, p in lane:GetChildren() do
            if p:IsA("BasePart") then
                if p.Name == "spawn" then
                    spawn = p
                elseif p.Name == "final" then
                    final = p
                elseif tonumber(p.Name) then
                    table.insert(num, p)
                end
            end
        end
        table.sort(num, function(a, b)
            return tonumber(a.Name) < tonumber(b.Name)
        end)
        local pts = {}
        if spawn then
            table.insert(pts, spawn.Position)
        end
        for _, p in num do
            table.insert(pts, p.Position)
        end
        if final then
            table.insert(pts, final.Position)
        end
        local lane = buildLane(pts)
        if lane then
            table.insert(out, lane)
        end
    end
    return out
end
local function pathPoint(frac) -- point at fraction of the longest lane
    local best
    for _, l in lanes do
        if not best or l.length > best.length then
            best = l
        end
    end
    if not best then
        return nil
    end
    return best.samples[math.clamp(math.floor(frac * (#best.samples - 1)) + 1, 1, #best.samples)].p
end

-- The route point inside the reach of the most buff Defenses standing (Misty Tower presets), deepest inside on a tie; nil when none stands or none reaches a route point.
local function auraPoint()
    local buffs = Hub.Misty and Hub.Misty.auras and Hub.Misty.auras()
    if not buffs or #buffs == 0 then
        return nil
    end
    local best, bestScore = nil, 0
    for _, l in lanes do
        for i = 1, #l.samples, 2 do
            local p, score = l.samples[i].p, 0
            for _, b in buffs do
                local d = (Vector3.new(p.X - b.pos.X, 0, p.Z - b.pos.Z)).Magnitude
                if d <= b.range then
                    score += 1000 + (b.range - d)
                end
            end
            if score > bestScore then
                best, bestScore = p, score
            end
        end
    end
    return best
end

------------------------------------------------------------------ placement ground and the game's own hitbox check
-- Raycast ground: same rule as the game's PlacementCore.is_valid_raycast_hit (ground / hill / terrain, first hit).
local T = workspace:WaitForChild("_terrain")
local rp = RaycastParams.new()
rp.FilterType = Enum.RaycastFilterType.Include
rp.FilterDescendantsInstances = { T }
local cells = {} -- ix * 100003 + iz -> { pos, cls = "G" | "H" } or false
local rays = {}
local blacklist = {} -- spot key -> { pos, all = blocked for every unit until then, [unit id] = for this unit } (os.clock)
local lastLayoutSeed, lastSeedCheck = nil, 0
local function refreshTerrain()
    local cur = workspace:FindFirstChild("_terrain")
    if cur and cur ~= T then
        T = cur
        rp.FilterDescendantsInstances = { T }
    end
end
local function currentLayoutSeed()
    local a = workspace:FindFirstChild("_arena")
    return a and a:GetAttribute("_layout_seed") or nil
end
local function clearTerrainCache()
    refreshTerrain()
    table.clear(cells)
    table.clear(rays)
    table.clear(blacklist)
    laneSig = nil
    StadiumPlay.clearCache()
end
local function syncLayoutSeed()
    lastSeedCheck = os.clock()
    local seed = currentLayoutSeed()
    if seed ~= lastLayoutSeed then
        lastLayoutSeed = seed
        clearTerrainCache()
    end
end
local function cell(ix, iz, y0)
    if os.clock() - lastSeedCheck > 0.25 then
        syncLayoutSeed()
    end
    local k = ix * 100003 + iz
    local c = cells[k]
    if c == nil then
        local r = workspace:Raycast(Vector3.new(ix * STEP, y0 + 80, iz * STEP), Vector3.new(0, -400, 0), rp)
        c = false
        if r and r.Instance.Name ~= "_donotplace" then
            local ground, hill = T:FindFirstChild("ground"), T:FindFirstChild("hill")
            if ground and r.Instance:IsDescendantOf(ground) then
                c = { pos = r.Position, cls = "G" }
            elseif hill and r.Instance:IsDescendantOf(hill) then
                c = { pos = r.Position, cls = "H" }
            end
        end
        cells[k] = c
    end
    return c
end

-- Best Spot: the center from which a unit reaches the most enemy path, minus the path enemies walk before it can hit them. Counted at its reach when placed and
-- at its planned level. Before the first hit only the path ahead of the enemies on the field counts (`front`: lane -> progress of the one furthest along).
-- The center may be on the path or beside it. need = studs the first unit must keep the toughest enemy in reach to kill it: every stud short of it costs ten, an escaped enemy is worse than a longer walk.
function AutoPlay.bestSpot(r0, r1, hill, front, need)
    local best, top, seen = nil, -math.huge, {}
    for _, from in lanes do
        for i = 1, #from.samples, 2 do
            local s = from.samples[i].p
            local cx, cz, n = math.floor(s.X / STEP / 2 + 0.5) * 2, math.floor(s.Z / STEP / 2 + 0.5) * 2, math.ceil(r0 / STEP / 2) * 2
            for ix = cx - n, cx + n, 2 do
                for iz = cz - n, cz + n, 2 do
                    local key = ix * 100003 + iz
                    local c = not seen[key] and cell(ix, iz, s.Y)
                    seen[key] = true
                    if c and (c.cls == "H") == hill then
                        local score, open = 0, false
                        for li, l in lanes do
                            local start = front[li] or 0
                            local in0, in1, walk0, walk1 = 0, 0, nil, nil
                            for _, q in l.samples do
                                local dx, dy, dz = q.p.X - c.pos.X, q.p.Y - c.pos.Y, q.p.Z - c.pos.Z
                                local d = dx * dx + dy * dy + dz * dz
                                if d <= r1 * r1 then
                                    in1 += 1
                                    walk1 = walk1 or q.prog
                                    if d <= r0 * r0 and q.prog >= start then
                                        in0 += 1
                                        walk0 = walk0 or q.prog - start
                                    end
                                end
                            end
                            score -= 10 * math.max((need or 0) - in0 * STEP, 0)
                            open = open or in0 > 0
                            score += (in0 + in1) * STEP - ((walk0 or 1) + (walk1 or 1)) * l.length
                        end
                        if open and score > top then
                            best, top = c.pos, score
                        end
                    end
                end
            end
        end
    end
    return best, top
end

-- Best Spot's second half: is every enemy on the field going to die in reach of what stands? guns = { pos, range, dps }, foes = { lane, i (route sample), health,
-- pace (studs/s) }. Each enemy is judged on its own, as if every unit hits it; MARGIN pays for shared targets. Returns the enemy that is short of the most damage,
-- with `missing`; nil = all die in time.
local MARGIN = 1.5
function AutoPlay.reach(pos, range, lane, i) -- studs of this lane from sample i to the base inside the range
    local n = 0
    for k = i, #lane.samples do
        local p = lane.samples[k].p
        if (p.X - pos.X) ^ 2 + (p.Z - pos.Z) ^ 2 <= range * range then
            n += 1
        end
    end
    return n * STEP
end
function AutoPlay.leak(foes, guns)
    local worst
    local left = {} -- gun -> lane -> sample -> studs in range from there to the base
    for _, g in guns do
        local per = {}
        for li, l in lanes do
            local t, n = {}, 0
            for k = #l.samples, 1, -1 do
                local p = l.samples[k].p
                if (p.X - g.pos.X) ^ 2 + (p.Z - g.pos.Z) ^ 2 <= g.range * g.range then
                    n += STEP
                end
                t[k] = n
            end
            per[li] = t
        end
        left[g] = per
    end
    for _, f in foes do
        local damage = 0
        for _, g in guns do
            damage += g.dps * left[g][f.lane][f.i] / f.pace
        end
        local missing = f.health * MARGIN - damage
        if missing > 0 and (not worst or missing > worst.missing) then
            f.missing = missing
            worst = f
        end
    end
    return worst
end

-- Same as cell() for any point (not only the grid), used for spots next to a standing unit.
local function ray(x, z, y0)
    if os.clock() - lastSeedCheck > 0.25 then
        syncLayoutSeed()
    end
    local k = math.floor(x * 4 + 0.5) * 1000003 + math.floor(z * 4 + 0.5)
    local c = rays[k]
    if c == nil then
        local r = workspace:Raycast(Vector3.new(x, y0 + 80, z), Vector3.new(0, -400, 0), rp)
        c = false
        if r and r.Instance.Name ~= "_donotplace" then
            local ground, hill = T:FindFirstChild("ground"), T:FindFirstChild("hill")
            if ground and r.Instance:IsDescendantOf(ground) then
                c = { pos = r.Position, cls = "G", key = k }
            elseif hill and r.Instance:IsDescendantOf(hill) then
                c = { pos = r.Position, cls = "H", key = k }
            end
        end
        rays[k] = c
    end
    return c
end

-- The game's placement preview asks the unit's hitbox cylinder what it touches (other player hitboxes, _road, _bounds).
-- We ask the same question with a ghost cylinder; _bounds lives in ReplicatedStorage, so a client-only copy sits in workspace.
local ghost, ovp, ovpB
-- Packed mode: Place Anywhere is on, so road and unit overlap are fine; the server only refuses a unit of the same type closer than ~0.75 studs.
-- Measured 2026-10-26: default-size units (hitbox radius 1.87) were accepted at 1.0, but a Speedwagon (override radius 3) refused anything
-- within 2.0 and accepted 2.18: larger hitboxes need ~0.75 x radius (shortcut: fits two data points; Bulma, radius 5, is a guess).
local PACK = 1.0
local function gapFor(a, b)
    local R = math.max(a, b)
    return R > 2 and 0.75 * R + 0.05 or PACK
end
local function packed()
    return cfg.pack and (Core.config.advanced or {}).placeanywhere ~= false
end -- same switch as src/gameplay.lua
-- Curse of Repulsion (dungeon): no unit within 9 studs of another, whatever its size (DungeonCurseCore.UNIT_SPACE; Place Anywhere does not lift it).
-- Units more than 3 studs higher or lower do not count for it (SAME_HEIGHT).
local REPULSION, HEIGHT = 9.1, 3.05
local function apart()
    local run = (Game.loader().LevelData or {})._dungeon_run
    return run ~= nil and run.curses ~= nil and run.curses._curse_repulsion == true
end
-- Smallest distance between two units with these hitbox radii; dy = the difference in height of the ground under them.
local function spacing(a, b, dy)
    local gap = packed() and gapFor(a, b) or a + b
    return apart() and math.abs(dy or 0) <= HEIGHT and math.max(gap, REPULSION) or gap
end
local function setupGhost()
    local folder = Instance.new("Folder")
    folder.Name = "ZenoGhost"
    local bounds = game.ReplicatedStorage:FindFirstChild("_bounds")
    local copy
    if bounds then
        copy = bounds:Clone()
        for _, d in copy:GetDescendants() do
            if d:IsA("BasePart") then
                d.Anchored, d.CanCollide, d.CanTouch, d.CanQuery, d.Transparency = true, false, false, true, 1
            end
        end
        copy.Parent = folder
    end
    ghost = Instance.new("Part")
    ghost.Shape, ghost.Anchored, ghost.CanCollide, ghost.CanTouch, ghost.CanQuery, ghost.Transparency =
        Enum.PartType.Cylinder, true, false, false, false, 1
    ghost.Parent = folder
    folder.Parent = workspace
    table.insert(Hub.connections, {
        Disconnect = function()
            folder:Destroy()
        end,
    })
    ovp = OverlapParams.new()
    ovp.FilterType = Enum.RaycastFilterType.Include
    local list = { workspace:FindFirstChild("_road"), workspace:FindFirstChild("_UNITS"), copy }
    for i = #list, 1, -1 do
        if not list[i] then
            table.remove(list, i)
        end
    end
    ovp.FilterDescendantsInstances = list
    ovp.MaxParts = 50
    if copy then -- bounds only (trees, walls: whether the server accepts them is unverified, so packed mode still avoids them)
        ovpB = OverlapParams.new()
        ovpB.FilterType = Enum.RaycastFilterType.Include
        ovpB.FilterDescendantsInstances = { copy }
        ovpB.MaxParts = 5
    end
end
local function touches(pos, r, boundsOnly)
    if boundsOnly and not ovpB then
        return
    end
    ghost.Size = Vector3.new(2.66, r * 2, r * 2)
    ghost.CFrame = CFrame.new(pos + Vector3.new(0, 1.33, 0)) * CFrame.Angles(0, 0, math.pi / 2)
    local units = workspace:FindFirstChild("_UNITS")
    for _, part in workspace:GetPartsInPart(ghost, boundsOnly and ovpB or ovp) do
        if not (units and part:IsDescendantOf(units)) then
            return part
        end -- _road or _bounds
        if part.Name == "_hitbox" and part.Parent and CS:HasTag(part.Parent, "player_units") then
            return part
        end -- another player's unit
    end
end

-- Other players' damage units (Summer autopilot in a party / matchmaking, user 2026-11-03): how many stand, and the median of where they stand as a
-- fraction of the longest lane (0 = enemy spawn, 1 = base: the same scale as Distance Percentage). Farms, buffers and units without damage do not count.
-- shortcut: an owner's summons (Elyssia's eels, scouts) are counted too when their id has damage; the median hardly moves, the count can run ahead.
-- UNVERIFIED live: read from the same `_stats.player` / `_stats.id` fields as myUnits, not yet run against a real teammate's units.
local mates = { at = -1 } -- the last count, kept for a second: the wave and distance of every slot ask for it several times a tick
function AutoPlay.teammates()
    if os.clock() - mates.at < 1 then
        return mates.n, mates.med
    end
    local lane
    for _, l in lanes do
        if not lane or l.length > lane.length then
            lane = l
        end
    end
    local folder = workspace:FindFirstChild("_UNITS")
    if not (lane and folder) then
        return 0, nil
    end
    local fracs = {}
    for _, u in folder:GetChildren() do
        local s = u:FindFirstChild("_stats")
        local owner = s and s:FindFirstChild("player")
        local id = s and s:FindFirstChild("id")
        local def = id and defs[id.Value]
        if
            owner
            and owner.Value
            and owner.Value ~= LP
            and def
            and (def.damage or 0) > 0
            and not isFarm(def)
            and not def._show_as_buff_unit
        then
            local p, best, prog = u:GetPivot().Position, math.huge, nil
            for _, smp in lane.samples do
                local d = (smp.p.X - p.X) ^ 2 + (smp.p.Z - p.Z) ^ 2
                if d < best then
                    best, prog = d, smp.prog
                end
            end
            if prog then
                table.insert(fracs, prog)
            end
        end
    end
    table.sort(fracs)
    mates = { at = os.clock(), n = #fracs, med = fracs[math.ceil(#fracs / 2)] }
    return mates.n, mates.med
end

------------------------------------------------------------------ units and planning
local function myUnits()
    local out = {}
    local folder = workspace:FindFirstChild("_UNITS")
    for _, u in folder and folder:GetChildren() or {} do
        local s = u:FindFirstChild("_stats")
        if s and s:FindFirstChild("player") and s.player.Value == LP and s:FindFirstChild("uuid") then
            table.insert(out, u)
        end
    end
    return out
end
-- Summons (Elyssia's eels, Erwin's scouts) carry the owner's uuid but another id: copies match both.
local function isCopy(u, h)
    return u._stats.uuid.Value == h.uuid and u._stats.id.Value == h.id
end
local function slotOf(hb, u)
    for slot, h in hb do
        if isCopy(u, h) then
            return slot
        end
    end
end

local recent = {} -- { pos, r, t } placed a moment ago, maybe not in _UNITS yet
local hb -- hotbar, set when the loop starts

-- Follow Teammates' Placement, for every stage got through matchmaking (user, 2026-11-22; the Summer Hunt had its own since 2026-11-03): the farms go down at
-- once, the other units wait until cfg.follow.units damage units of the other players stand (or wave cfg.follow.wave), then stand where the others' damage
-- units are (median distance along the lane). A match counts as matchmade when Joiner.matchmake ran in the lobby just before (Core.config.joiner.mmAt,
-- cleared on every lobby load and pad join); a party never waits (friends running this script would wait for each other). The Summer autopilot keeps its
-- own copy of this rule (its settings do not pass through here: its pilot table is the cfg).
do
    local base = cfg
    local Players = game:GetService("Players")
    local function following()
        local j = Core.config.joiner
        return base.follow
            and base.follow.enable
            and j
            and j.mmAt
            and os.time() - j.mmAt < 7200
            and #Players:GetPlayers() > 1
            and not (Hub.Party and Hub.Party.size and Hub.Party.size() >= 2)
    end
    cfg = setmetatable({}, {
        __index = function(_, k)
            if k == "wave" then
                return setmetatable({}, {
                    __index = function(_, slot)
                        local own = base.wave[slot]
                        local h = hb and hb[slot]
                        if not following() or not h or isFarm(h.def) then
                            return own
                        end
                        local ok, n = pcall(AutoPlay.teammates)
                        if ok and n >= base.follow.units then
                            return own
                        end
                        return workspace._wave_num.Value >= base.follow.wave and own or math.huge
                    end,
                    __newindex = function(_, slot, v)
                        base.wave[slot] = v
                    end,
                })
            elseif k == "distance" then
                if following() then
                    local ok, n, med = pcall(AutoPlay.teammates)
                    if ok and n > 0 and med then
                        return med * 100
                    end
                end
                return base.distance
            end
            return base[k]
        end,
        __newindex = function(_, k, v)
            base[k] = v
        end,
    })
end

-- Auto Fuse (docs/features/summer-update.md, verified 2026-11-01): Carrot and Vego get their fusion ability at upgrade 7 of 8, and
-- the cast on either one returns true only when both are ready; it goes to the better unit first (stat potentials, level, relic).
-- Auto Fuse only casts (user, 2026-12-07): upgrading Carrot, Vego and Vegito (not on the hotbar) is upgradeList's job, by the normal limits.
local FUSE_CARROT, FUSE_VEGO = "goku_ssj3_evolved", "vegeta_majin_evolved"
-- Only Fuse on Maps Without Soar Enemies: once an enemy in the match shows a "soar" attribute or tag the fusion is off for the rest of the round.
-- UNVERIFIED live: the client dump has no field that names a Soaring enemy, so this scans every attribute and tag name for "soar" (check: print them on a Sky Portal enemy).
local soarSeen = false
local function scanSoar()
    if soarSeen or not cfg.fuse_nosoar then
        return
    end
    for _, e in CS:GetTagged("pve_units") do
        for k, v in e:GetAttributes() do
            if v and v ~= 0 and tostring(k):lower():find("soar") then
                soarSeen = true
                Core.log("autoplay: soaring enemy seen, fusion off this round")
                return
            end
        end
        for _, t in CS:GetTags(e) do
            if t:lower():find("soar") then
                soarSeen = true
                Core.log("autoplay: soaring enemy seen, fusion off this round")
                return
            end
        end
    end
end
local function fuseOn()
    if not (cfg.fuse and hb) or (cfg.fuse_nosoar and soarSeen) then
        return false
    end
    local c, v
    for _, h in hb do
        if h.id == FUSE_CARROT then
            c = true
        elseif h.id == FUSE_VEGO then
            v = true
        end
    end
    return c and v
end
-- shortcut: the game's own rule for whose stats Vegito keeps is unknown; this ranks potentials x2 + range + speed + level + relic. Check it when it is known.
local function fuseScore(u)
    local ok, col = pcall(function()
        return Game.loader().load_client_service(script, "GUIService").session.collection.collection_profile_data
    end)
    local o = ok and col.owned_units[u._stats.uuid.Value]
    if not o then
        return 0
    end
    local ts = o.trait_stats or {}
    return (ts.potency_stat or 1) * 2 + (ts.range_stat or 1) + (ts.speed_stat or 1) + (o.xp or 0) / 4.4e6 + (o._equipped_relic and 0.3 or 0)
end
local lastFuse = 0
local function tryFuse(units)
    if not fuseOn() or os.clock() - lastFuse < 3 then
        return
    end
    local ready, has = {}, {}
    for _, u in units do
        local id = u._stats.id.Value
        local aa = u._stats:FindFirstChild("active_attack")
        if (id == FUSE_CARROT or id == FUSE_VEGO) and aa and tostring(aa.Value):find("fusion") then
            table.insert(ready, u)
            has[id] = true
        end
    end
    if not (has[FUSE_CARROT] and has[FUSE_VEGO]) then
        return
    end
    lastFuse = os.clock()
    -- Fuse On: Carrot or Vego casts the fusion itself (the cast on one returns true only when both are ready); Better One tries the stronger unit first.
    local only = cfg.fuse_on == "Carrot" and FUSE_CARROT or cfg.fuse_on == "Vego" and FUSE_VEGO or nil
    table.sort(ready, function(a, b)
        return fuseScore(a) > fuseScore(b)
    end)
    for _, u in ready do
        if only and u._stats.id.Value ~= only then
            continue
        end
        local ok, res = pcall(Game.invoke, "use_active_attack", u)
        Core.log(("autoplay fuse cast on %s -> %s (score %.2f)"):format(u._stats.id.Value, tostring(ok and res), fuseScore(u)))
        if ok and res then
            return
        end
    end
end

-- Griffin (Ascension) with his Smart toggle on (docs/features/auto-griffin.md): his sacrifice takes everything in his range, so he gets a spot just past the
-- team; the equipped buff unit goes inside his range on the team's side, everyone else stays out of it. The upgrades to 100k yen are the Sacrifice rule's
-- (src/abilities.lua). Takedown Farm has its own rule and the Stadium its own arena: not used there.
-- The buff chain needs 4 copies: those go down with the team, inside his range too, and the extra ones only when it is time to reach 100k (user, 2026-12-26).
local Sac = { ID = "femto_egg", CHAIN = 4, IN = 2, OUT = 3, TEAM = 8 } -- studs: margin inside his range, outside it, and the room the team gets around the origin
function Sac.on() -- his rule runs and this Auto Play places him
    return not stad()
        and not (Hub.Takedown and Hub.Takedown.piloting and Hub.Takedown.piloting())
        and Hub.Abilities ~= nil
        and Hub.Abilities.smart ~= nil
        and Hub.Abilities.smart(Sac.ID)
end
function Sac.plan(bar) -- { g, b, need } = his slot, the buff unit's slot, copies needed for 100k yen; nil = nothing to sacrifice (any more)
    Sac.short = false
    if not Sac.on() then
        return nil
    end
    local g, b, idol
    for slot = 1, 6 do
        local h = bar[slot]
        if h and cfg.limit[slot] ~= -1 then
            if h.id == Sac.ID then
                g = slot
            elseif not b and Hub.Abilities.SAC_IDS[h.id] then
                b = slot
            elseif tostring(h.id):find("^hoshino") then
                idol = true
            end
        end
    end
    if not (g and b) or Hub.Abilities.ascended() then
        return nil
    end
    local cap = placementCap(bar[b])
    local mul = idol and 0.8 or 1 -- Idol: upgrades 20% off count as less spent; a copy that stands knows the real factor
    for _, u in myUnits() do
        if u._stats.id.Value == bar[b].id then
            mul = Game.upgradeScale(u) / math.max(Game.spawnScale(), 0.01)
            break
        end
    end
    local levels = Hub.Abilities.spread(bar[b].def, Game.spawnScale(), cap, mul)
    Sac.short = not levels -- prices so low that every copy maxed stays under 100k: he is not placed
    if not levels then
        return nil
    end
    return { g = g, b = b, need = Hub.Abilities.sacNeed or #levels }
end
local function slotCap(slot, h, plan, push) -- push = the extra copies are due
    local lim, cap = cfg.limit[slot], placementCap(h)
    if h.id == Sac.ID and Sac.on() then
        return (Hub.Abilities.ascended() or Sac.short) and 0 or 1
    end -- one is enough: his buff does not stack
    if Sac.on() and lim == 0 and Hub.Abilities.SAC_IDS[h.id] then
        for _, o in hb do
            if o.id == Sac.ID then
                lim = Sac.CHAIN
            end
        end
    end
    if push and plan and slot == plan.b and lim > 0 then
        lim = math.max(lim, plan.need)
    end
    return lim > 0 and math.min(lim, cap) or cap
end

-- What rank() needs to know about a unit standing or planned.
local function entry(slot, h, pos, r, hill)
    return {
        pos = pos,
        r = r,
        range = plannedRange(slot, h),
        attacks = not isFarm(h.def),
        buffer = roleOf(h.def) == "buffer",
        id = h.id,
        buffs = buffKind(h),
        kind = h.def._base_damage_type or "physical",
        power = plannedPower(slot, h),
        hybrid = h.def.hybrid_placement,
        hill = hill,
    }
end
-- Where a unit was placed. Its model runs about while it attacks (Vego, Snow Reaper), the server measures from here.
local function homeOf(u)
    local goal = u._stats:FindFirstChild("formation_goal")
    return goal and goal.Value and goal.Value.Position or u:GetPivot().Position
end
local ROOT = 1.296 -- a unit's root above the ground it stands on (the game's own number)
local function placedList(units, virtual)
    local out = {}
    local fuse, vegoSlot = fuseOn(), nil
    for slot, h in hb do
        vegoSlot = h.id == FUSE_VEGO and slot or vegoSlot
    end
    for _, u in units do
        local slot = slotOf(hb, u) or u._stats.id.Value == "vegito" and vegoSlot
        local h = slot and hb[slot]
        if h then
            local hbx = u:FindFirstChild("_hitbox")
            local pos = homeOf(u)
            local e = entry(slot, h, pos, hbx and hbx.Size.Y / 2 or hitR(h.def), u:GetAttribute("_ap_hill"))
            e.floor = pos.Y - ROOT
            if fuse and h.id == FUSE_VEGO then -- Vegito appears on Vego's spot (seen live 2026-12-31): the buffers belong around him, not Carrot
                e.power *= 10
            end
            table.insert(out, e)
        end
    end
    for _, v in virtual or {} do
        table.insert(out, v)
    end
    return out
end

-- Square spiral order of the cell offsets around the origin: 0 = the origin cell, then right, down, left, up with growing sides.
local SPIRAL = {}
do
    local x, z, i, len, d = 0, 0, 0, 1, 1
    local dirs = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }
    while len <= 100 do
        for _ = 1, 2 do
            for _ = 1, len do
                SPIRAL[x * 1000 + z] = i
                i += 1
                x += dirs[d][1]
                z += dirs[d][2]
            end
            d = d % 4 + 1
        end
        len += 1
    end
end

-- Bind Stadium-specific arena geometry, hills, entries, center, and arenaMove (src/stadium_play.lua).
StadiumPlay.bind({
    STEP = STEP,
    FUSE_CARROT = FUSE_CARROT,
    FUSE_VEGO = FUSE_VEGO,
    defs = defs,
    stad = stad,
    getHotbar = function()
        return hb
    end,
    buffKind = buffKind,
    covers = covers,
    myUnits = myUnits,
    slotOf = slotOf,
    isFarm = isFarm,
    roleOf = roleOf,
    hitR = hitR,
    plannedRange = plannedRange,
    placementCap = placementCap,
    placeOrd = placeOrd,
    fuseOn = fuseOn,
    buildLane = buildLane,
    cell = cell,
    getTerrain = function()
        refreshTerrain()
        return T, rp
    end,
    syncLayout = syncLayoutSeed,
})
AutoPlay.forceHill = StadiumPlay.forceHill
AutoPlay.entryPaths = StadiumPlay.entryPaths
AutoPlay.entryAnchors = StadiumPlay.entryAnchors
AutoPlay.arenaMove = StadiumPlay.arenaMove

-- Reach between units (user, 2026-12-23), added on top of the "nearest to the origin" scores (at most about 1e5):
-- Carrot and Vego inside each other's range (1e9); a buffer inside the range of the buffers of its own damage type (1e9, the chain needs it), then
-- the most damage it buffs (1e8 x share of the damage per second, so the stronger unit wins when not all fit); a damage unit inside the range of
-- the buffers for its damage type (1e6: below the hill bonus). A score, not a filter: when the best spot is refused the next best is tried.
-- Tested by tools/autoplay-sim/reach_test.luau.
local MATE = { goku_ssj3_evolved = "vegeta_majin_evolved", vegeta_majin_evolved = "goku_ssj3_evolved" }
local function scoreReach(out, me, placed)
    local mate, chain, targets, buffers, total = nil, {}, {}, {}, 0
    for _, pl in placed do
        if pl.id == MATE[me.id] then
            mate = pl
        end
        if me.buffs and me.buffs ~= "any" and me.buffs ~= "none" and pl.buffs == me.buffs then
            table.insert(chain, pl)
        elseif covers(me.buffs, pl.kind) and pl.power > 0 then
            table.insert(targets, pl)
            total += pl.power
        elseif not me.buffs and covers(pl.buffs, me.kind) then
            table.insert(buffers, pl)
        end
    end
    local function flatDist(a, b)
        return math.sqrt((a.X - b.X) ^ 2 + (a.Z - b.Z) ^ 2)
    end
    local first = apart() and 1e10 or 1e8 -- 9 studs between all units: reaching the damage unit counts more than reaching each other
    for _, c in out do
        if mate then -- 3D: Carrot stands on a hill, and height may count
            local d = math.sqrt(flatDist(c.pos, mate.pos) ^ 2 + (c.pos.Y - mate.pos.Y) ^ 2)
            c.score += d <= math.min(me.range, mate.range) * 0.95 and 1e9 or -d * 1e6
        end
        local n, power, near = 0, 0, 0
        for _, b in chain do
            if flatDist(c.pos, b.pos) <= math.min(me.range, b.range) * 0.95 then
                n += 1
            end
        end
        for _, t in targets do
            if flatDist(c.pos, t.pos) <= me.range * 0.95 then
                power += t.power
            end
        end
        for _, b in buffers do
            if flatDist(c.pos, b.pos) <= b.range * 0.95 then
                near += 1
            end
        end
        c.score += (#chain > 0 and 1e9 * n / #chain or 0) + (total > 0 and first * power / total or 0) + (#buffers > 0 and 1e6 * near / #buffers or 0)
    end
end

-- Candidate spots for a slot, nearest first. `center` is the origin: the path point at Distance.
-- Captain (Usopp) does not attack: he drops plants on the path inside his range (10 studs at every level, measured with height: n_789d5640fcd0 is_unit_in_range).
-- His spots: every place with at least 4 studs of path in reach, the one furthest back first (user, 2027-01-01), a hill before ground that is about as far back.
-- Room 272: 9 studs up and 8 aside of the road he dealt 0.
local TRAPPERS = { usopp_ts = true, usopp_ts_evolved = true }
local ROAD_UP = 1.25 -- the lane parts lie this far under the road (read live)
local function trapSpots(range)
    local reach = range * 0.95
    local n, by, out = math.ceil(reach / STEP), {}, {}
    for li, l in lanes do
        for _, s in l.samples do
            local cx, cz = math.floor(s.p.X / STEP + 0.5), math.floor(s.p.Z / STEP + 0.5)
            for ix = cx - n, cx + n do
                for iz = cz - n, cz + n do
                    local cl = (ix + iz) % 2 == 0 and cell(ix, iz, s.p.Y)
                    if cl then
                        local dx, dy, dz = cl.pos.X - s.p.X, cl.pos.Y - s.p.Y - ROAD_UP, cl.pos.Z - s.p.Z
                        if dx * dx + dy * dy + dz * dz <= reach * reach then
                            local key = ix * 100003 + iz
                            local e = by[key] or { pos = cl.pos, cls = cl.cls, key = key, near = 0, prog = {} }
                            by[key] = e
                            e.near += STEP
                            e.prog[li] = s.prog -- the samples run to the base: the last one is the furthest back
                        end
                    end
                end
            end
        end
    end
    for _, e in by do
        if e.near >= 4 then
            e.score = e.cls == "H" and 0.1 or 0
            for _, p in e.prog do -- a spot at two lanes counts for both
                e.score += p
            end
            table.insert(out, e)
        end
    end
    table.sort(out, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        if a.near ~= b.near then
            return a.near > b.near
        end
        return a.key < b.key
    end)
    return out
end
-- Ground units may stand on ground within Ground Percentage of their range from it, hill units (and units that use either) on
-- hills within Hill Percentage; `boost` widens both radii when nothing in the pass before passed the hitbox check. Candidates are
-- ordered by the square spiral around the origin (the origin cell first), the same origin for every unit, so the first free cell
-- in spiral order wins and the units grow outward in a packed square.
local CLEAR = 19 -- just inside a Commander's range (21)
local function rank(slot, h, placed, center, boost, picked)
    syncLayoutSeed()
    local def = h.def
    local R0 = plannedRange(slot, h)
    if stad() then
        local hills = StadiumPlay.rankHills(h, R0, placed)
        if hills then
            return hills
        end
    end
    if TRAPPERS[h.id] and not picked and not stad() then
        local spots = trapSpots(R0)
        if #spots > 0 then
            return spots
        end
    end
    local buffs = buffKind(h)
    local support = roleOf(def) == "farm" or buffs == "none"
    if support then -- money units and Idol do not attack: use the longest range in the lineup so they stand with the others
        R0 = 0
        for sl, hh in hb do
            if not isFarm(hh.def) then
                R0 = math.max(R0, plannedRange(sl, hh))
            end
        end
        if R0 == 0 then
            R0 = 20
        end
    end
    local cap = R0 * 1.5 + 10
    local function radius(pct)
        return math.min(math.max(pct / 100 * R0, 8) * (boost or 1), cap)
    end
    local gR, hR = radius(cfg.ground), radius(cfg.hill)
    -- The Stadium has no Soaring enemies: a hybrid unit that attacks is a ground unit there (user, 2027-01-01); a buffer may still use a hill to reach more units.
    local hillOk = def.hill_unit or def.hybrid_placement and (not stad() or buffs ~= nil)
    -- A buffer, Carrot and Vego look further out: their spot depends on where the others stand, not only on the origin.
    if not picked and not support and (BUFFS[h.id] or stad() and buffs or not stad() and MATE[h.id]) then
        gR, hR = cap, cap
    end
    -- Curse of Repulsion: the room around the main damage unit belongs to the buffers; money units go outside, a support keeps CLEAR studs away.
    local outside = apart() and not picked and not stad()
    local aside = outside and Hub.Dungeon ~= nil and Hub.Dungeon.isSupport ~= nil and Hub.Dungeon.isSupport(h.id)
    if outside and (support or aside) then
        gR, hR = cap, cap
    end
    local cx, cz = math.floor(center.X / STEP + 0.5), math.floor(center.Z / STEP + 0.5)
    local n = math.ceil(math.max(gR, hR) / STEP)
    local out = {}
    for ix = cx - n, cx + n do
        for iz = cz - n, cz + n do
            local dx, dz = (ix - cx) * STEP, (iz - cz) * STEP
            local d = math.sqrt(dx * dx + dz * dz)
            local cl = d <= math.max(gR, hR) and cell(ix, iz, center.Y)
            if cl then
                local ok
                if cl.cls == "H" then
                    ok = hillOk and d <= hR
                else
                    ok = not def.hill_unit and d <= gR
                end
                if ok then
                    table.insert(
                        out,
                        { pos = cl.pos, score = -(SPIRAL[(ix - cx) * 1000 + (iz - cz)] or 1e6), cls = cl.cls, key = ix * 100003 + iz }
                    )
                end
            end
        end
    end
    -- Touching spots come first: the origin itself, then the four sides (and corners, a little later) of every unit standing,
    -- at exactly hitbox + hitbox + gap, the ones closest to the origin (square distance) first. The grid cells above are the fallback.
    local r0, seen = hitR(def), {}
    local isBuf = roleOf(def) == "buffer"
    local function touching(x, z, bonus, lift)
        local ex, ez = x - center.X, z - center.Z
        local d = math.sqrt(ex * ex + ez * ez)
        if d > math.max(gR, hR) then
            return
        end
        local cl = ray(x, z, center.Y)
        if not cl or seen[cl.key] then
            return
        end
        seen[cl.key] = true
        local ok
        if cl.cls == "H" then
            ok = hillOk and d <= hR
        else
            ok = not def.hill_unit and d <= gR
        end
        if ok then
            table.insert(
                out,
                {
                    pos = cl.pos,
                    score = 1e5 - (math.max(math.abs(ex), math.abs(ez)) + 0.3 * d) - bonus + (lift or 0),
                    cls = cl.cls,
                    key = cl.key,
                }
            )
        end
    end
    touching(center.X, center.Z, 0)
    local DIRS = {
        { 1, 0, 0 },
        { -1, 0, 0 },
        { 0, 1, 0 },
        { 0, -1, 0 },
        { 0.7071, 0.7071, 4 },
        { -0.7071, 0.7071, 4 },
        { 0.7071, -0.7071, 4 },
        { -0.7071, -0.7071, 4 },
    }
    -- Copies of the same unit stand against each other first (all Leafas together, all Erwins together), then a buffer against buffers.
    local function rankOf(pl)
        return pl.id == h.id and 1 or ((isBuf and pl.buffer) and 2 or 3)
    end
    for pass = 1, 3 do
        for _, pl in placed do
            if rankOf(pl) == pass then
                local dist = spacing(pl.r, r0) + (packed() and 0 or 0.1)
                local lift = stad() and 0 or (pass == 1 and 2000 or (pass == 2 and 1000 or 0)) -- Stadium: copies are spread over the entries, not stacked
                for _, dir in DIRS do
                    touching(pl.pos.X + dir[1] * dist, pl.pos.Z + dir[2] * dist, dir[3], lift)
                end
            end
        end
    end
    -- Soaring enemies only take damage from units standing on a hill (game text, and `_on_hill` in its targeting code): a hybrid unit that attacks takes a hill
    -- spot whenever one is a candidate (ground spots stay as the fallback, and a hill outranks standing in a buffer's range).
    local hillFirst = not picked
        and cfg.hybrid_hill
        and def.hybrid_placement
        and not def.hill_unit
        and roleOf(def) ~= "buffer"
        and roleOf(def) ~= "farm"
    local hasCopy = false
    for _, pl in placed do
        if pl.id == h.id then
            hasCopy = true
        end
    end
    if picked or support then -- a picked spot is the user's choice; money units and Idol have no reach to care about
    elseif stad() and isBuf then
        StadiumPlay.scoreBuffers(out, R0, placed, buffs)
    elseif not (stad() and (hasCopy or StadiumPlay.isFuseVego(h))) then -- Stadium copies are spread over the entries, its Vego has his own rule
        scoreReach(out, { id = h.id, buffs = buffs, kind = def._base_damage_type or "physical", range = R0 }, placed)
    end
    -- Money units and Idol do not need the path: they leave the middle to the units that attack (Bulma alone blocks 3.8 studs around her).
    if packed() and not stad() and not picked and support then
        local keep = spacing(r0, 1.87) + 5
        for _, c in out do
            if (Vector3.new(c.pos.X - center.X, 0, c.pos.Z - center.Z)).Magnitude < keep then
                c.score -= 1e6
            end
        end
    end
    if outside and (support or aside) then
        local main
        for _, pl in placed do
            if pl.attacks and not pl.buffer and (not main or pl.power > main.power) then
                main = pl
            end
        end
        local o = main and main.pos or center
        for _, c in out do
            local d = (Vector3.new(c.pos.X - o.X, 0, c.pos.Z - o.Z)).Magnitude
            if aside then
                c.score = d < CLEAR and d * 1e3 - 1e9 or -d
            else
                c.score = math.min(d, CLEAR + 12) * 1e3 - d
            end
        end
    elseif hillFirst then
        for _, c in out do
            if c.cls == "H" then
                c.score += 1e7
            end
        end
    end
    local zone = not picked and Sac.zone(placed)
    if zone then
        for _, c in out do
            local d = (Vector3.new(c.pos.X, 0, c.pos.Z) - Vector3.new(zone.pos.X, 0, zone.pos.Z)).Magnitude
            if h.id == Sac.ID then
                c.score = -d
            elseif Hub.Abilities.SAC_IDS[h.id] then
                if (c.pos - zone.pos).Magnitude > zone.r - Sac.IN then
                    c.score -= 1e12
                end
            elseif d < zone.r + Sac.OUT then
                c.score -= 1e12
            end
        end
    end
    if stad() then
        StadiumPlay.scorePlacement(out, h, center)
    end
    table.sort(out, function(a, b)
        return a.score > b.score
    end)
    return out
end

-- Ghost check (road, bounds) plus hitbox spacing to every unit standing, planned or just placed: unit hitboxes are not
-- reachable by the ghost query (the server refused such spots), so spacing is measured by distance.
local function blocked(c, id)
    local b = blacklist[c.key]
    return b ~= nil and math.max(b.all, b[id] or 0) > os.clock()
end
-- told = the server said the spot is bad: this unit does not ask again this round (the retry wait reaches 120 s too, so a shorter block tried the same few spots
-- all match). Another unit may still fit there. In the Stadium the ground changes during a run: 10 minutes.
local function block(c, id, told)
    local b = blacklist[c.key] or { pos = c.pos }
    b.all = os.clock() + 120
    if told then
        b[id] = stad() and os.clock() + 600 or math.huge
    end
    blacklist[c.key] = b
end
-- One of our units was sold, fused or moved: the blocked spots around it can be asked for again. Summons walk about and do not count.
local FREED = 8 -- studs: the two widest hitboxes side by side
local stood = {} -- unit -> where it stood at the last look
local function freeSpots(units)
    local now = {}
    for _, u in units do
        local id = u._stats.id.Value
        if slotOf(hb, u) or id == "vegito" or id:find("^arena_") then
            now[u] = homeOf(u)
        end
    end
    for u, p in stood do
        if not now[u] or (now[u] - p).Magnitude > 1 then
            for key, b in blacklist do
                if (b.pos - p).Magnitude <= FREED then
                    blacklist[key] = nil
                end
            end
        end
    end
    stood = now
end
local function spotFree(c, h, virtual)
    if blocked(c, h.id) then
        return false
    end
    local r = hitR(h.def)
    if stad() and StadiumPlay.arenaBlocked(c.pos, r, c.cls == "H") then
        return false
    end
    local pk = packed()
    if touches(c.pos, r, pk) then
        return false
    end
    for _, v in virtual or {} do
        if (Vector3.new(v.pos.X, 0, v.pos.Z) - Vector3.new(c.pos.X, 0, c.pos.Z)).Magnitude < spacing(r, v.r, c.pos.Y - (v.floor or v.pos.Y)) then
            return false
        end
    end
    for i = #recent, 1, -1 do
        if os.clock() - recent[i].t > 3 then
            table.remove(recent, i)
        elseif
            (Vector3.new(recent[i].pos.X, 0, recent[i].pos.Z) - Vector3.new(c.pos.X, 0, c.pos.Z)).Magnitude
            < spacing(r, recent[i].r, c.pos.Y - recent[i].pos.Y)
        then
            return false
        end
    end
    return true
end

-- The unit's Map Picker spot (one per unit and map): its copies pack around it. Y is saved as 0, so the ground height comes from the route point nearest to it.
local function pickedSpot(h)
    local l = cfg.use_learned and cfg.learned[mapKey()]
    local p = l and l[tostring(h.id)] and l[tostring(h.id)][1]
    if not p then
        return nil
    end
    local y0, near = p[2], math.huge
    if y0 == 0 then
        for _, ln in lanes do
            for i = 1, #ln.samples, 4 do
                local q = ln.samples[i].p
                local d = (q.X - p[1]) ^ 2 + (q.Z - p[3]) ^ 2
                if d < near then
                    near, y0 = d, q.Y
                end
            end
        end
    end
    syncLayoutSeed()
    local g = cell(math.floor(p[1] / STEP + 0.5), math.floor(p[3] / STEP + 0.5), y0)
    return g and Vector3.new(p[1], g.pos.Y, p[3]) or nil -- no ground there: the spot is skipped
end

-- His spot for this round: { pos, r }. Standing = where he is; before that the free cell next to the buff units that stand, else just past the team's room with
-- ground for the buff units between him and the team; always away from every other unit.
function Sac.zone(placed)
    local plan = hb and Sac.plan(hb)
    if not plan then
        return nil
    end
    for _, u in myUnits() do
        if u._stats.id.Value == Sac.ID then
            return { pos = u:GetPivot().Position, r = u._stats.range.Value }
        end
    end
    if Sac.spot then
        return Sac.spot
    end
    local h = hb[plan.g]
    local r = plannedRange(plan.g, h)
    local own = pickedSpot(h)
    if own then
        Sac.spot = { pos = own, r = r }
        return Sac.spot
    end
    local o = auraPoint() or AutoPlay.center() or pathPoint(cfg.distance / 100)
    if not o then
        return nil
    end
    local others, bufs = {}, {}
    for _, pl in placed do
        table.insert(Hub.Abilities.SAC_IDS[pl.id] and bufs or others, pl.pos)
    end
    for slot, hh in hb do -- Map Picker spots are the player's choice: he keeps away from them
        local p = slot ~= plan.g and not Hub.Abilities.SAC_IDS[hh.id] and cfg.limit[slot] ~= -1 and pickedSpot(hh)
        if p then
            table.insert(others, p)
        end
    end
    local function flat(a, b)
        return math.sqrt((a.X - b.X) ^ 2 + (a.Z - b.Z) ^ 2)
    end
    local list, want = {}, r + Sac.OUT + Sac.TEAM
    -- Buff units already stand (his turn came later, or the player placed them): the cell that has the most of them in range and nobody else, 1 stud to spare.
    if #bufs > 0 then
        local m = Vector3.new(0, 0, 0)
        for _, p in bufs do
            m += p / #bufs
        end
        local k, bx, bz = math.ceil(r / STEP), math.floor(m.X / STEP + 0.5), math.floor(m.Z / STEP + 0.5)
        for ix = bx - k, bx + k do
            for iz = bz - k, bz + k do
                local cl = cell(ix, iz, m.Y)
                if cl and cl.cls ~= "H" then
                    local inside, alone, gap = 0, true, math.huge
                    for _, p in others do
                        gap = math.min(gap, flat(p, cl.pos))
                        if gap < r + 1 then
                            alone = false
                            break
                        end
                    end
                    if alone then
                        for _, p in bufs do
                            if (p - cl.pos).Magnitude <= r - 1 then
                                inside += 1
                            end
                        end
                    end
                    if inside > 0 then
                        table.insert(
                            list,
                            { pos = cl.pos, cls = cl.cls, key = ix * 100003 + iz, score = inside * 100 - math.min(gap - r, 50) * 0.1 }
                        )
                    end
                end
            end
        end
    end
    local n = #list > 0 and -1 or math.ceil((want + 10) / STEP)
    local cx, cz = math.floor(o.X / STEP + 0.5), math.floor(o.Z / STEP + 0.5)
    for ix = cx - n, cx + n do
        for iz = cz - n, cz + n do
            local d = flat({ X = ix * STEP, Z = iz * STEP }, o)
            local cl = d >= want - 3 and d <= want + 10 and cell(ix, iz, o.Y)
            if cl and cl.cls ~= "H" then
                local k = (r - Sac.IN - 4) / d
                local ok = cell(
                    math.floor((cl.pos.X + (o.X - cl.pos.X) * k) / STEP + 0.5),
                    math.floor((cl.pos.Z + (o.Z - cl.pos.Z) * k) / STEP + 0.5),
                    o.Y
                )
                for _, p in others do
                    if flat(p, cl.pos) < r + Sac.OUT then
                        ok = false
                        break
                    end
                end
                if ok then
                    table.insert(list, { pos = cl.pos, cls = cl.cls, key = ix * 100003 + iz, score = -math.abs(d - want) })
                end
            end
        end
    end
    table.sort(list, function(a, b)
        return a.score > b.score
    end)
    for i = 1, math.min(#list, 300) do
        if spotFree(list[i], h, placed) then
            Sac.spot = { pos = list[i].pos, r = r }
            break
        end
    end
    if Sac.spot then
        Core.log(
            ("autoplay: griffin spot (%.1f, %.1f), range %.1f, %.0f from the team"):format(
                Sac.spot.pos.X,
                Sac.spot.pos.Z,
                r,
                flat(Sac.spot.pos, o)
            )
        )
    elseif not Sac.told then
        Sac.told = true
        Core.log("autoplay: no spot for griffin away from the team")
    end
    return Sac.spot
end

-- Ground enemies on their lanes, for the search and the leak check.
function AutoPlay.foes()
    local out, folder = {}, workspace:FindFirstChild("_UNITS")
    for _, u in folder and folder:GetChildren() or {} do
        local s = u:FindFirstChild("_stats")
        local owner = s and s:FindFirstChild("player")
        if owner and not owner.Value and CS:HasTag(u, "pve_units") and not CS:HasTag(u, "units_with_passive__Flying") then
            local p, near, lane, at = u:GetPivot().Position, 64, nil, nil
            for li, l in lanes do
                for i, q in l.samples do
                    local d = (q.p.X - p.X) ^ 2 + (q.p.Z - p.Z) ^ 2
                    if d < near then
                        near, lane, at = d, li, i
                    end
                end
            end
            local hp, speed = s:FindFirstChild("health"), s:FindFirstChild("base_speed")
            if lane and hp and hp.Value > 0 and speed and speed.Value > 0 then
                table.insert(out, { lane = lane, i = at, health = hp.Value, pace = speed.Value * 2 }) -- walks 2 studs/s per point of speed (measured live)
            end
        end
    end
    return out
end
-- Damage per second of an unplaced copy at its first level, with its own level, trait and stats.
function AutoPlay.freshDps(h)
    local ok, v = pcall(function()
        local core = Game.loader().load_core_service(script, "UnitServiceCore")
        local function stat(k)
            return core.calculate_static_stat_multiplier(h.owned, h.owned.xp or 0, k)
        end
        return dpsAt(h.def, 0) * stat("damage") / stat("attack_cooldown")
    end)
    return ok and v or dpsAt(h.def, 0)
end
-- Best Spot while only money units stand: searched again every 2 s, enemies keep walking. After that the first other unit standing is the center.
local spotAt, spotPos, spotLog = -math.huge, nil, nil
function AutoPlay.center()
    if not cfg.best_spot or stad() then
        return nil
    end
    if AutoPlay.rescue then
        return AutoPlay.rescue
    end
    for _, u in myUnits() do
        local slot = slotOf(hb, u)
        local h = slot and hb[slot]
        if h and roleOf(h.def) ~= "farm" and buffKind(h) ~= "none" and not TRAPPERS[h.id] and not pickedSpot(h) then
            return homeOf(u)
        end
    end
    if os.clock() - spotAt < 2 then
        return spotPos
    end
    spotAt, spotPos = os.clock(), nil
    local main, slotMain, power = nil, nil, 0
    for slot, h in hb do
        local p = plannedPower(slot, h)
        if p > power and roleOf(h.def) == "dps" and cfg.limit[slot] ~= -1 and not TRAPPERS[h.id] and not pickedSpot(h) then
            main, slotMain, power = h, slot, p
        end
    end
    if not main then
        return nil
    end
    local front, need, dps = {}, 0, AutoPlay.freshDps(main)
    for _, f in AutoPlay.foes() do
        front[f.lane] = math.max(front[f.lane] or 0, lanes[f.lane].samples[f.i].prog)
        need = math.max(need, f.health * MARGIN / dps * f.pace)
    end
    local r1 = plannedRange(slotMain, main) * 0.95
    local base = main.def.range or 10
    local lvl = base
    for l = plannedLevel(slotMain, main), 1, -1 do
        if main.def.upgrade[l].range then
            lvl = main.def.upgrade[l].range
            break
        end
    end
    local t = os.clock()
    local score
    spotPos, score = AutoPlay.bestSpot(r1 * base / lvl, r1, main.def.hill_unit == true, front, need)
    if spotPos and spotPos ~= spotLog then
        spotLog = spotPos
        Core.log(
            ("autoplay: best spot (%.0f, %.0f) for %s, score %.0f, %.0f ms"):format(
                spotPos.X,
                spotPos.Z,
                main.id,
                score,
                (os.clock() - t) * 1000
            )
        )
    end
    return spotPos
end

local copyNo = 0 -- Stadium: copies of this unit already standing (set by place / planSpots before centerFor): copy k takes entry n + k, so copies spread over the entries
-- Where a slot's units are centered: Stadium arenaCenter, else the unit's picked spot, else the path point.
local function centerFor(slot, h, placed)
    if stad() then
        local ok, c = pcall(StadiumPlay.arenaCenter, slot, h, placed, copyNo)
        if ok and c then
            return c
        end
    end
    local picked = h and pickedSpot(h)
    if picked then
        return picked, true
    end
    local zone = h and h.id == Sac.ID and Sac.zone(placed or {})
    if zone then
        return zone.pos
    end
    local c = auraPoint() or AutoPlay.center() or pathPoint(cfg.distance / 100)
    if not c then
        local hrp = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
        c = hrp and hrp.Position
    end
    return c
end

------------------------------------------------------------------ server messages and learning
local lastMsg, lastMsgAt = nil, 0
table.insert(
    Hub.connections,
    game.ReplicatedStorage
        :WaitForChild("endpoints")
        :WaitForChild("server_to_client")
        :WaitForChild("show_message").OnClientEvent
        :Connect(function(text)
            text = tostring(text)
            local low = text:lower()
            -- Any other message ("Wave Completed!") says nothing about the unit being placed.
            if low:find("place", 1, true) or low:find("money", 1, true) then
                lastMsg, lastMsgAt = text, os.clock()
            end
        end)
)

AutoPlay.pickedSpot, AutoPlay.mapKey = pickedSpot, mapKey -- exposed for checks from the executor
local prioTry = setmetatable({}, { __mode = "k" }) -- unit -> os.clock() of the last change_priority call
-- The unit's own Target (Team box), or nil = use the global one. "soaring" only counts while the unit stands on a hill (the game's own rule: get_valid_priorities).
local function unitPrio(h, u)
    local own = (cfg.unit[h.id] or {}).priority -- also in the Stadium: its tab has no Target of its own
    if own and own ~= UNIT_PRIOS[1] and (own ~= "soaring" or u:GetAttribute("_on_hill")) then
        return own
    end
end
local logLine
-- One placement for a hotbar slot. Returns true, or false and a reason.
local slotBlock = {} -- slot -> os.clock() until which the slot is not tried again
local noSpot = {} -- slot -> "no spot" results in a row this match (the retry wait doubles)
local BOOSTS = { 1, 2, 4, 100 }
local function place(slot, h, units, live)
    copyNo = 0
    for _, u in units do
        if isCopy(u, h) then
            copyNo += 1
        end
    end
    local placed = placedList(units)
    local center, picked = centerFor(slot, h, placed) -- picked: every copy of the unit packs around its Map Picker spot
    if not center then
        return false, "no position"
    end
    local list, checked, tries, silentRun = {}, 0, 0, 0
    for _, boost in BOOSTS do -- wider search while the pass before had no six spots to try
        list = rank(slot, h, placed, center, boost, picked)
        checked = 0
        for _, c in list do
            if not live() then
                return false, "stopped"
            end
            if tries >= 6 or checked >= 700 then
                break
            end
            if blocked(c, h.id) then
                continue
            end -- before the count: refused spots must not use up the 700
            checked += 1
            if checked % 60 == 0 then
                task.wait()
            end
            if not spotFree(c, h, placed) then
                continue
            end
            tries += 1
            local tag = ""
            if packed() then -- what the packed spot overlaps, and the distance to the nearest other unit (for the log)
                local t, near = touches(c.pos, hitR(h.def)), math.huge
                for _, pl in placed do
                    near = math.min(near, (Vector3.new(pl.pos.X, 0, pl.pos.Z) - Vector3.new(c.pos.X, 0, c.pos.Z)).Magnitude)
                end
                tag = (" packed%s near %.2f"):format(t and (t:IsDescendantOf(workspace._UNITS) and " on-unit" or " on-road") or "", near)
            end
            local look = Vector3.new(center.X, c.pos.Y, center.Z)
            local cf = (look - c.pos).Magnitude > 0.1 and CFrame.lookAt(c.pos, look) or CFrame.new(c.pos)
            local before = os.clock()
            -- A refusal with a message is final for this spot; a silent one is tried up to 3 times, then the next spot is used.
            local res
            for attempt = 1, 3 do
                before = os.clock()
                -- The server itself errors on the first placement of every multi-lane match ("attempt to index nil with 'spawn'", 65 of 65 on Shibuya,
                -- Sky Island, Assassin Park; cause unknown): counted as a silent refusal instead of losing the tick.
                local okCall, r = pcall(Game.invoke, "spawn_unit", h.uuid, cf)
                res = okCall and r or nil
                if res == true or (lastMsgAt >= before - 0.05 and lastMsg) then
                    break
                end
                if attempt < 3 then
                    task.wait(0.35)
                end
            end
            if res == true then
                counts.placed += 1
                if Hub.Misc and Hub.Misc.walkTo then
                    Hub.Misc.walkTo(c.pos)
                end -- Misc > Walk To Units
                table.insert(recent, { pos = c.pos, r = hitR(h.def), t = os.clock() })
                logLine(
                    ("place slot %d %s %s at (%.1f, %.1f) score %.0f try %d checked %d wave %s money %.0f%s%s"):format(
                        slot,
                        h.id,
                        c.cls,
                        c.pos.X,
                        c.pos.Z,
                        c.score,
                        tries,
                        checked,
                        tostring(workspace._wave_num.Value),
                        LP._stats.resource.Value,
                        picked and " picked" or "",
                        tag
                    )
                )
                task.delay(1, function()
                    -- tag the model (Hill Percentage share) and set the target priority
                    for _, u in myUnits() do
                        local q = u:GetPivot().Position
                        if isCopy(u, h) and (q.X - c.pos.X) ^ 2 + (q.Z - c.pos.Z) ^ 2 < 1 then
                            u:SetAttribute("_ap_hill", c.cls == "H")
                            local want = unitPrio(h, u) or (cfg.priority ~= PRIOS[1] and cfg.priority) or nil
                            if want and roleOf(h.def) ~= "farm" and u._stats.priority.Value ~= want then
                                prioTry[u] = os.clock()
                                pcall(Game.invoke, "change_priority", u, want)
                            end
                        end
                    end
                end)
                return true
            end
            -- Refused. A "Cannot place unit here!" message = bad spot; no message while copies stand = a cap the data does not show.
            local msgd = lastMsgAt >= before - 0.05 and lastMsg
            local capMsg = msgd and tonumber(msgd:match("[Cc]annot place more than (%d+)"))
            if capMsg then
                -- "(Global)" counts every player's copies (6 Elfy in a matchmaking Hunt): our cap is what we have standing, or the slot is asked for
                -- every 2 s for the rest of the match (2,029 refusals in 3 days of logs).
                if msgd:find("Global", 1, true) then
                    capMsg = 0
                    for _, u in units do
                        if isCopy(u, h) then
                            capMsg += 1
                        end
                    end
                    task.delay(60, function()
                        learnedCap[h.uuid] = nil
                    end) -- a teammate may sell or leave: ask again
                end
                learnedCap[h.uuid] = capMsg
                counts.learned_cap += 1
                logLine(("server cap %d for slot %d %s (%s)"):format(capMsg, slot, h.id, msgd))
                return false, "cap"
            end
            if msgd and not msgd:find("place unit here") then
                -- another reason (money, cooldown, mode rule): the spot is fine, wait before trying the slot again
                logLine(("slot %d %s refused: %s"):format(slot, h.id, msgd))
                return false, msgd
            end
            block(c, h.id, msgd)
            if msgd then
                counts.refused_pos += 1
                logLine(("refused slot %d %s at (%.1f, %.1f, %.1f): %s%s"):format(slot, c.cls, c.pos.X, c.pos.Y, c.pos.Z, msgd, tag))
            else
                counts.refused_silent += 1
                silentRun += 1
                local standing = 0
                for _, u in units do
                    if isCopy(u, h) then
                        standing += 1
                    end
                end
                -- A silent refusal is usually a bad spot. It only means a hidden cap when the data lists no cap (or the cap is reached) and
                -- three different spots in a row were refused.
                if standing > 0 and silentRun >= 3 and (not h.def.spawn_cap or standing >= h.def.spawn_cap) then
                    learnedCap[h.uuid] = standing
                    counts.learned_cap += 1
                    logLine(("learned cap %d for slot %d %s (silent refusal)"):format(standing, slot, h.id))
                    return false, "cap"
                end
                logLine(("refused slot %d %s at (%.1f, %.1f, %.1f): silent%s"):format(slot, c.cls, c.pos.X, c.pos.Y, c.pos.Z, tag))
            end
            task.wait(0.1)
        end
        if tries >= 6 then
            break
        end
    end
    return false, ("no spot (%d candidates, %d checked, %d tried)"):format(#list, checked, tries)
end

-- "Learn My Placements" (a namecall hook that recorded your own spawn_unit calls) was removed 2026-11-10: it was never verified, never used, and the
-- Map Picker fills the same per-map store. A hook installed earlier in this session stays in the game, so clear its handler: with none it only passes calls through.
env.ZenoLearnHandler = nil

------------------------------------------------------------------ economy, upgrades, holds
-- Income estimate: positive money deltas over a 12 s window (spending shows as negative and is ignored).
local incomeLog, lastMoney = {}, nil
local function income(money)
    local now = os.clock()
    if lastMoney and money > lastMoney then
        table.insert(incomeLog, { now, money - lastMoney })
    end
    lastMoney = money
    local sum, first = 0, now
    for i = #incomeLog, 1, -1 do
        if now - incomeLog[i][1] > 12 then
            table.remove(incomeLog, i)
        else
            sum += incomeLog[i][2]
            first = math.min(first, incomeLog[i][1])
        end
    end
    local span = math.max(now - math.max(first, t0), 3)
    local rate = sum / math.min(span, 12)
    local base = LP._stats:FindFirstChild("resource_rate")
    return math.max(rate, base and base.Value or 0, 0.5)
end

-- Target Priority: Boss Target Priority while LevelData.boss is alive, else Target Priority (Game default leaves units alone,
-- but a unit switched for the boss goes back to "first").
local bossMode = false
local bossUnits = setmetatable({}, { __mode = "k" }) -- units switched for a boss: back to "first" until each one reads it
local function bossAlive()
    local id = level and level.boss
    if not id then
        return false
    end
    local folder = workspace:FindFirstChild("_UNITS")
    for _, u in folder and folder:GetChildren() or {} do
        local s = u:FindFirstChild("_stats")
        if s and s:FindFirstChild("id") and s.id.Value == id and CS:HasTag(u, "pve_units") then
            return true
        end
    end
    return false
end
local function applyPriorities(units)
    local boss = cfg.boss_priority ~= PRIOS[1] and bossAlive()
    local want = boss and cfg.boss_priority or cfg.priority
    if want == PRIOS[1] then
        want = nil
    end
    if boss ~= bossMode then
        bossMode = boss
        logLine(boss and ("boss alive: target " .. cfg.boss_priority) or "boss gone: target back")
    end
    local n = 0
    for _, u in units do
        local slot = slotOf(hb, u)
        local w = slot and (unitPrio(hb[slot], u) or want or bossUnits[u] and "first")
        if not boss and bossUnits[u] and w == u._stats.priority.Value then
            bossUnits[u] = nil
        end
        -- re-applied when the game resets it; a value that did not stick is not tried again for 10 s
        if w and roleOf(hb[slot].def) ~= "farm" and u._stats.priority.Value ~= w and n < 6 and os.clock() - (prioTry[u] or 0) > 10 then
            n += 1
            prioTry[u] = os.clock()
            if boss then
                bossUnits[u] = true
            end
            pcall(Game.invoke, "change_priority", u, w)
        end
    end
end

local function holds()
    local d = Hub.Gameplay and Hub.Gameplay.done
    if d and (d.sell or d.leave) then
        return "units sold or leaving (Game tab)"
    end
    return nil
end

-- Place Order, with Idol moved (user, 2026-12-23). High Cost: she goes down before everything, all prices are normal once she stands. Otherwise she only
-- makes upgrades cheaper, so the money units that can be placed now go before her. Tested by tools/autoplay-sim/cost_test.luau.
local function isIdol(id)
    return tostring(id):find("^hoshino") ~= nil
end
local function sortPlace(list, idolFirst)
    local farmOrd = -math.huge
    for _, e in list do
        if e.farm and not cfg.focus_farm then
            farmOrd = math.max(farmOrd, placeOrd(e.slot))
        end
    end
    local function key(e)
        if not isIdol(e.h.id) then
            return placeOrd(e.slot)
        end
        return idolFirst and -math.huge or math.max(placeOrd(e.slot), farmOrd + 0.5)
    end
    table.sort(list, function(a, b)
        local fa, fb = cfg.focus_farm and a.farm, cfg.focus_farm and b.farm
        if fa ~= fb and not (idolFirst and (isIdol(a.h.id) or isIdol(b.h.id))) then
            return fa
        end
        local ka, kb = key(a), key(b)
        if ka ~= kb then
            return ka < kb
        end
        return a.slot < b.slot
    end)
end

-- Next slot to place: wave reached, below its limit and cap, not blocked.
local function eligible(units)
    local count = {}
    for _, u in units do
        local slot = slotOf(hb, u)
        if slot then
            count[hb[slot].uuid] = (count[hb[slot].uuid] or 0) + 1
        end
    end
    local wave = workspace._wave_num.Value
    local farmSold = Hub.Gameplay and Hub.Gameplay.done and Hub.Gameplay.done.farm
    -- While our Fused Hero stands the server refuses Carrot and Vego ("Unique units may not be placed with others of its kind"): both slots are full.
    local fused = false
    for _, u in units do
        if u._stats.id.Value == "vegito" then
            fused = true
        end
    end
    local list, highCost, plan = {}, Game.highCost(), Sac.plan(hb)
    local push = plan and Sac.push(units)
    for slot, h in hb do
        local lim = cfg.limit[slot]
        local cap = slotCap(slot, h, plan, push)
        local farm = isFarm(h.def)
        if
            lim ~= -1
            and (wave >= cfg.wave[slot] or highCost and isIdol(h.id))
            and (count[h.uuid] or 0) < cap
            and (slotBlock[slot] or 0) < os.clock()
            and not (farm and farmSold)
            and not (fused and (h.id == FUSE_CARROT or h.id == FUSE_VEGO))
        then
            table.insert(list, { slot = slot, h = h, farm = farm, cost = math.ceil(h.def.cost * Game.spawnScale()) })
        end
    end
    sortPlace(list, highCost)
    return list, count
end

-- What to place now: the first wanted unit when affordable. Smart Opening: otherwise farms first, and any unit when the wait is long.
local function choose(list, money, rate, bare) -- bare = no unit of ours stands
    local first = list[1]
    if not first then
        return nil
    end
    if money >= first.cost then
        return first
    end
    -- High Cost and Idol still to come: save for her, buying at the raised price only delays her. An empty map still gets one other unit when she is far off.
    local forIdol = isIdol(first.h.id) and Game.highCost()
    if cfg.opening and (not forIdol or bare) then
        if not forIdol then
            for _, e in list do
                if e.farm and money >= e.cost then
                    return e, "farm first while saving"
                end
            end
        end
        if (first.cost - money) / rate > 25 then
            local best
            for _, e in list do
                if money >= e.cost and not (forIdol and e.farm) and (not best or e.cost > best.cost) then
                    best = e
                end
            end
            if best then
                return best, "long wait"
            end
        end
    end
    return nil, ("slot %d %s: money %.0f / %.0f"):format(first.slot, first.h.def.name or first.h.id, money, first.cost)
end

local function farmAt(def, level)
    if level <= 0 then
        return def.farm_amount or 0
    end
    local u = def.upgrade and def.upgrade[level]
    return u and u.farm_amount or def.farm_amount or 0
end
-- LevelData.waves is a key of the game's Waves data. nil = no known end: `infinite` entries point at a template whose length is not theirs (Shibuya's portal
-- ends at 15, its template has 20), Survival makes its waves up as it goes.
local function wavesOf(ld)
    local w = ld and ld.waves
    if type(w) == "number" then
        return w
    elseif type(w) == "table" then
        return #w
    end
    local all = Game.data("Waves")
    local e = type(w) == "string" and all[w]
    if not e or e.infinite or e.wave_generator then
        return nil
    end
    local n = 0
    for _ in (e.template and all[e.template] or e).waves or {} do
        n += 1
    end
    return n > 0 and n or nil
end
local totalWaves = level and wavesOf(level)
-- Waves until a farm's next upgrade has paid for itself; the unit's own bonuses (trait, level) are in its live farm_amount.
local function payback(u, def, lvl, cost)
    local now, live = farmAt(def, lvl), u._stats:FindFirstChild("farm_amount")
    local gain = (farmAt(def, lvl + 1) - now) * (live and live.Value > 0 and now > 0 and live.Value / now or 1)
    return gain > 0 and cost / gain or math.huge
end
local function upCost(u, def, lvl)
    local step = def.upgrade and def.upgrade[lvl + 1]
    return step and step.cost and math.ceil(step.cost * Game.upgradeScale(u)) or 0
end
local function paysBack(u, def, lvl)
    return not totalWaves or totalWaves - workspace._wave_num.Value >= payback(u, def, lvl, upCost(u, def, lvl))
end

-- Who gets the money: the team first. The buffers are pushed to 100k yen once the farms are maxed and the damage units are worth 100k themselves (from there
-- his +100% is worth more than another upgrade) or maxed, and never while the base is below half health.
function Sac.push(units)
    if not (Hub.Abilities and Hub.Abilities.sacReady and Sac.plan(hb)) then
        return false
    end
    local st = Game.state()
    if st.hp and st.max_hp and st.hp < st.max_hp / 2 then
        return false
    end
    local spent, open = 0, false
    for _, u in units do
        local slot = slotOf(hb, u)
        local h = slot and hb[slot]
        if h and h.id ~= Sac.ID and not Hub.Abilities.SAC_IDS[h.id] and cfg.ulimit[slot] ~= -2 then
            local lim, max = cfg.ulimit[slot] or 0, u._stats.max_upgrade.Value
            local more = u._stats.upgrade.Value < (lim > 0 and math.min(lim, max) or max)
            if isFarm(h.def) then
                if more and paysBack(u, h.def, u._stats.upgrade.Value) then
                    return false
                end
            else
                spent += u._stats.total_spent.Value
                open = open or more
            end
        end
    end
    return spent >= 100000 or not open
end

-- Before the sacrifice Auto Play never takes the buffers past 100k yen together: the last step to it is the Sacrifice rule's, which picks the closest total.
function Sac.over(units, u, cost)
    if not Hub.Abilities or not Hub.Abilities.SAC_IDS or not Hub.Abilities.SAC_IDS[u._stats.id.Value] or not Sac.plan(hb) then
        return false
    end
    local sum = cost
    for _, m in units do
        if Hub.Abilities.SAC_IDS[m._stats.id.Value] then
            sum += m._stats.total_spent.Value
        end
    end
    return sum > 100000
end

-- A dungeon room with Auto Team on: bought by damage per yen instead of the Method. farms and cheap support levels (Idol) are `ahead`, the rest by value.
local ROOM_YEN, AHEAD = 150000, 5000 -- what a room gives the damage units (measured in 25 rooms); a support's level up to this price comes first
local function roomRates(units)
    local rates = Hub.Dungeon and Hub.Dungeon.upgradeRates and Hub.Dungeon.upgradeRates(hb)
    if not rates then
        return nil
    end
    local spent = 0
    for _, u in units do
        local d = defs[u._stats.id.Value]
        if d and not isFarm(d) then
            spent += u._stats.total_spent.Value
        end
    end
    local money = LP._stats.resource.Value
    local whole = (spent + money) / math.max(workspace._wave_num.Value, 1) * (totalWaves or 15)
    return rates, math.max(math.max(ROOM_YEN, whole) - spent, money)
end
-- Best value first; while it is saved for, only what is worth at least half as much is bought. In the last two waves everything is.
local function pickRoom(list, money)
    local top
    local last = totalWaves ~= nil and totalWaves - workspace._wave_num.Value < 2
    for _, e in list do
        if money >= e.cost and (last or e.ahead or not top or e.value >= top / 2) then
            return e
        end
        if not e.ahead then
            top = top or e.value
        end
    end
    return list[1]
end

-- Adaptive evaluates whole upgrade prefixes for each placed farm. Only the next purchase is committed.
local function adaptiveFarm(list, money, waves)
    if money <= 0 or waves and waves <= 0 then return nil end
    local plans = { [0] = { gain = 0 } }
    for _, e in list do
        if not e.isfarm or e.cost > money then continue end
        local now = farmAt(e.def, e.lvl)
        local live = e.unit._stats:FindFirstChild("farm_amount")
        local scale = live and live.Value > 0 and now > 0 and live.Value / now or 1
        local nextPlans, cost = table.clone(plans), 0
        for level = e.lvl + 1, e.goal do
            local price = upCost(e.unit, e.def, level - 1)
            if price <= 0 then break end
            cost += price
            if cost > money then break end
            local gain = (farmAt(e.def, level) - now) * scale
            if gain <= 0 or waves and gain * waves <= cost then continue end
            for spent, plan in plans do
                local total = spent + cost
                if total <= money and (not nextPlans[total] or plan.gain + gain > nextPlans[total].gain) then
                    nextPlans[total] = { gain = plan.gain + gain, first = plan.first or e }
                end
            end
        end
        plans = nextPlans
    end
    local best, value, paid = nil, 0, 0
    for cost, plan in plans do
        local net = waves and plan.gain * waves - cost or plan.gain
        if net > value or net == value and cost < paid then
            best, value, paid = plan.first, net, cost
        end
    end
    return best
end

local function adaptivePick(list, money)
    local state = Game.state()
    local finish = AutoPlay.endWave()
    local waves = state.last_wave and 0 or finish and finish - workspace._wave_num.Value
    local urgent = state.hp and state.max_hp and state.hp < state.max_hp / 2
    local farms, carry, support, waiting, late = {}, nil, nil, nil, {}
    for _, e in list do
        if e.late and not list[1].late then
            table.insert(late, e)
        elseif e.isfarm then
            table.insert(farms, e)
        elseif e.cost <= money then
            if e.support then
                if not support or e.cost < support.cost then support = e end
            elseif not carry or e.value > carry.value then
                carry = e
            end
        else
            waiting = waiting or e
        end
    end
    local function pick(e, reason)
        if e then e.reason = reason end
        return e
    end
    for _, e in list do
        if e.first and e.cost <= money then return pick(e, "Carry pace") end
    end
    if urgent and carry then
        carry.first = true
        return pick(carry, "Protect base")
    end
    for _, e in list do
        if e.unlock and e.late == list[1].late and e.cost <= money then return pick(e, "Unlock blizzard") end
    end
    local farm = adaptiveFarm(farms, money, waves)
    if farm then return pick(farm, "Farm income") end
    if support and support.cost <= AHEAD then
        return pick(support, "Support")
    end
    if carry then return pick(carry, "Damage") end
    if support then return pick(support, "Support") end
    if waiting then return pick(waiting, "Saving") end
    if #late > 0 then return adaptivePick(late, money) end
end


-- Upgrade candidates by Upgrade Limit / Method, best first: { unit, slot, lvl, cost, value }.
local function upgradeList(units)
    local list = {}
    if upOn() and Sac.push(units) then
        return list
    end -- the Sacrifice rule spends now
    local wave = workspace._wave_num.Value
    local rates, yen = roomRates(units)
    local method = stadSet() and Hub.Stadium.cfg().method or cfg.method
    local adaptive = method == METHODS[6]
    for _, u in units do
        local slot = slotOf(hb, u)
        -- A unit that is not on the hotbar but has upgrade levels (Vegito, the fusion of Carrot and Vegeta) is upgraded to its maximum too.
        local extra = not slot and u._stats.max_upgrade.Value > 0 and defs[u._stats.id.Value]
        if extra then
            slot = 7
        end
        -- Buffers give the same buff at every level: only Griffin's Sacrifice rule (src/abilities.lua) upgrades them (user, 2027-01-01).
        if (BUFFS[u._stats.id.Value] or "none") ~= "none" then
            continue
        end
        local lim = slot and (cfg.ulimit[slot] or 0)
        if slot and lim ~= -2 and wave >= (cfg.uwave[slot] or 0) and (upBlock[u] or 0) < os.clock() then
            local st = u._stats
            local lvl, max = st.upgrade.Value, st.max_upgrade.Value
            local goal = lim > 0 and math.min(lim, max) or max
            if adaptive then
                if st.id.Value == "giselle_evolved" then continue end
            end
            if lvl < goal then
                local def = extra or hb[slot].def
                local cost = upCost(u, def, lvl)
                local farm = isFarm(def)
                local value, ahead, skip
                -- her discount only counts below the normal price: High Cost (x1.5 and up) eats it all
                local wasted = isIdol(st.id.Value) and Game.modifier("player_cost_scale") >= 1.25
                local snow = adaptive and st.id.Value == "rukia_bankai_evolved"
                local unlock = snow and lvl == 0
                local worth = rates and not farm and rates(st.id.Value, lvl, goal, snow and LP._stats.resource.Value or yen, snow)
                if unlock or worth == "support" then
                    value, ahead = 0, cost <= AHEAD
                elseif rates and not farm then
                    value, skip = worth or 0, not worth
                elseif farm then
                    ahead = true
                    local gain = farmAt(def, lvl + 1) - farmAt(def, lvl)
                    value = gain > 0 and gain / math.max(cost, 1) * 50 or 0 -- weighted so early farm payback beats most damage gains
                    if not adaptive and not paysBack(u, def, lvl) then
                        value = -1
                    end -- cannot pay back before the end
                else
                    value = (dpsAt(def, lvl + 1) - dpsAt(def, lvl)) / math.max(cost, 1)
                    -- Level 6 loses DPS alone. Only cross a dip when the recovery is affordable now.
                    if snow and value <= 0 then
                        local price = cost
                        for nextLevel = lvl + 2, goal do
                            local step = upCost(u, def, nextLevel - 1)
                            price += step
                            if step <= 0 or price > LP._stats.resource.Value then break end
                            value = math.max(value, (dpsAt(def, nextLevel) - dpsAt(def, lvl)) / price)
                        end
                        skip = value <= 0
                    end
                end
                -- only a farm upgrade that cannot pay back before the last wave is skipped; a level that slows a unit still counts (range, new attacks)
                -- An unlisted unit (Vegito) needs a real upgrade price: Erwin's scouts (aot_generic) have levels but no cost data and every try is refused (2810 lines in one Hunt).
                if (not extra or cost > 0) and not skip and not wasted and not (farm and value < 0) and not Sac.over(units, u, cost) then
                    -- user, 2026-12-07: Auto Fuse only casts the fusion; Carrot, Vego and Vegito are upgraded like any other unit, by these limits and this method.
                    table.insert(
                        list,
                        {
                            unit = u,
                            slot = slot,
                            id = st.id.Value,
                            lvl = lvl,
                            cost = cost,
                            late = lim == -1,
                            def = adaptive and def or nil,
                            goal = adaptive and goal or nil,
                            unlock = unlock,
                            support = adaptive and (unlock or worth == "support" or not snow and roleOf(def) == "buffer"),
                            farm = cfg.focus_farm and farm,
                            isfarm = farm,
                            value = value,
                            ahead = ahead == true,
                            room = rates ~= nil,
                        }
                    )
                end
            end
        end
    end
    -- Mansion: the first damage unit keeps its pace, everything else goes into the farms first. A dear level only when at least as much is left for them.
    local pace = rates and Hub.Mansion and Hub.Mansion.pace and Hub.Mansion.pace(wave)
    local mansionPace = pace
    if adaptive and not pace then pace = wave - 1 end
    local main
    for _, e in pace and list or {} do
        local h = hb[e.slot]
        if h and not e.isfarm and not e.support and not (adaptive and e.id == "rukia_bankai_evolved") and not e.late and roleOf(h.def) == "dps" and (not h.def.hill_unit or not mansionPace) then
            if adaptive and not mansionPace then
                e.power = plannedPower(e.slot, h, e.lvl + 1)
            end
            if not main or e.power and e.power > main.power or e.power == main.power and (e.slot < main.slot or e.slot == main.slot and e.lvl > main.lvl) then
                main = e
            end
        end
    end
    if main and main.lvl < pace and (main.cost <= 5000 or main.cost * 2 <= LP._stats.resource.Value) then
        main.first, main.ahead = true, true
    end
    -- Phoenix's rebirth pays in this match: the farms and the one Phoenix on his way to max, nobody else.
    local lead = Hub.Phoenix and Hub.Phoenix.lead and Hub.Phoenix.lead()
    for _, e in lead and list or {} do
        if e.unit == lead then
            local only = {}
            for _, o in list do
                if o.isfarm or o.unit == lead then
                    table.insert(only, o)
                end
            end
            list = only
            break
        end
    end
    table.sort(list, function(a, b)
        if a.late ~= b.late then
            return b.late
        end
        if rates then
            if a.first ~= b.first then
                return a.first == true
            end
            if a.ahead ~= b.ahead then
                return a.ahead == true
            end
            if a.isfarm ~= b.isfarm then
                return a.isfarm
            end
            if a.isfarm and a.slot ~= b.slot then -- user, 2027-01-01: Bulma whenever she is affordable, what is left to Speedwagon, the rest to the damage units
                return a.slot < b.slot
            end
            if not a.ahead and a.value ~= b.value then
                return a.value > b.value
            end
            if a.cost ~= b.cost then
                return a.cost < b.cost
            end
            return a.slot < b.slot
        end
        local ta = (a.farm or (method == METHODS[1] and a.isfarm)) and 0 or 1
        local tb = (b.farm or (method == METHODS[1] and b.isfarm)) and 0 or 1
        if ta ~= tb then
            return ta < tb
        end
        if method == METHODS[1] then -- farms first, then the cheapest
            if a.isfarm ~= b.isfarm then
                return a.isfarm
            end
            if a.cost ~= b.cost then
                return a.cost < b.cost
            end
            return a.slot < b.slot
        end
        if a.farm ~= b.farm then
            return a.farm
        end
        if method == METHODS[2] or method == METHODS[6] then
            if a.value ~= b.value then
                return a.value > b.value
            end
            return a.slot < b.slot
        elseif method == METHODS[5] then
            if a.lvl ~= b.lvl then
                return a.lvl < b.lvl
            end
            return a.slot < b.slot
        end
        local oa, ob =
            method == METHODS[4] and (cfg.uorder[a.slot] or 7) or a.slot, method == METHODS[4] and (cfg.uorder[b.slot] or 7) or b.slot
        if oa ~= ob then
            return oa < ob
        end
        if a.slot ~= b.slot then
            return a.slot < b.slot
        end
        if a.lvl ~= b.lvl then
            return a.lvl > b.lvl
        end -- finish one unit before the next
        return tostring(a.unit) < tostring(b.unit)
    end)
    return list
end
-- No method stalls on a far-off expensive upgrade (Elyssia's 70,000) while money sits idle: when the first one in the method's order is
-- more than 15 s of income away, the first affordable one in that same order is bought instead.
local function pickUpgrade(list, money, rate)
    local first = list[1]
    if first and first.goal then return adaptivePick(list, money) end
    if not first or money >= first.cost then
        return first
    end
    if first.room then
        return pickRoom(list, money)
    end
    local methodNow = stadSet() and Hub.Stadium.cfg().method or cfg.method
    if methodNow == METHODS[4] then -- Custom order: One at a time waits for the first unit, otherwise the first affordable in the list's order
        if not (stadSet() and Hub.Stadium.cfg().upgrade_one or not stadSet() and cfg.upgrade_one) then
            for _, e in list do
                if money >= e.cost then
                    return e
                end
            end
        end
        return first
    end
    if methodNow == METHODS[1] then -- anything affordable, in the list's order (farms first, then the cheapest)
        for _, e in list do
            if money >= e.cost then
                return e
            end
        end
        return first
    end
    if (first.cost - money) / rate > 15 then
        for _, e in list do
            if money >= e.cost then
                return e
            end
        end
    end
    return first
end

local looping = false
-- The macro that plays this stage (its own, or Select Macro) takes priority when Play Macro is on.
local function macroOwns()
    local m = Core.config.macro
    if not (m and m.play and level and Hub.Macro and Hub.Macro.resolve) then
        return false
    end
    if Hub.Macro.held and Hub.Macro.held() then
        return false
    end -- Macro tab > Auto Play After Losses
    return Hub.Macro.resolve(level) ~= nil
end
local function on()
    return cfg.enable or (Hub.Stadium ~= nil and Hub.Stadium.piloting())
end -- the Stadium tab can run it with the main switch off
function AutoPlay.running()
    return on() and not macroOwns()
end -- Auto Play places units in this match (src/phoenix.lua)
function AutoPlay.fusing()
    return looping and cfg.fuse and AutoPlay.running()
end -- src/abilities.lua: Auto Play casts the fusion itself
function AutoPlay.macroOwns()
    return macroOwns()
end -- read by Phoenix: it sells only when Auto Play will place him again
AutoPlay.bossAlive = bossAlive
-- The damage units standing, with what each level costs and does (src/phoenix.lua forecasts the match from them).
function AutoPlay.attackers()
    local out = {}
    for _, u in hb and myUnits() or {} do
        local slot, st = slotOf(hb, u), u._stats
        local h = slot and hb[slot]
        if h and not isFarm(h.def) and not buffKind(h) then
            local lvl, max, lim = st.upgrade.Value, st.max_upgrade.Value, cfg.ulimit[slot] or 0
            local goal = math.max(lvl, lim == -2 and 0 or lim > 0 and math.min(lim, max) or max)
            local dps, cost = {}, {}
            for l = 0, goal do
                dps[l] = plannedPower(slot, h, l)
                cost[l] = l > 0 and upCost(u, h.def, l - 1) or nil
            end
            table.insert(out, {
                unit = u,
                id = h.id,
                lvl = lvl,
                max = max,
                goal = goal,
                dps = dps,
                cost = cost,
                price = h.def.cost * Game.spawnScale(),
                spent = st.total_spent.Value,
            })
        end
    end
    return out
end
function AutoPlay.endWave() -- the last wave our units play: the stage's own, or an earlier Auto Sell / Auto Leave; nil = no known end
    local own = Hub.Gameplay and Hub.Gameplay.endWave and Hub.Gameplay.endWave()
    return totalWaves and own and math.min(totalWaves, own) or totalWaves or own
end

------------------------------------------------------------------ logging, snapshot, plan preview
local dayLog = Core.paths.logs
function logLine(text)
    Core.log("autoplay " .. text)
end

-- Per-map snapshot for the offline sim (tools/autoplay-sim) and the Map Picker: lane samples, valid cells near the route (`cells`, the cell() rule: the first thing
-- a ray from above hits inside _terrain is ground or hill), and, since v2 (2026-11-10), why a nearby cell is NOT valid: `blocked` = ground exists below something
-- else (scenery), `scan` = the counts, `hill_folder` = whether the map has _terrain.hill (the game lets hill / hybrid units stand anywhere when it has not).
-- v1 scanned 28 studs around the route, v2 scans 48; a file without the v2 marker is written again the next time the map is played.
local SNAP_V = '{"v":2,'
local function snapshot(force)
    syncLayoutSeed()
    refreshTerrain()
    local dir = Core.paths.data .. "/autoplay_maps"
    if not isfolder(dir) then
        makefolder(dir)
    end
    local path = ("%s/%s.json"):format(dir, (mapKey():gsub("%W", "_")))
    if not force and isfile(path) and readfile(path):sub(1, #SNAP_V) == SNAP_V then
        return
    end
    local rpGround = RaycastParams.new()
    rpGround.FilterType = Enum.RaycastFilterType.Include
    local solid = { T.ground }
    if T:FindFirstChild("hill") then
        table.insert(solid, T.hill)
    end
    rpGround.FilterDescendantsInstances = solid
    local lanesOut, cellsOut, blockedOut = {}, {}, {}
    local stats = { ground = 0, hill = 0, scenery = 0, none = 0 }
    local seen, n = {}, 0
    for _, l in lanes do
        local pts = {}
        for i = 1, #l.samples, 2 do
            table.insert(pts, { math.floor(l.samples[i].p.X), math.floor(l.samples[i].p.Z) })
        end
        table.insert(lanesOut, pts)
        for i = 1, #l.samples, 6 do
            local c = l.samples[i].p
            local cx, cz = math.floor(c.X / STEP + 0.5), math.floor(c.Z / STEP + 0.5)
            for ix = cx - 24, cx + 24 do
                for iz = cz - 24, cz + 24 do
                    local k = ix * 100003 + iz
                    if not seen[k] then
                        seen[k] = true
                        n += 1
                        if n % 2500 == 0 then
                            task.wait()
                        end
                        local cl = cell(ix, iz, c.Y)
                        if cl then
                            table.insert(cellsOut, { ix * STEP, iz * STEP, cl.cls })
                            stats[cl.cls == "H" and "hill" or "ground"] += 1
                        else
                            local r = workspace:Raycast(Vector3.new(ix * STEP, c.Y + 80, iz * STEP), Vector3.new(0, -400, 0), rpGround)
                            if r and r.Instance.Name ~= "_donotplace" then
                                table.insert(blockedOut, { ix * STEP, iz * STEP })
                                stats.scenery += 1
                            else
                                stats.none += 1
                            end
                        end
                    end
                end
            end
        end
    end
    local body = HttpService:JSONEncode({
        map = mapKey(),
        step = STEP,
        hill_folder = T:FindFirstChild("hill") ~= nil,
        scan = stats,
        lanes = lanesOut,
        cells = cellsOut,
        blocked = blockedOut,
    })
    pcall(writefile, path, SNAP_V .. body:sub(2)) -- the marker goes first so the next start can tell the version without decoding the file
end
-- Map Picker > Rescan This Map: scan the map you are in again.
function AutoPlay.rescan()
    syncLayoutSeed()
    local sig = StadiumPlay.arenaSig()
    if #lanes == 0 or sig ~= laneSig then
        lanes, laneSig = loadLanes(), sig
    end
    if #lanes == 0 then
        return false
    end
    snapshot(true)
    return true
end

local planFolder
local function clearPlan()
    if planFolder then
        planFolder:Destroy()
        planFolder = nil
    end
end
local planOn = false
local COLORS = {
    Color3.fromRGB(255, 90, 90),
    Color3.fromRGB(255, 170, 60),
    Color3.fromRGB(240, 230, 70),
    Color3.fromRGB(90, 220, 110),
    Color3.fromRGB(80, 170, 255),
    Color3.fromRGB(190, 110, 255),
}
-- Simulated lineup: the next free spot for every unit still to place, nothing is sent to the server.
local function ensureReady()
    syncLayoutSeed()
    if not hb then
        local ok, r = pcall(hotbar)
        if ok and next(r) then
            hb = r
        end
    end
    if not hb then
        return false
    end
    local sig = StadiumPlay.arenaSig()
    if #lanes == 0 or sig ~= laneSig then
        lanes, laneSig = loadLanes(), sig
    end -- Stadium: the routes change with walls and doors
    if not ghost then
        setupGhost()
    end
    return true
end
local planInfo
local function planSpots(units)
    -- every wanted unit in Place Order, whatever the wave, money or pauses are right now
    local count, list = {}, {}
    for _, u in units do
        local slot = slotOf(hb, u)
        if slot then
            count[hb[slot].uuid] = (count[hb[slot].uuid] or 0) + 1
        end
    end
    for slot, h in hb do
        if cfg.limit[slot] ~= -1 then
            table.insert(list, { slot = slot, h = h, farm = isFarm(h.def) })
        end
    end
    sortPlace(list, Game.highCost())
    local virtual, spots, plan = {}, {}, Sac.plan(hb)
    planInfo = nil
    do
        local first = list[1]
        local origin = first and centerFor(first.slot, first.h)
        local R0 = 0
        for sl, hh in hb do
            if not isFarm(hh.def) then
                R0 = math.max(R0, plannedRange(sl, hh))
            end
        end
        if R0 == 0 then
            R0 = 20
        end
        if origin then
            planInfo = { origin = origin, ground = math.max(cfg.ground / 100 * R0, 8), hill = math.max(cfg.hill / 100 * R0, 8) }
        end
    end
    for _, e in list do
        local cap = slotCap(e.slot, e.h, plan)
        for k = (count[e.h.uuid] or 0) + 1, cap do
            copyNo = k - 1
            local pl = placedList(units, virtual)
            local center, picked = centerFor(e.slot, e.h, pl)
            if not center then
                break
            end
            local found
            for _, boost in BOOSTS do
                local ranked = rank(e.slot, e.h, pl, center, boost, picked)
                for i = 1, math.min(#ranked, 300) do
                    if spotFree(ranked[i], e.h, pl) then
                        found = ranked[i]
                        break
                    end
                end
                if found then
                    break
                end
            end
            if not found then
                break
            end
            local hbx = hitR(e.h.def)
            table.insert(virtual, entry(e.slot, e.h, found.pos, hbx, found.cls == "H"))
            table.insert(spots, { slot = e.slot, pos = found.pos, r = hbx, cls = found.cls })
        end
    end
    return spots
end
function AutoPlay.simulate(units) -- the whole lineup as if `units` stood on the map (default: nothing); for checks from the executor
    if not ensureReady() then
        return
    end
    local spots = planSpots(units or {})
    return spots, planInfo
end
local function drawPlan(units)
    local spots = planSpots(units or myUnits())
    clearPlan()
    if #spots == 0 and Hub.UI then
        Hub.UI.Library:Notify("Show Plan: nothing left to place (every unit is already out, or no spot was found)", 5)
    end
    planFolder = Instance.new("Folder")
    planFolder.Name = "ZenoPlan"
    local function part(size, cf, color, transparency, shape)
        local p = Instance.new("Part")
        p.Anchored, p.CanCollide, p.CanTouch, p.CanQuery, p.CastShadow = true, false, false, false, false
        if shape then
            p.Shape = shape
        end
        p.Size, p.CFrame, p.Color, p.Material, p.Transparency = size, cf, color, Enum.Material.Neon, transparency
        p.Parent = planFolder
        return p
    end
    local function label(p, text, color, size)
        local bb = Instance.new("BillboardGui")
        bb.Size, bb.AlwaysOnTop, bb.StudsOffset = UDim2.fromOffset(size, size), true, Vector3.new(0, 2, 0)
        local t = Instance.new("TextLabel")
        t.Size, t.BackgroundTransparency, t.TextColor3, t.Font, t.TextScaled, t.Text =
            UDim2.fromScale(1, 1), 1, color, Enum.Font.GothamBold, true, text
        t.Parent = bb
        bb.Parent = p
    end
    -- a ring hugging the ground: short neon segments, each dropped onto the terrain
    local function ring(origin, radius, color)
        local n = 72
        local pts = {}
        for k = 0, n do
            local a = k / n * math.pi * 2
            local x, z = origin.X + math.cos(a) * radius, origin.Z + math.sin(a) * radius
            local hit = workspace:Raycast(Vector3.new(x, origin.Y + 60, z), Vector3.new(0, -200, 0), rp)
            pts[k] = Vector3.new(x, (hit and hit.Position.Y or origin.Y) + 0.4, z)
        end
        for k = 0, n - 1 do
            local a, b = pts[k], pts[k + 1]
            local len = (b - a).Magnitude
            if len > 0.01 then
                part(Vector3.new(0.35, 0.2, len + 0.1), CFrame.lookAt((a + b) / 2, b), color, 0.15)
            end
        end
    end
    local info = planInfo
    if info then
        local o = info.origin
        local hit = workspace:Raycast(Vector3.new(o.X, o.Y + 60, o.Z), Vector3.new(0, -200, 0), rp)
        local base = hit and hit.Position or o
        ring(base, info.ground, Color3.fromRGB(90, 230, 120))
        ring(base, info.hill, Color3.fromRGB(80, 170, 255))
        local m = part(Vector3.new(1.4, 1.4, 1.4), CFrame.new(base + Vector3.new(0, 1.5, 0)), Color3.new(1, 1, 1), 0, Enum.PartType.Ball)
        label(m, "path point", Color3.new(1, 1, 1), 70)
    end
    for _, sp in spots do
        local base = sp.pos + Vector3.new(0, 0.5, 0)
        local stud = part(
            Vector3.new(0.5, 1.3, 1.3),
            CFrame.new(base) * CFrame.Angles(0, 0, math.pi / 2),
            COLORS[sp.slot],
            0.05,
            Enum.PartType.Cylinder
        )
        label(stud, tostring(sp.slot), COLORS[sp.slot], 26)
    end
    planFolder.Parent = workspace
end
AutoPlay.draw = drawPlan -- drawPlan({}) draws the whole lineup as if nothing stood on the map (checks from the executor)
function AutoPlay.showPlan(on)
    planOn = on
    if not on then
        clearPlan()
        return
    end
    task.spawn(function()
        while planOn and alive() do
            local ok, err = pcall(function()
                if ensureReady() then
                    drawPlan()
                end
            end)
            if not ok then
                Core.log("ERROR autoplay plan", err)
            end
            task.wait(2)
        end
        clearPlan()
    end)
end
table.insert(Hub.connections, { Disconnect = clearPlan })

-- Explainer: one line per slot.
local function explain(units, list, count)
    local wave = workspace._wave_num.Value
    local elig = {}
    for _, e in list do
        elig[e.slot] = true
    end
    local lines, slots = {}, {}
    for slot = 1, 6 do
        local h = hb[slot]
        if h then
            local lim = cfg.limit[slot]
            local cap = slotCap(slot, h, Sac.plan(hb))
            local n = count[h.uuid] or 0
            local why = ""
            if lim == -1 then
                why = "skipped"
            elseif n >= cap then
                why = "full"
            elseif wave < cfg.wave[slot] then
                why = "from wave " .. cfg.wave[slot]
            elseif (slotBlock[slot] or 0) > os.clock() then
                why = "no spot, retrying"
            elseif learnedCap[h.uuid] and n >= learnedCap[h.uuid] then
                why = "server cap"
            end
            slots[slot] = { n = n, cap = cap, why = why }
            table.insert(lines, ("%d %s %d/%d%s"):format(slot, h.def.name or h.id, n, cap, why ~= "" and (" (" .. why .. ")") or ""))
        end
    end
    AutoPlay.slots = slots -- the Team page
    if ui.slots then
        ui.slots:SetText("Slots: " .. table.concat(lines, "; "))
    end
end

------------------------------------------------------------------ main loop
local runId = 0

-- Best Spot: an enemy is about to walk out of reach alive. Buys what closes the gap for the least yen: a level, or one more unit (beside the team, or ahead of the
-- enemy when it is already past it). Returns { up } or { place, center }, or { wait } while the buy can still come in time; nil = no leak or nothing helps.
function AutoPlay.guard(units, list, ups, money, rate)
    local foes = AutoPlay.foes()
    if #foes == 0 then
        return nil
    end
    local guns, by = {}, {}
    for _, u in units do
        local st, slot = u._stats, slotOf(hb, u)
        local h = slot and hb[slot]
        local cd = h and st:FindFirstChild("attack_cooldown")
        if cd and cd.Value > 0 and st.damage.Value > 0 and not isFarm(h.def) then
            local g = { pos = homeOf(u), range = st.range.Value, dps = st.damage.Value / cd.Value }
            by[u] = g
            table.insert(guns, g)
        end
    end
    if #guns == 0 then
        return nil -- the first unit is the placement order's business
    end
    local foe = AutoPlay.leak(foes, guns)
    if not foe then
        return nil
    end
    local lane = lanes[foe.lane]
    local best, options = nil, {}
    local function offer(o, damage)
        if damage > 0 then
            o.value = math.min(damage, foe.missing) / math.max(o.cost, 1)
            table.insert(options, o)
        end
    end
    for _, e in ups do
        local g, def = by[e.unit], hb[e.slot] and hb[e.slot].def
        local now = g and def and dpsAt(def, e.lvl) or 0
        if now > 0 then
            offer({ up = e, cost = e.cost }, g.dps * (dpsAt(def, e.lvl + 1) / now - 1) * AutoPlay.reach(g.pos, g.range, lane, foe.i) / foe.pace)
        end
    end
    local team = AutoPlay.center()
    for _, e in list do
        if team and not e.farm and roleOf(e.h.def) == "dps" and not TRAPPERS[e.h.id] then
            local range, at = (e.h.def.range or 10) * 0.95, nil
            local studs = AutoPlay.reach(team, range, lane, foe.i)
            if studs == 0 and not pickedSpot(e.h) then -- already past the team
                local need = foe.health * MARGIN / AutoPlay.freshDps(e.h) * foe.pace
                at = AutoPlay.bestSpot(range, range, e.h.def.hill_unit == true, { [foe.lane] = lane.samples[foe.i].prog }, need)
                studs = at and AutoPlay.reach(at, range, lane, foe.i) or 0
            end
            offer({ place = e, center = at, cost = e.cost }, AutoPlay.freshDps(e.h) * studs / foe.pace)
        end
    end
    local time = (#lane.samples - foe.i) * STEP / foe.pace
    for _, o in options do
        if (o.cost <= money or (o.cost - money) / rate < math.min(time / 2, 15)) and (not best or o.value > best.value) then
            best = o
        end
    end
    if best then
        best.wait = best.cost > money
        best.why = ("stopping an enemy with %.0f health"):format(foe.health)
    end
    return best
end

-- Enemy trail: ground enemies far from every lane sample mean the lane data misses part of their route.
local trail, trailSeen, trailOff = {}, 0, 0
local function sampleEnemies()
    local folder = workspace:FindFirstChild("_UNITS")
    for _, u in folder and folder:GetChildren() or {} do
        local s = u:FindFirstChild("_stats")
        local owner = s and s:FindFirstChild("player")
        if owner and not owner.Value and CS:HasTag(u, "pve_units") and not CS:HasTag(u, "units_with_passive__Flying") then
            local p = u:GetPivot().Position
            local best = math.huge
            for _, l in lanes do
                for i = 1, #l.samples, 2 do
                    local q = l.samples[i].p
                    local d = (q.X - p.X) ^ 2 + (q.Z - p.Z) ^ 2
                    if d < best then
                        best = d
                    end
                end
            end
            trailSeen += 1
            if best > 8 * 8 then
                trailOff += 1
                local k = math.floor(p.X / 4) * 100003 + math.floor(p.Z / 4)
                trail[k] = (trail[k] or 0) + 1
                if trail[k] == 3 then
                    logLine(("enemy trail off the lane at (%.0f, %.0f), %.0f studs from it"):format(p.X, p.Z, math.sqrt(best)))
                end
            end
        end
    end
end

local function doUpgrade(up)
    local ok = Game.invoke("upgrade_unit_ingame", up.unit) == true
    counts.upgrades += ok and 1 or 0
    if not ok then
        upBlock[up.unit] = os.clock() + 2
    end -- refused: the next one in the order gets its turn for 2 s (347 refused calls in a row before)
    if ok and Hub.Misc and Hub.Misc.walkTo then
        pcall(function()
            Hub.Misc.walkTo(up.unit:GetPivot().Position)
        end)
    end -- Misc > Walk To Units
    logLine(
        ("upgrade slot %d %s %d -> %d cost %.0f value %.4f %s"):format(
            up.slot,
            up.id,
            up.lvl,
            up.lvl + 1,
            up.cost,
            up.value or 0,
            ok and "ok" or "refused"
        )
    )
    return ok
end

local notified = false
local START_HOLD = 1.5 -- seconds after the match starts before Auto Play places anything (see the glitch note in start)

-- Asked by the Sacrifice rule before it buys an upgrade: true = Auto Play runs this match and the team still comes first.
function AutoPlay.sacWait()
    return looping and hb ~= nil and Sac.on() and upOn() and not macroOwns() and not Sac.push(myUnits())
end
function AutoPlay.start()
    runId += 1
    local myId = runId
    looping = true
    local function live()
        return alive() and on() and runId == myId
    end
    task.spawn(function()
        local tries = 0
        local function prepare() -- Infinity Mansion Auto Team
            local ok, err = pcall(function()
                return Hub.Mansion and Hub.Mansion.prepare()
            end)
            if not ok then
                Core.log("ERROR mansion team", err)
            end
        end
        prepare()
        while live() do
            local ok, r = pcall(hotbar)
            if ok and next(r) then
                hb = r
                break
            end
            tries += 1
            if tries == 40 then
                Core.log("ERROR autoplay hotbar unreadable, still trying", ok and "empty" or r)
            end
            status("waiting for hotbar")
            task.wait(tries < 40 and 1 or 5)
        end
        if not live() then
            if runId == myId then
                looping = false
            end
            return
        end
        ensureReady()
        pcall(snapshot)
        soarSeen = false
        logLine(("start %s | %d lanes | cost scale %.2f"):format(stageKey(), #lanes, Game.spawnScale()))
        local lastProgress, lastTrail, lastExplain, lastPrio = os.clock(), 0, 0, 0
        local fullAt = nil
        -- Game glitch (user, 2026-11-20): a unit placed in the first moments of the match (mostly Bulma) takes its money and never appears. Nothing is placed
        -- until START_HOLD seconds after GameStarted turns on; that also covers the restart of a seamless replay (GameStarted drops and rises again).
        local holdUntil = 0
        local started = workspace:FindFirstChild("_DATA") and workspace._DATA:FindFirstChild("GameStarted")
        local wasStarted = started and started.Value or false
        local reread = false -- a restart in place can come with another team
        local function arm()
            if started and started.Value then
                holdUntil = os.clock() + START_HOLD
                if not wasStarted then
                    for _, t in { learnedCap, slotBlock, noSpot, blacklist } do
                        table.clear(t)
                    end
                    fullAt = nil
                    t0 = os.clock()
                    level = Game.loader().LevelData or level -- Next Story and tower floors restart in place with another level
                    totalWaves = wavesOf(level)
                    clearTerrainCache()
                    lastLayoutSeed = currentLayoutSeed()
                    soarSeen = false
                    Sac.spot, Sac.told = nil, nil
                end
                wasStarted = true
            else
                wasStarted = false
            end
        end
        arm()
        local startConn = started and started.Changed:Connect(arm)
        while live() do
            local ok, err = pcall(function()
                local finished = workspace:FindFirstChild("_DATA") and workspace._DATA:FindFirstChild("GameFinished")
                if finished and finished.Value then
                    reread = true
                    status("match finished")
                    lastProgress = os.clock()
                    task.wait(2)
                    return
                end
                if reread then
                    reread = false
                    prepare()
                    local good, now = pcall(hotbar)
                    hb = good and next(now) and now or hb
                end
                if started and not started.Value and workspace._wave_num.Value == 0 then
                    status("waiting for the match to start")
                    lastProgress = os.clock()
                    task.wait(0.1)
                    return
                end
                if os.clock() < holdUntil then
                    status("match just started, waiting")
                    lastProgress = os.clock()
                    task.wait(0.1)
                    return
                end
                if macroOwns() then
                    status("a stage macro is playing")
                    lastProgress = os.clock()
                    task.wait(1)
                    return
                end
                syncLayoutSeed()
                local sig = StadiumPlay.arenaSig()
                if #lanes == 0 or sig ~= laneSig then
                    lanes, laneSig = loadLanes(), sig
                end
                local units = myUnits()
                freeSpots(units)
                pcall(scanSoar)
                tryFuse(units)
                local money = LP._stats.resource.Value
                local rate = income(money)
                local list, count = eligible(units)
                if os.clock() - lastExplain > 1 then
                    lastExplain = os.clock()
                    pcall(explain, units, list, count)
                end
                if os.clock() - lastTrail > 0.7 and trailSeen < 600 then
                    lastTrail = os.clock()
                    pcall(sampleEnemies)
                end
                if os.clock() - lastPrio > 2 then
                    lastPrio = os.clock()
                    pcall(applyPriorities, units)
                end
                local hold = holds()
                if hold then
                    status(hold)
                    lastProgress = os.clock()
                    task.wait(1)
                    return
                end
                local want, why = choose(list, money, rate, #units == 0)
                local up = upOn() and pickUpgrade(upgradeList(units), money, rate)
                local g
                if cfg.best_spot and not stad() and #units > 0 then
                    local okg, res = pcall(AutoPlay.guard, units, list, upOn() and upgradeList(units) or {}, money, rate)
                    if okg then
                        g = res
                    else
                        Core.log("ERROR autoplay guard", res)
                    end
                    if g and g.wait then
                        status("saving, " .. g.why)
                        lastProgress = os.clock()
                        task.wait(0.25)
                        return
                    end
                end
                if g then
                    if g.why ~= AutoPlay.lastWhy then
                        AutoPlay.lastWhy = g.why
                        logLine(("%s: %s"):format(g.why, g.up and ("upgrade " .. g.up.id .. " to " .. g.up.lvl + 1) or ("place " .. g.place.h.id .. (g.center and " ahead of it" or ""))))
                    end
                    if g.up then
                        want, up = nil, g.up
                        up.first = true
                    else
                        want, why = g.place, g.why
                        up = nil
                    end
                end
                -- the paced unit's level goes before the next placement, but never before Idol while she still has to bring the prices down
                local first = up and up.first and money >= up.cost and not (list[1] and isIdol(list[1].h.id) and Game.highCost())
                if want and not first then
                    AutoPlay.rescue = g and g.center
                    local placed, reason = place(want.slot, want.h, units, live)
                    AutoPlay.rescue = nil
                    if placed then
                        noSpot[want.slot] = nil
                        lastProgress = os.clock()
                        status(("placed slot %d %s%s"):format(want.slot, want.h.def.name or want.h.id, why and (" (" .. why .. ")") or ""))
                    else
                        -- No spot (a hill unit on a map with no hill in reach: Carrot on the Artifact stage, 46 tries): 10, 20, 40 ... 120 s, each try is a full search.
                        local wait = 10
                        if tostring(reason):find("^no spot") then
                            noSpot[want.slot] = (noSpot[want.slot] or 0) + 1
                            wait = math.min(10 * 2 ^ (noSpot[want.slot] - 1), 120)
                        end
                        slotBlock[want.slot] = os.clock() + (reason == "cap" and 2 or (tostring(reason):find("Unique") and 120 or wait)) -- "Unique units may not be placed with others of its kind": the unit is still around (fused), retrying every 10 s only fills the log
                        logLine(("slot %d %s blocked: %s"):format(want.slot, want.h.id, tostring(reason)))
                    end
                    return
                end
                if #list > 0 and not first then
                    status(why or "waiting")
                    lastProgress = os.clock() -- waiting for money is not a stall
                    task.wait(0.25)
                    return
                end
                if not fullAt and counts.placed > 0 then
                    fullAt = os.clock() - t0
                    logLine(("lineup complete after %.0f s"):format(fullAt))
                end
                if up then
                    if money < up.cost then
                        status(up.reason and ("Adaptive: saving %.0f for %s"):format(up.cost - money, up.def.name or up.id)
                            or ("upgrade slot %d: money %.0f / %.0f"):format(up.slot, money, up.cost))
                        lastProgress = os.clock()
                    else
                        status(up.reason and ("Adaptive: %s - %s"):format(up.reason, up.def.name or up.id)
                            or ("upgrade slot %d to %d"):format(up.slot, up.lvl + 1))
                        doUpgrade(up)
                        lastProgress = os.clock()
                    end
                else
                    status("nothing to do")
                    lastProgress = os.clock()
                end
            end)
            if not ok then
                Core.log("ERROR autoplay", err)
                task.wait(2)
            end
            -- Watchdog: wanted and affordable but nothing happened for 25 s (notifies once per stall).
            if os.clock() - lastProgress < 5 then
                notified = false
            end
            if os.clock() - lastProgress > 25 and not notified then
                notified = true
                logLine(("watchdog: no progress for 25 s | status %s"):format(tostring(lastStatus)))
                if Hub.UI then
                    Hub.UI.Library:Notify("Auto Play: no progress for 25 s: " .. tostring(lastStatus), 8)
                end
            end
            task.wait(0.3)
        end
        if startConn then
            startConn:Disconnect()
        end
        if runId == myId then
            looping = false
        end
    end)
end
function AutoPlay.ensureRunning()
    if not looping and on() then
        AutoPlay.start()
    end
end -- src/stadium.lua

-- One stats line per match for tuning (Data/autoplay_runs_<month>.log).
table.insert(
    Hub.connections,
    game.ReplicatedStorage
        :WaitForChild("endpoints")
        :WaitForChild("server_to_client")
        :WaitForChild("game_finished").OnClientEvent
        :Connect(function(data)
            if counts.placed + counts.upgrades == 0 then
                return
            end -- Auto Play did not play this one
            local line = HttpService:JSONEncode({
                user = LP.Name,
                t = os.date("%Y-%m-%d %H:%M:%S"),
                stage = stageKey(),
                map = mapKey(),
                victory = data and data.victory,
                wave = workspace._wave_num.Value,
                seconds = math.floor(os.clock() - t0),
                counts = counts,
                trail = { seen = trailSeen, off = trailOff },
                cfg = {
                    distance = cfg.distance,
                    ground = cfg.ground,
                    hill = cfg.hill,
                    method = cfg.method,
                    opening = cfg.opening,
                    upgrade = cfg.upgrade,
                },
            }) .. "\n"
            local path = ("%s/autoplay_runs_%s.log"):format(Core.paths.data, os.date("%Y-%m"))
            pcall(function()
                if isfile(path) then
                    appendfile(path, line)
                else
                    writefile(path, line)
                end
            end)
            for k in counts do
                counts[k] = 0
            end -- a seamless replay keeps the hub loaded: the next line starts from zero
            t0, trailSeen, trailOff = os.clock(), 0, 0
        end)
)

if cfg.enable then
    AutoPlay.start()
end
return AutoPlay

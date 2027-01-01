-- The hub window: lune run tools/regression/native_ui_test
-- Runs the whole src/native_ui.lua (and src/uikit.lua, src/studio.lua) with a small fake Instance tree and a fake clock.
local fs, luau, process, R = require("@lune/fs"), require("@lune/luau"), require("@lune/process"), require("@lune/roblox")
local Vector2, UDim2, Enum = R.Vector2, R.UDim2, R.Enum
local function noop() end

-- ---- fake Instances ----
local function signal()
    local s = { conns = {} }
    function s:Connect(fn)
        local c = {}
        s.conns[c] = fn
        function c:Disconnect() s.conns[c] = nil end
        return c
    end
    function s:Fire(...) for _, fn in table.clone(s.conns) do fn(...) end end
    function s:count() local n = 0 for _ in s.conns do n += 1 end return n end
    return s
end
local EVENTS = {}
for _, n in { "MouseEnter", "MouseLeave", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up", "MouseButton2Click", "InputBegan", "InputChanged", "InputEnded", "Focused", "FocusLost", "Changed" } do EVENTS[n] = true end
local GUI_OBJECTS = { Frame = true, TextLabel = true, TextButton = true, TextBox = true, ImageLabel = true, ImageButton = true, ScrollingFrame = true, ViewportFrame = true }
local DEFAULTS = {
    Visible = true, Text = "", LayoutOrder = 0, ZIndex = 1, Position = UDim2.new(), Size = UDim2.new(), AnchorPoint = Vector2.zero, Value = 0,
    AbsoluteSize = Vector2.zero, AbsolutePosition = Vector2.zero, AbsoluteContentSize = Vector2.zero, Enabled = true, BackgroundColor3 = R.Color3.new(), Scale = 1,
}
local Instance, methods, props = {}, {}, setmetatable({}, { __mode = "k" })
local meta = {}
function Instance.new(class)
    local o = setmetatable({}, meta)
    props[o] = { ClassName = class, Name = class, kids = {}, signals = {} }
    return o
end
function meta.__index(o, k)
    local p = props[o]
    if methods[k] then return methods[k] end
    if EVENTS[k] then p.signals[k] = p.signals[k] or signal() return p.signals[k] end
    if p[k] ~= nil then return p[k] end
    for _, c in p.kids do if props[c].Name == k then return c end end
    if DEFAULTS[k] ~= nil then return DEFAULTS[k] end
    if k == "Parent" then return nil end
    error(("%s is not a valid member of %s %q"):format(tostring(k), p.ClassName, p.Name), 2)
end
function meta.__newindex(o, k, v)
    local p = props[o]
    if k == "Parent" then
        if p.dead and v then error("The Parent property is locked", 2) end
        if p.Parent then table.remove(props[p.Parent].kids, table.find(props[p.Parent].kids, o)) end
        if v then table.insert(props[v].kids, o) end
    end
    local old = p[k]
    p[k] = v
    if old ~= v and p.signals["=" .. k] then p.signals["=" .. k]:Fire() end
end
function methods.GetPropertyChangedSignal(o, k) local s = props[o].signals k = "=" .. k s[k] = s[k] or signal() return s[k] end
function methods.GetChildren(o) return table.clone(props[o].kids) end
function methods.GetDescendants(o)
    local out = {}
    for _, c in props[o].kids do table.insert(out, c) table.move(c:GetDescendants(), 1, 1e4, #out + 1, out) end
    return out
end
function methods.IsA(o, c)
    local n = props[o].ClassName
    return n == c or c == "GuiObject" and GUI_OBJECTS[n] == true or c == "GuiButton" and (n == "TextButton" or n == "ImageButton")
end
function methods.FindFirstChild(o, n, deep) for _, c in deep and o:GetDescendants() or props[o].kids do if props[c].Name == n then return c end end return nil end
function methods.FindFirstChildWhichIsA(o, n) for _, c in props[o].kids do if c:IsA(n) then return c end end return nil end
methods.FindFirstChildOfClass = methods.FindFirstChildWhichIsA
function methods.GetAttribute() return nil end
function methods.CaptureFocus() end
function methods.Destroy(o)
    o.Parent = nil
    props[o].dead = true
    for _, c in table.clone(props[o].kids) do c:Destroy() end
end
function methods.ClearAllChildren(o) for _, c in table.clone(props[o].kids) do c:Destroy() end end
function methods.Clone(o)
    local n = Instance.new(props[o].ClassName)
    for k, v in props[o] do if k ~= "kids" and k ~= "signals" and k ~= "Parent" and k ~= "dead" then props[n][k] = v end end
    for _, c in props[o].kids do c:Clone().Parent = n end
    return n
end
local function make(class, name, parent, extra)
    local o = Instance.new(class)
    o.Name = name
    for k, v in extra or {} do o[k] = v end
    o.Parent = parent
    return o
end

-- ---- fake game: o = { settings = false for a place without the game's settings window, height = screen height } ----
local function world(o)
    local W = { t = 0, logs = {}, queue = {}, assets = {} }
    local function resume(co, ...)
        local ok, wait = coroutine.resume(co, ...)
        if not ok then error(debug.traceback(co, tostring(wait)), 0) end
        if coroutine.status(co) ~= "dead" then table.insert(W.queue, { at = W.t + (wait or 0), co = co }) end
    end
    function W.step(secs) -- run everything due in the next secs seconds
        local stop = W.t + secs
        while true do
            local pick
            for i, q in W.queue do if q.at <= stop and (not pick or q.at < W.queue[pick].at) then pick = i end end
            if not pick then break end
            local q = table.remove(W.queue, pick)
            W.t = math.max(W.t, q.at)
            resume(q.co)
        end
        W.t = stop
    end
    local task = { wait = function(s) coroutine.yield(math.max(s or 0, 0.01)) end }
    function task.spawn(fn, ...) resume(coroutine.create(fn), ...) end
    function task.delay(s, fn) table.insert(W.queue, { at = W.t + s, co = coroutine.create(fn) }) end
    function task.defer(fn) task.delay(0, fn) end
    methods.WaitForChild = function(p, n, limit)
        local stop = W.t + (limit or 1e9)
        while not p:FindFirstChild(n) do
            if W.t >= stop then return nil end
            task.wait(0.1)
        end
        return p:FindFirstChild(n)
    end

    W.PG = Instance.new("PlayerGui")
    W.cam = make("Camera", "Camera", nil, { ViewportSize = Vector2.new(1600, o.height or 800) })
    if o.settings ~= false then
        local outer = make("Frame", "Outer", make("ScreenGui", "settings_new", W.PG))
        local title = make("Frame", "Title", outer)
        make("TextLabel", "Title", title)
        make("ImageButton", "Close", title)
        local cfg = make("Frame", "Configuration", make("Frame", "SettingsList", make("Frame", "Inner", outer, { Size = UDim2.fromScale(1, 1) })))
        local toggle, slider, extra = make("Frame", "ToggleSetting", cfg), make("Frame", "SliderSetting", cfg), make("Frame", "ExtraSetting", cfg)
        for _, r in { toggle, slider, extra } do make("TextLabel", "Title", r) end
        make("ImageButton", "ImageButtonCircle", make("ImageButton", "SettingButton", toggle))
        local bar = make("Frame", "Bar", make("Frame", "SliderBar", slider))
        make("Frame", "UICircle", bar)
        make("Frame", "BarColor", bar)
        make("ImageButton", "SettingButton", extra)
    end
    W.UIS = make("UserInputService", "UIS", nil, { MouseEnabled = true, TouchEnabled = false, KeyboardEnabled = true })
    methods.IsKeyDown = function() return false end
    local player = make("Player", "Me", nil, { UserId = 1, DisplayName = "Me" })
    W.PG.Name, W.PG.Parent = "PlayerGui", player
    W.CoreGui = Instance.new("CoreGui")
    local services = {
        Players = { LocalPlayer = player }, UserInputService = W.UIS, HttpService = { JSONDecode = function() return { ["1"] = { Type = "spawn_unit", UnitId = "goku" } } end },
        TweenService = { Create = function(_, inst, _, goal) return { Play = function() for k, v in goal do inst[k] = v end end, Completed = signal() } end },
        ReplicatedStorage = Instance.new("ReplicatedStorage"), CoreGui = W.CoreGui, SoundService = Instance.new("SoundService"),
    }
    local listeners = {}
    W.Hub = {
        mode = "match", connections = {}, Game = { loader = function() return {} end, data = function() return {} end },
        Core = {
            config = {}, save_config = noop, paths = { macro = "macro", data = "data" },
            log = function(...) local s = {} for i, v in { ... } do s[i] = tostring(v) end table.insert(W.logs, table.concat(s, " ")) end,
            on = function(name, fn) listeners[name] = fn return function() listeners[name] = nil end end,
        },
    }
    function W.emit(name, ...) if listeners[name] then listeners[name](...) end end
    W.env = { ZenoHub = W.Hub }
    local env = {
        getgenv = function() return W.env end, task = task, Instance = Instance, script = {}, workspace = { CurrentCamera = W.cam, FindFirstChild = noop },
        game = { GetService = function(_, n) return services[n] or error("service " .. n) end }, require = function() error("no module") end,
        TweenInfo = { new = function() return {} end }, typeof = function(v) return props[v] and "Instance" or typeof(v) end,
        os = setmetatable({ clock = function() return W.t end }, { __index = os }),
        isfile = function() return false end, readfile = function() return "{}" end, writefile = noop, delfile = noop, getcustomasset = function(p) return p end,
    }
    for _, n in { "UDim2", "UDim", "Vector2", "Vector3", "Color3", "ColorSequence", "ColorSequenceKeypoint", "NumberSequence", "NumberSequenceKeypoint", "NumberRange", "Font", "Enum", "Rect", "CFrame" } do env[n] = R[n] end
    local function int(n) return math.floor((n or 0) + 0.5) end -- Roblox takes a fraction of a pixel, Lune refuses it
    env.UDim2 = setmetatable({
        fromOffset = function(x, y) return UDim2.fromOffset(int(x), int(y)) end,
        new = function(a, b, c, d) return UDim2.new(a or 0, int(b), c or 0, int(d)) end,
    }, { __index = UDim2 })
    function W.run(file)
        local fn = luau.load(fs.readFile("src/" .. file):gsub("\r\n", "\n"), { debugName = file, environment = env })
        local out
        task.spawn(function() out = fn(W.Hub) end)
        for _ = 1, 400 do
            if out then break end
            W.step(0.1)
        end
        return assert(out, file .. " never finished loading"), W.t
    end
    function W.window()
        local ui, took = W.run("native_ui.lua")
        W.Hub.UI = { Library = ui.Library, Window = ui.Window, Tabs = {} }
        return ui.Library, ui.Window, took
    end
    function W.listening() -- connections on things that outlive the window
        local n = 0
        for _, x in { W.UIS, W.cam } do for _, s in props[x].signals do n += s:count() end end
        return n
    end
    function W.mouse(event, x, y, kind)
        W.UIS[event]:Fire({ UserInputType = Enum.UserInputType[kind or "MouseMovement"], Position = R.Vector3.new(x, y, 0) }, false)
    end
    function W.logged(text) for _, l in W.logs do if l:find(text, 1, true) then return true end end return false end
    return W
end
local function find(root, class, key, value) for _, d in root:GetDescendants() do if d:IsA(class) and d[key] == value then return d end end return nil end
local function press(x, y) return { UserInputType = Enum.UserInputType.MouseButton1, Position = R.Vector3.new(x, y, 0) } end

local cases = {}
local function case(name, fn) table.insert(cases, { name, fn }) end
local function near(a, b, what) assert(math.abs(a - b) < 0.6, ("%s: %s, expected %s"):format(what, tostring(a), tostring(b))) end

case("box heights: right at every screen height, and again after the scale changes", function()
    local W = world({ height = 1600 }) -- scale 2
    local _, Window = W.window()
    local tab = Window:AddTab("One")
    local group, page = tab:AddLeftGroupbox("Group"), tab:AddRightTabbox():AddTab("Page")
    local capped = tab:AddLeftGroupbox("Capped")
    capped.MaxHeight = 100
    for _, b in { group, page, capped } do
        b.Body.UIListLayout.AbsoluteContentSize = Vector2.new(0, 400)
        b:_fit()
    end
    near(group.Body.Size.Y.Offset, 204, "groupbox at scale 2")
    near(page.Body.Size.Y.Offset, 204, "tabbox page at scale 2")
    near(capped.Body.Size.Y.Offset, 100, "capped box")
    assert(capped.Body.ScrollingEnabled and not page.Body.ScrollingEnabled, "only the capped box scrolls")
    W.cam.ViewportSize = Vector2.new(1600, 800)
    W.step(0.5)
    near(group.Body.Size.Y.Offset, 404, "groupbox back at scale 1")
    near(page.Body.Size.Y.Offset, 404, "tabbox page back at scale 1")
end)

case("text box: an unchanged setting does not fire, a changed one does, 'then Enter' only on Enter", function()
    local W = world({})
    local lib, Window = W.window()
    local box, fired = Window:AddTab("One"):AddLeftGroupbox("Box"), {}
    box:AddInput("Url", { Text = "Url", Default = "a", Finished = true, Callback = function(v) table.insert(fired, v) end })
    box:AddInput("New", { Text = "New", Default = "", Placeholder = "name, then Enter", Finished = true, Callback = function(v) table.insert(fired, "new " .. v) end })
    local function leave(id, text, enter)
        local tb = lib.Options[id].Row:FindFirstChildWhichIsA("TextBox")
        tb.Text = text
        tb.FocusLost:Fire(enter)
    end
    leave("Url", "a", false)
    assert(#fired == 0, "fired without a change")
    leave("Url", "b", false)
    assert(fired[1] == "b" and lib.Options.Url.Value == "b", "a setting typed without Enter was lost")
    leave("Url", "b", true)
    assert(#fired == 2, "Enter did not fire")
    leave("New", "half", false)
    assert(#fired == 2, "a click elsewhere created it")
    leave("New", "whole", true)
    assert(fired[3] == "new whole", "Enter did not create it")
end)

case("no settings window: a plain hub after the wait, with every widget", function()
    local W = world({ settings = false })
    local lib, Window, took = W.window()
    assert(took > 23 and took < 30, "the other modules waited " .. took .. " s")
    assert(W.logged("settings window is missing"), "not logged")
    local box, got = Window:AddTab("One"):AddLeftGroupbox("Box"), {}
    box:AddToggle("T", { Text = "T", Callback = function(v) got.t = v end })
    box:AddSlider("S", { Text = "S", Min = 0, Max = 10, Callback = function(v) got.s = v end })
    box:AddDropdown("D", { Text = "D", Values = { "x" } })
    box:AddInput("I", { Text = "I", Finished = true })
    box:AddButton({ Text = "B", Func = noop })
    lib.Toggles.T.Row.SettingButton.MouseButton1Click:Fire()
    lib.Options.S:SetValue(4)
    assert(got.t == true and got.s == 4, "a widget did not work")
    assert(lib:IsShown(), "not shown")
    find(Window.MainFrame, "TextButton", "Name", "Close").MouseButton1Click:Fire()
    assert(not lib:IsShown(), "the close button did nothing")
end)

case("tooltip stays on the screen", function()
    local W = world({})
    local lib, Window = W.window()
    lib.ScreenGui.AbsoluteSize = Vector2.new(1600, 800)
    Window:AddTab("One"):AddLeftGroupbox("Box"):AddToggle("T", { Text = "T", Tooltip = "Explains it." })
    lib.Toggles.T.Row.MouseEnter:Fire()
    local tip = assert(find(lib.ScreenGui, "TextLabel", "Text", "Explains it."), "no tooltip")
    W.mouse("InputChanged", 200, 100)
    near(tip.Position.X.Offset, 214, "right of the pointer")
    tip.AbsoluteSize = Vector2.new(320, 60) -- measured only after it was shown
    W.mouse("InputChanged", 1500, 790)
    near(tip.Position.X.Offset, 1500 - 320 - 14, "flipped to the left")
    near(tip.Position.Y.Offset, 800 - 24 - 60, "above the bottom")
    W.mouse("InputChanged", 1200, 100)
    tip.AbsoluteSize = Vector2.new(390, 60)
    near(tip.Position.X.Offset, 1200 - 390 - 14, "placed again when its size changes")
end)

case("search finds an order list by its box title, and the key picker", function()
    local W = world({})
    local lib, Window = W.window()
    local tab = Window:AddTab("One")
    local list = Instance.new("Frame")
    tab:AddLeftGroupbox("Modifier Priority"):AddUIPassthrough("ModList", { Instance = list, Height = 50 })
    tab:AddLeftGroupbox("Window"):AddLabel("Menu key"):AddKeyPicker("MenuKey", { Default = "RightControl", Text = "Toggle UI" })
    local searchBox = find(lib.ScreenGui, "TextBox", "Name", "Search")
    local panel = find(lib.ScreenGui, "Frame", "Name", "Panel")
    searchBox.Text = "modifier"
    W.step(0.5)
    assert(panel.Visible and table.find(panel:GetDescendants(), list), "order list not found")
    searchBox.Text = "keybind"
    W.step(0.5)
    assert(find(panel, "TextLabel", "Text", "Menu key"), "key picker not found")
    searchBox.Text = ""
    assert(list.Parent.Parent == tab.Groupboxes["Modifier Priority"].Body, "the list did not go back")
end)

case("a whole-tab page leaves out boxes a module has hidden", function()
    local W = world({})
    local lib, Window = W.window()
    local tab = Window:AddTab("One")
    for _, n in { "Shown", "Gone" } do tab:AddLeftGroupbox(n):AddToggle(n, { Text = n }) end
    tab.Groupboxes.Gone:SetVisible(false)
    lib:ShowSettings("All", nil, { { tab = "One" } })
    local panel = find(lib.ScreenGui, "Frame", "Name", "Panel")
    assert(find(panel, "TextLabel", "Text", "Shown") and not find(panel, "TextLabel", "Text", "Gone"), "wrong rows")
end)

case("a switch says ON or OFF, and a slider says Off where its hint says 0 = off", function()
    local W = world({})
    local lib, Window = W.window()
    local box = Window:AddTab("One"):AddLeftGroupbox("Box")
    box:AddToggle("T", { Text = "T" })
    local pill = lib.Toggles.T.Row.SettingButton
    assert(find(pill, "TextLabel", "Text", "OFF"), "no OFF")
    pill.MouseButton1Click:Fire()
    assert(lib.Toggles.T.Value and find(pill, "TextLabel", "Text", "ON"), "no ON")
    box:AddSlider("A", { Text = "A", Min = 0, Max = 10, Default = 0, Suffix = " s", Tooltip = "Leaves after this long. 0 = off." })
    box:AddSlider("B", { Text = "B", Min = 0, Max = 10, Default = 0, Suffix = " s", Tooltip = "Starts from wave 1." })
    assert(find(lib.Options.A.Row, "TextBox", "Text", "Off"), "A has no Off")
    assert(find(lib.Options.B.Row, "TextBox", "Text", "0 s"), "B lost its number")
    lib.Options.A:SetValue(3)
    assert(find(lib.Options.A.Row, "TextBox", "Text", "3 s"), "A kept the word")
end)

case("sliders share one drag handler and save once, on release", function()
    local W = world({})
    local lib, Window = W.window()
    local box, before, fired = Window:AddTab("One"):AddLeftGroupbox("Box"), W.listening(), {}
    for i = 1, 5 do box:AddSlider("S" .. i, { Text = "S", Min = 0, Max = 100, Callback = function(v) table.insert(fired, i .. "=" .. v) end }) end
    assert(W.listening() == before, "a slider added a global connection")
    local sb = lib.Options.S2.Row.SliderBar
    sb.Bar.AbsoluteSize, find(sb, "TextBox", "ClearTextOnFocus", false).AbsolutePosition = Vector2.new(100, 5), Vector2.new(500, 0)
    sb.InputBegan:Fire(press(10, 0))
    W.mouse("InputChanged", 30, 0)
    W.mouse("InputChanged", 60, 0)
    assert(#fired == 0, "saved during the drag")
    W.mouse("InputEnded", 60, 0, "MouseButton1")
    assert(#fired == 1 and fired[1] == "2=60", table.concat(fired, " "))
    W.mouse("InputChanged", 90, 0)
    assert(lib.Options.S2.Value == 60, "still dragging after the release")
end)

case("slider: a unit that does not fit beside the largest value is left out", function()
    local W = world({})
    local lib, Window = W.window()
    local box = Window:AddTab("One"):AddLeftGroupbox("Box")
    box:AddSlider("Short", { Text = "S", Min = 0, Max = 100, Default = 50, Suffix = "%" })
    box:AddSlider("Long", { Text = "L", Min = 0, Max = 1000000, Default = 50, Suffix = " gold" })
    local function shown(id) return lib.Options[id].Row.SliderBar:FindFirstChildWhichIsA("TextBox").Text end
    assert(shown("Short") == "50%" and shown("Long") == "50", shown("Short") .. " / " .. shown("Long"))
end)

case("Unload after Hub.unload cleared the hub: no window and no connection left", function()
    local W = world({})
    local lib, Window = W.window()
    Window:AddTab("One"):AddLeftGroupbox("Box"):AddSlider("S", { Text = "S" })
    W.step(3) -- the hand-drawn launcher
    assert(W.PG:FindFirstChild("ZenoLauncher"), "no launcher")
    local before = W.listening()
    W.PG.ZenoLauncher:Destroy()
    W.step(3)
    assert(W.listening() == before, "every rebuilt launcher leaves a connection")
    W.env.ZenoHub = nil
    lib:Unload()
    assert(W.listening() == 0, W.listening() .. " connections left")
    assert(not W.PG:FindFirstChild("ZenoWindow") and not W.PG:FindFirstChild("ZenoLauncher"), "a window is left")
    W.step(5)
end)

case("the launcher is not rebuilt while the game's column has nothing to copy, and moves there when it has", function()
    local W = world({})
    W.window()
    W.step(2)
    local solo = W.PG.ZenoLauncher
    local col = make("Frame", "Buttons", make("ScreenGui", "LeftUI_test", W.PG))
    W.step(5)
    assert(W.PG:FindFirstChild("ZenoLauncher") == solo, "rebuilt every second")
    make("ImageButton", "Servers", col)
    W.step(2)
    assert(col:FindFirstChild("ZenoHubButton") and not W.PG:FindFirstChild("ZenoLauncher"), "did not move to the column")
end)

case("a missing banner is logged and the rest of the look stays", function()
    local W = world({})
    W.window()
    assert(W.logged("ERROR ui part banner"), "not logged")
    assert(W.PG.ZenoWindow:FindFirstChild("GlowHolder") and W.PG.ZenoWindow.Shell.Inner:FindFirstChildWhichIsA("UIGradient"), "glow or body missing")
end)

case("Studio: a picture that was not ready is tried again, and a new macro reaches the Macro tab", function()
    local W = world({})
    W.window()
    local ready, asked, synced = false, 0, 0
    W.Hub.Game.loader = function() return { load_client_service = function() return { make_unit_frame = function()
        asked += 1
        local f = Instance.new("ImageButton")
        make("Model", ready and "unit" or "unselected_unit", make("WorldModel", "WorldModel", make("ViewportFrame", "View", f)))
        return f
    end } end } end
    W.Hub.UIKit = W.run("uikit.lua")
    W.Hub.Core.config.macro = { file = "m" }
    W.Hub.Macro = { list = function() return { "m" } end, refreshUI = function() synced += 1 end }
    local Studio = W.run("studio.lua")
    assert(asked == 0, "drew pictures before it was opened")
    Studio.open("Run")
    Studio.refresh()
    assert(asked == 1, asked .. " tries within one moment")
    ready = true
    W.step(11)
    Studio.refresh()
    assert(asked == 2 and W.logged("arrived late"), "the picture was never tried again")
    Studio.refresh()
    assert(asked == 2, "a drawn picture is built again")
    Studio.open("Macros")
    local gui = props[W.CoreGui].kids[1]
    local del
    for _, d in gui:GetDescendants() do if d:IsA("TextButton") and d.Size == UDim2.fromOffset(26, 22) then del = d end end
    del.MouseButton1Click:Fire()
    assert(synced == 0, "deleted on the first click")
    del.MouseButton1Click:Fire()
    assert(synced == 1, "the Macro tab was not told")
    Studio.close()
    W.emit("run_finished", { victory = true })
end)

for _, c in cases do
    local ok, err = xpcall(c[2], function(e) return tostring(e) .. "\n" .. debug.traceback() end)
    if not ok then
        print("FAILED: " .. c[1] .. "\n" .. err)
        process.exit(1)
    end
end
print("native_ui_test ok")

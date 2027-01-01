-- Match flow (Game tab): auto vote start, auto wave skip, next / replay / lobby after game_finished, anti-AFK.
-- Options live in Core.config.auto (hub.json) so they survive every teleport without a SaveManager config.
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local LP = game:GetService("Players").LocalPlayer
local VirtualUser = game:GetService("VirtualUser")
local env = getgenv()

local cfg = Core.config.auto or {}
Core.config.auto = cfg
cfg.finish = nil -- replaced by the next/replay/lobby toggles
cfg.vote_start = nil -- no toggle any more: always on (Core.config.advanced.votestart = false is the kill switch)
local defaults = {
    wave_skip = false,
    skip_stop = 0,
    skip_types = {},
    next = false,
    replay = false,
    lobby = false,
    finish_delay = 3,
    anti_afk = true,
    load_failsafe = true,
    load_timeout = 60,
    vote_lose = false,
    lose_hp = 30,
    lose_wave = 1,
    lose_at = false,
    lose_at_wave = 40,
}
for k, v in defaults do
    if cfg[k] == nil then
        cfg[k] = v
    end
end

local function alive()
    return env.ZenoHub == Hub
end
local function call(name, ...)
    local ok, res = pcall(Game.invoke, name, ...)
    if not ok then
        Core.log("ERROR", name, res)
    end
    return ok, res
end

local Match = {}

-- UI
local Tabs = Hub.UI and Hub.UI.Tabs
if Tabs then
    local function set(key)
        return function(v)
            cfg[key] = v
            Core.save_config()
        end
    end
    local play = Tabs.Game:AddLeftGroupbox("Gameplay", "gamepad-2")
    local loseHp, loseWave
    local function showLose(on)
        if loseHp then
            loseHp:SetVisible(on)
            loseWave:SetVisible(on)
        end
    end
    play:AddToggle("AutoVoteLose", {
        Text = "Auto Vote to Lose",
        Tooltip = "Votes to lose a match that is clearly lost. Skipped where a loss forfeits rewards (Cycle, Relic, Takedown, Stadium, Summer Hunt, Dungeon).",
        Default = cfg.vote_lose,
        Callback = function(v)
            cfg.vote_lose = v
            Core.save_config()
            showLose(v)
        end,
    })
    loseHp = play:AddSlider(
        "LoseHp",
        { Text = "Vote when Base HP under", Default = cfg.lose_hp, Min = 5, Max = 80, Rounding = 0, Suffix = "%", Callback = set("lose_hp") }
    )
    loseWave = play:AddSlider(
        "LoseWave",
        {
            Text = "Not before Wave",
            Suffix = " wave",
            Default = cfg.lose_wave,
            Min = 1,
            Max = 100,
            Rounding = 0,
            Callback = set("lose_wave"),
        }
    )
    showLose(cfg.vote_lose)
    local loseAt
    play:AddToggle("LoseAt", {
        Text = "Lose at Wave",
        Tooltip = "Infinite only: votes to lose at the wave below.",
        Default = cfg.lose_at,
        Callback = function(v)
            cfg.lose_at = v
            Core.save_config()
            if loseAt then
                loseAt:SetVisible(v)
            end
        end,
    })
    loseAt = play:AddSlider(
        "LoseAtWave",
        { Text = "Lose at", Suffix = " wave", Default = cfg.lose_at_wave, Min = 1, Max = 200, Rounding = 0, Callback = set("lose_at_wave") }
    )
    loseAt:SetVisible(cfg.lose_at)
    local skip = Tabs.Game:AddLeftGroupbox("Auto Skip Wave", "fast-forward")
    skip:AddToggle("AutoWaveSkip", {
        Text = "Auto Skip Wave",
        Tooltip = "Turns on the game's own Auto Skip Wave setting and votes skip.",
        Default = cfg.wave_skip,
        Callback = function(v)
            set("wave_skip")(v)
            if Match.skipChanged then
                Match.skipChanged()
            end
        end,
    })
    skip:AddSlider(
        "AutoSkipStop",
        {
            Text = "Stop Skip at Wave",
            Tooltip = "Turns Auto Skip off from this wave on. 0 = off.",
            Default = cfg.skip_stop,
            Min = 0,
            Max = 100,
            Rounding = 0,
            Callback = set("skip_stop"),
        }
    )
    skip:AddDropdown(
        "AutoSkipTypes",
        {
            Text = "Select Stage Type",
            Tooltip = "Where Stop Skip at Wave applies. None selected = every stage.",
            Values = (function()
                local v = table.clone(Game.STAGE_TYPES)
                table.insert(v, "Tournament")
                return v
            end)(),
            Multi = true,
            Default = Core.keys(cfg.skip_types),
            Callback = set("skip_types"),
        }
    )
    local fin = Tabs.Game:AddRightGroupbox("Game Finished", "flag")
    fin:AddLabel(
        "Returns to the lobby unless Next or Replay is on. Cycle, Takedown, Stadium, Summer Hunt, Relic Farm, Dungeon, a party follower and Misty Village take over when active.",
        true
    )
    fin:AddToggle("AutoNext", { Text = "Auto Next", Default = cfg.next, Callback = set("next") })
    fin:AddToggle("AutoReplay", { Text = "Auto Replay", Default = cfg.replay, Callback = set("replay") })
    fin:AddToggle("AutoLobby", { Text = "Auto Return Lobby", Default = cfg.lobby, Callback = set("lobby") })
    fin:AddSlider(
        "AutoFinishDelay",
        { Text = "Delay", Default = cfg.finish_delay, Min = 0, Max = 30, Rounding = 0, Suffix = " s", Callback = set("finish_delay") }
    )
    local secure = Tabs.Misc:AddLeftGroupbox("Character", "shield")
    Hub.SecureBox = secure -- src/misc.lua adds Walk To Units here
    secure:AddToggle("AntiAfk", { Text = "Anti-AFK", Default = cfg.anti_afk, Callback = set("anti_afk") })
    local fsBox = Tabs.Settings and Tabs.Settings:AddLeftGroupbox("Reconnect", "life-buoy") or secure
    Hub.ReconnectBox = fsBox -- src/misc.lua adds Auto Rejoin here
    fsBox:AddToggle(
        "LoadFailsafe",
        {
            Text = "Loading Failsafe",
            Tooltip = "If the game's loading screen stays up for the time below, teleport to the lobby.",
            Default = cfg.load_failsafe,
            Callback = set("load_failsafe"),
        }
    )
    fsBox:AddSlider(
        "LoadTimeout",
        {
            Text = "Loading Timeout",
            Default = cfg.load_timeout,
            Min = 30,
            Max = 300,
            Rounding = 0,
            Suffix = " s",
            Callback = set("load_timeout"),
        }
    )
end

-- Loading failsafe: the game's own PlayerGui.Loading screen stuck up means the teleport or spawn hung (seen
-- 2026-10-26: dungeon room loaded, no character, screen never closed). TeleportService works whatever the
-- server is doing, unlike the teleport_back_to_lobby remote. Retries after another full timeout.
local LOBBY_PLACE = 8304191830
local TeleportService = game:GetService("TeleportService")
task.spawn(function()
    local pg = LP:WaitForChild("PlayerGui")
    local since
    while alive() do
        task.wait(1)
        local gui = pg:FindFirstChild("Loading")
        if cfg.load_failsafe and gui and gui.Enabled then
            since = since or os.clock()
            if os.clock() - since >= cfg.load_timeout then
                since = os.clock()
                Core.log("loading failsafe: loading screen up for", cfg.load_timeout, "s, teleporting to the lobby")
                Core.save_config() -- before the teleport (OnTeleport does not fire)
                local ok, err = pcall(TeleportService.Teleport, TeleportService, LOBBY_PLACE)
                if not ok then
                    Core.log("ERROR loading failsafe:", err)
                end
            end
        else
            since = nil
        end
    end
end)

table.insert(
    Hub.connections,
    LP.Idled:Connect(function()
        if not cfg.anti_afk then
            return
        end
        Match.afkClick = os.clock() -- Black Screen toggles on a right-click: not on this one
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
)

if Hub.mode ~= "match" then
    return Match
end

-- Same checks the game's end screen uses to show its Next / Replay buttons.
local function can_next(victory)
    local L = Game.loader()
    local ld = L.LevelData
    return ld._is_actual_storymode and victory and L.load_core_service(script, "ProgressionServiceCore").get_next_story_level(ld.id) ~= nil
end
-- True when this match is a Misty Tower floor and the floor above it exists (the game shows "Next Floor" only then).
local function next_tower_floor()
    local L = Game.loader()
    local ok, E = pcall(L.load_core_service, script, "EventTowerServiceCore")
    if not ok or not E then
        return false
    end
    local ok2, world, floor = pcall(E.get_floor_of_level, L.LevelData)
    return ok2 and floor and E.get_floor_level_id(world, floor + 1) ~= nil or false
end
local function can_replay(victory)
    local L = Game.loader()
    local ld = L.LevelData
    -- shortcut: portals, contracts, dungeons and infinite tower need a pick UI; skipped until their own chats.
    if ld._is_map_or_portal_level or ld._dungeon_run or ld._gamemode == "infinite_tower" then
        return false
    end
    if ld._is_actual_storymode and victory then
        return true
    end
    return Game.data("GameplaySettings").REPLAY_GAMEMODES[ld._gamemode]
        or L.load_core_service(script, "LevelServiceCore").level_can_replay(ld, victory)
end

-- Ordered list of finish calls that are enabled and available; each is a fallback for the one before.
local function build_chain(victory)
    -- Lobby tab: a selected summon target just became featured, so skip replay / next and go summon.
    if Hub.Lobby then
        local ok, want = pcall(Hub.Lobby.want_lobby)
        if ok and want then
            return { { "teleport_back_to_lobby" } }
        end
    end
    -- Cycle Farmer: the step has its wins, back to the lobby for the next one.
    if Hub.Cycle and Hub.Cycle.want_lobby() then
        return { { "teleport_back_to_lobby" } }
    end
    -- Summer multi farm, member account: the party owner picks Replay / Lobby (only the owner gets the buttons), the party follows.
    if Hub.Summer and Hub.Summer.member() then
        return {}
    end
    -- Party farming, follower account: the host picks Replay / next portal and the party follows; a refused call would only fall through to Lobby.
    if Hub.Party and Hub.Party.following() then
        return {}
    end
    -- Relic Farm: a farm run ends in the lobby, where the inventory is read and the next stage chosen.
    if Hub.Relics and Hub.Relics.want_lobby() then
        return { { "teleport_back_to_lobby" } }
    end
    -- A cleared Daily Challenge pays next to nothing again (31 replays in a week: 360 gems for 650 minutes); a lost one is replayed.
    if victory and Game.loader().LevelData.id == "__DAILY_CHALLENGE" then
        return { { "teleport_back_to_lobby" } }
    end
    -- Takedown Farm: lobby once the unit is done (the next unit needs another team), else replay the infinite stage.
    if Hub.Takedown and Hub.Takedown.piloting() then
        if Hub.Takedown.goalMet() then
            return { { "teleport_back_to_lobby" } }
        end
        return { { "set_game_finished_vote", "replay" }, { "teleport_back_to_lobby" } }
    end
    -- Use Matchmaking on for this stage's joiner: new players through Find Match, or the lobby queue; never a replay with the same ones.
    if Hub.Joiner and Hub.Joiner.find_match then
        local ok, how = pcall(Hub.Joiner.find_match, victory)
        if not ok then
            Core.log("ERROR find match check:", how)
        elseif how then
            local chain = { { "teleport_back_to_lobby" } }
            if how == "queue" then
                table.insert(chain, 1, { "request_matchmaking" })
            end
            return chain
        end
    end
    -- Summer Hunt: the hour changed, so the next weather may need another team (src/summer.lua).
    if Hub.Summer and Hub.Summer.want_lobby() then
        return { { "teleport_back_to_lobby" } }
    end
    local chain = {}
    local function check(fn)
        local ok, res = pcall(fn, victory)
        if not ok then
            Core.log("ERROR finish check:", res)
        end
        return ok and res
    end
    -- Stadium Auto Play: the end screen's Next Floor / Replay is the replay vote; the lobby when it is refused (src/stadium.lua).
    if Hub.Stadium and Hub.Stadium.piloting() then
        if check(can_replay) then
            table.insert(chain, { "set_game_finished_vote", "replay" })
        end
        table.insert(chain, { "teleport_back_to_lobby" })
        return chain
    end
    -- Auto Summer Hunt: replay, and the lobby when that is refused, regardless of the Next / Replay / Lobby toggles.
    if Hub.Summer and Hub.Summer.piloting() then
        if check(can_replay) then
            table.insert(chain, { "set_game_finished_vote", "replay" })
        end
        table.insert(chain, { "teleport_back_to_lobby" })
        return chain
    end
    if cfg.next and check(can_next) then
        table.insert(chain, { "set_game_finished_vote", "next_story" })
    end
    -- Infinity Mansion: the end screen's "Next Room" button calls this with no arguments (spied live 2026-11-05).
    -- shortcut: on a loss the button is the retry ("NextRetry"); assumed to be the same call, UNVERIFIED (no loss tested).
    if Game.loader().LevelData._gamemode == "infinite_tower" and (victory and cfg.next or not victory and cfg.replay) then
        -- A group's room is replayed by vote, as the game's own button does.
        local okg, room = pcall(function()
            return Game.loader()
                .load_core_service(script, "InfiniteTowerServiceCore")
                .get_group_replay_room(Game.loader().LevelData, victory)
        end)
        table.insert(chain, okg and room and { "set_game_finished_vote", "replay" } or { "request_start_infinite_tower_from_game" })
    end
    -- Misty Tower: the end screen's "Next Floor" button is the replay vote (EventTowerServiceCore, read from the client code), so Auto Next sends it too
    -- while a next floor exists. Before this only Auto Replay moved up the floors (friends' report, 2026-12-06).
    if (cfg.replay or (cfg.next and victory and next_tower_floor())) and check(can_replay) then
        table.insert(chain, { "set_game_finished_vote", "replay" })
    end
    -- Portals: the game's end screen asks you to pick the next portal ("Pick Next Portal"); the Joiner's Select Portal list does that.
    if cfg.replay and Hub.Joiner then
        local ok, uuid = pcall(Hub.Joiner.next_portal)
        if ok and uuid then
            table.insert(chain, { "set_game_finished_vote", "replay", { item_uuid = uuid } })
        end
    end
    -- Lobby is the default: when Auto Return Lobby is on, or nothing above applied (no Next / Replay on, or none available), so a match never sits on the results screen.
    if cfg.lobby or #chain == 0 then
        table.insert(chain, { "teleport_back_to_lobby" })
    end
    return chain
end
function Match.finish_chain(victory)
    local ok, chain = pcall(build_chain, victory)
    if ok then
        return chain
    end
    Core.log("ERROR finish chain, going back to the lobby:", chain)
    return { { "teleport_back_to_lobby" } }
end

local s2c = game:GetService("ReplicatedStorage"):WaitForChild("endpoints"):WaitForChild("server_to_client")

table.insert(
    Hub.connections,
    s2c:WaitForChild("game_finished").OnClientEvent:Connect(function(result)
        local victory = type(result) == "table" and result.victory
        Core.emit("game_finished", result)
        -- A dungeon run ends its own matches (src/dungeon.lua): shop / shrine / chest first, then the next room.
        if Hub.Dungeon and Hub.Dungeon.owns_finish() then
            return Core.log("game_finished: dungeon module takes over")
        end
        local chain = Match.finish_chain(victory)
        Core.log("game_finished victory:", victory, "chain:", #chain)
        if #chain == 0 then
            return
        end
        -- Replay pressed by hand while the hub still waits: the new match must not be left. GameFinished can rise a moment after the event.
        local gf = workspace:FindFirstChild("_DATA") and workspace._DATA:FindFirstChild("GameFinished")
        local up = gf ~= nil and gf.Value
        local upConn = gf and gf.Changed:Connect(function(v)
            up = up or v
        end)
        local function restarted()
            return up and not gf.Value
        end
        task.delay(cfg.finish_delay, function()
            -- Misty Village Day win: the Village Shop is only open on this screen, so its purchases are made before anything replays or leaves (src/misty.lua).
            if Hub.Misty and Hub.Misty.hold then
                local ok, err = pcall(Hub.Misty.hold, victory)
                if not ok then
                    Core.log("ERROR misty hold", err)
                end
            end
            -- Stadium results screen: Use Boosts / Don't Use must be picked before Next Floor works (src/stadium.lua).
            if Hub.Stadium and Hub.Stadium.piloting() and Hub.Stadium.settleBoosts then
                local ok, err = pcall(Hub.Stadium.settleBoosts)
                if not ok then
                    Core.log("ERROR stadium boosts", err)
                end
            end
            -- Teleports happen from here: persist state first (OnTeleport does not fire).
            if upConn then
                upConn:Disconnect()
            end
            if restarted() then
                return Core.log("finish: a new match is running already")
            end
            cfg.runs = (cfg.runs or 0) + 1
            Core.save_config()
            -- A call that does not teleport within 15 s falls through to the next one.
            for _, a in chain do
                if not alive() or restarted() then
                    return
                end
                Core.log("finish", a[1], a[2] or "", "run", cfg.runs)
                local was = gf and gf.Value
                if a[1] == "request_matchmaking" then
                    local ok, res = pcall(Hub.Joiner.queue_again)
                    if ok and res then
                        return
                    end
                    Core.log(ok and "finish: no match found, back to the lobby" or "ERROR find match", ok and "" or res)
                    continue
                end
                call(table.unpack(a))
                for _ = 1, 15 do
                    task.wait(1)
                    -- Seamless replay (Summer 2026): the match restarts in place, so GameFinished drops; do not fall through.
                    if was and not gf.Value then
                        return Core.log("finish: match restarted in place")
                    end
                end
            end
        end)
    end)
)

-- Auto Skip: the game's own setting does the voting (it kept voting with our votes off), so the stop wave
-- turns that setting off for the rest of the match; it is turned back on at the next match load.
-- LevelData can still be nil right after a teleport (a dungeon room: the module crashed here and vote start, skip and the finish chain never ran), so it is read lazily.
local function tournament()
    local ld = Game.loader().LevelData
    return ld ~= nil and ld._tournament ~= nil
end
local function stageNow()
    local ok, t = pcall(function()
        return Game.stage(Game.loader().LevelData)
    end)
    return ok and t or nil
end
local function anyTicked()
    for _, v in cfg.skip_types do
        if v then
            return true
        end
    end
    return false
end
if cfg.skip_stop > 0 then -- one line per match, so a stop that never fires can be traced (user, 2026-11-29: tournaments)
    task.delay(10, function()
        Core.log(
            "auto skip stop: type",
            tostring(stageNow()),
            "ticked",
            tostring(anyTicked()),
            "tournament",
            tostring(pcall(tournament) and tournament()),
            "stop wave",
            cfg.skip_stop,
            "auto skip on",
            tostring(cfg.wave_skip)
        )
    end)
end
local function skipStopped()
    if cfg.skip_stop <= 0 or workspace._wave_num.Value < cfg.skip_stop then
        return false
    end
    if not anyTicked() then
        return true
    end -- no stage type ticked = every stage
    -- Tournament (user, 2026-11-29): the game flags it with LevelData._tournament; Game.stage keeps its world's type, so macros and Auto Play
    -- settings saved for those stages still match, and the tick is checked here on its own.
    local st = stageNow()
    return (st and cfg.skip_types[st]) or (cfg.skip_types.Tournament and tournament()) or false
end
-- The profile is not readable in a match, so remember what this match already sent.
local sentSkip
local muted = {} -- skip vote handlers turned off by the stop (fallback below); back on when skipping starts again or the hub unloads
local function unmute()
    for _, c in muted do
        pcall(c.Enable, c)
    end
    table.clear(muted)
end
table.insert(Hub.connections, { Disconnect = unmute })
local function setGameSkip(on)
    if sentSkip == on then
        return
    end
    sentSkip = on
    if on then
        unmute()
    end
    -- Right after the match loads the server has no profile yet and errors; retry for up to 30 s.
    for _ = 1, 15 do
        if not alive() or sentSkip ~= on then
            return
        end
        if pcall(Game.invoke, "toggle_setting", "autoskip_waves", on) then
            Core.log("auto skip setting", on, "wave", workspace._wave_num.Value)
            if cfg.skip_ours ~= (on or nil) then
                cfg.skip_ours = on or nil
                Core.save_config()
            end -- the hub switched the game's setting on: it owes switching it off
            if not on then
                task.delay(3, function()
                    -- the game votes by itself while LocalPlayer._settings.autoskip_waves is on (its start_vote_wave_skip handler); if the setting did not
                    -- turn off (user: in a tournament it kept skipping), mute that handler for the rest of the match
                    local st = LP:FindFirstChild("_settings") and LP._settings:FindFirstChild("autoskip_waves")
                    if alive() and sentSkip == false and st and st.Value and getconnections then
                        -- ours goes quiet too: it only votes while not stopped anyway
                        local ok, cs = pcall(getconnections, s2c.start_vote_wave_skip.OnClientEvent)
                        for _, c in ok and cs or {} do
                            if pcall(c.Disable, c) then
                                table.insert(muted, c)
                            end
                        end
                        Core.log("auto skip: setting still on after the stop, skip votes muted (" .. #muted .. " handlers)")
                    end
                end)
            end
            return
        end
        task.wait(2)
    end
    Core.log("ERROR auto skip setting not accepted", on)
end
-- Auto Summer Hunt is one click (user, 2026-11-03): inside its Hunt the votes below run whatever the Game tab toggles say.
local function forced()
    return (Hub.Summer ~= nil and Hub.Summer.piloting())
        or (Hub.Takedown ~= nil and Hub.Takedown.piloting())
        or (Hub.Stadium ~= nil and Hub.Stadium.piloting())
end
local function skipOn()
    return cfg.wave_skip or forced()
end
-- Infinity Mansion's own Smart Skip (src/mansion.lua): the game's setting is off there and the hub votes.
local function smart()
    return Hub.Mansion ~= nil and Hub.Mansion.smartSkip()
end
if cfg.wave_skip and not skipStopped() then
    task.spawn(setGameSkip, true)
end
task.delay(3, function() -- Hub.Summer loads after this module
    if not alive() then
        return
    end
    if smart() then
        setGameSkip(false)
    elseif skipOn() then
        setGameSkip(not skipStopped())
    elseif cfg.skip_ours then
        setGameSkip(false)
    end -- left on by an earlier match (toggle off since, or a Hunt / Stadium run turned it on)
end)
function Match.skipChanged()
    if smart() then
        task.spawn(setGameSkip, false)
    elseif skipOn() then
        if not skipStopped() then
            task.spawn(setGameSkip, true)
        end
    elseif cfg.skip_ours then
        task.spawn(setGameSkip, false)
    end
end
table.insert(
    Hub.connections,
    workspace:WaitForChild("_wave_num").Changed:Connect(function()
        if smart() or skipOn() and skipStopped() then
            setGameSkip(false)
        -- Seamless replay restarts the wave counter in place; the stop wave turned the setting off, so turn it back on.
        elseif skipOn() and sentSkip == false and workspace._wave_num.Value <= 1 then
            setGameSkip(true)
        end
    end)
)
table.insert(
    Hub.connections,
    s2c:WaitForChild("start_vote_wave_skip").OnClientEvent:Connect(function()
        if smart() then
            local wave, most = workspace._wave_num.Value, 0
            while alive() and smart() and workspace._wave_num.Value == wave do
                local hp = 0
                for _, u in game:GetService("CollectionService"):GetTagged("pve_units") do
                    local h = u:FindFirstChildOfClass("Humanoid") -- _stats.health stays at its full value until the enemy is gone
                    hp += h and math.max(h.Health, 0) or 0
                end
                most = math.max(most, hp)
                if Hub.Mansion.maySkip(wave, hp, most) then
                    Core.log(("smart skip: wave %d, %.0f%% of its health left"):format(wave, most > 0 and hp / most * 100 or 0))
                    return call("vote_wave_skip")
                end
                task.wait(0.5)
            end
            return
        end
        if skipOn() and not skipStopped() then
            call("vote_wave_skip")
        end
    end)
)

-- Vote start: story auto-starts; other modes wait in "Vote start" until someone votes. Always on (Core.config.advanced.votestart = false turns it off).
-- The server errors on votes sent in the first seconds after load, so keep retrying until voting ends.
local function voteStartOn()
    local a = Core.config.advanced
    return not (type(a) == "table" and a.votestart == false)
end
task.spawn(function()
    local data = workspace:WaitForChild("_DATA", 30)
    local vf = data and data:WaitForChild("VoteStart", 10)
    vf = vf and vf:WaitForChild("VotingFinished", 10)
    if not vf then
        Core.log("ERROR vote start: VoteStart.VotingFinished not found, auto vote start is off this match")
    end
    local lastErr
    -- Keeps running after voting ends: a seamless replay resets VotingFinished in the same match.
    while alive() and vf do
        local ok, err = pcall(function() -- an error in another module's check must not end the votes for the rest of the visit
            if
                (voteStartOn() or forced())
                and not vf.Value
                and not (Hub.Stadium and Hub.Stadium.preStartBusy and Hub.Stadium.preStartBusy())
            then
                Game.invoke("vote_start")
            end
        end)
        if not ok and tostring(err) ~= lastErr then
            lastErr = tostring(err)
            Core.log("vote start refused:", lastErr)
        end
        task.wait(2)
    end
end)

-- Auto Vote to Lose (competitor parity, 2026-11-10): vote_lose_game(true) is what the game's own "Vote to Lose" button sends.
-- shortcut: the base HP dropping inside the last 10 s stands in for "enemies near the end"; add a lane-progress check if it votes too early.
local function baseHp()
    local fake = workspace:FindFirstChild("_BASES")
    fake = fake and fake:FindFirstChild("player")
    fake = fake and fake:FindFirstChild("base")
    fake = fake and fake:FindFirstChild("fake_unit")
    local hum = fake and fake:FindFirstChildOfClass("Humanoid")
    if hum and hum.MaxHealth > 0 then
        return hum.Health / hum.MaxHealth * 100
    end
end
-- A loss forfeits the rewards in these modes (the hub's own farms need the win), so the vote never fires there.
local function forfeits()
    if
        (Hub.Cycle and Hub.Cycle.active and Hub.Cycle.active())
        or (Hub.Relics and Hub.Relics.want_lobby())
        or (Hub.Takedown and Hub.Takedown.piloting())
        or (Hub.Stadium and Hub.Stadium.piloting())
        or (Hub.Summer and Hub.Summer.piloting())
    then
        return true
    end
    local ld = Game.loader().LevelData
    return ld == nil or ld._dungeon_run ~= nil
end
-- Lose at Wave will end this match: from which wave (Auto Leave at that wave or later would leave before the loss counts).
function Match.losesAt()
    return cfg.lose_at and stageNow() == "Infinite" and not forfeits() and cfg.lose_at_wave or nil
end
task.spawn(function()
    local data = workspace:WaitForChild("_DATA", 30)
    local started, finished = data and data:WaitForChild("GameStarted", 10), data and data:WaitForChild("GameFinished", 10)
    local samples, lastVote, lastErr = {}, -math.huge, nil
    while alive() and started and finished do
        task.wait(1)
        local ok, err = pcall(function()
            local now, wave = os.clock(), workspace._wave_num.Value
            if
                cfg.lose_at
                and wave >= cfg.lose_at_wave
                and started.Value
                and not finished.Value
                and now - lastVote > 30
                and stageNow() == "Infinite"
                and not forfeits()
            then
                lastVote = now
                Core.log("vote to lose: Lose at Wave", cfg.lose_at_wave, "reached, wave", wave)
                call("vote_lose_game", true)
                return
            end
            local hp = baseHp()
            if not hp then
                return
            end
            table.insert(samples, { now, hp })
            while now - samples[1][1] > 10 do
                table.remove(samples, 1)
            end
            if
                cfg.vote_lose
                and started.Value
                and not finished.Value
                and not forfeits()
                and hp > 0
                and hp < cfg.lose_hp
                and workspace._wave_num.Value >= cfg.lose_wave
                and samples[1][2] > hp
                and now - lastVote > 30
            then
                lastVote = now
                Core.log("vote to lose: base", math.floor(hp), "% wave", workspace._wave_num.Value)
                call("vote_lose_game", true)
            end
        end)
        if not ok and tostring(err) ~= lastErr then
            lastErr = tostring(err)
            Core.log("ERROR vote to lose:", lastErr)
        end
    end
end)

return Match

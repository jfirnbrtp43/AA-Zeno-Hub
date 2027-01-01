-- Joiners (Joiner tab): World, Legend, Raid, Challenge, Daily Challenge from lobby pads (docs/features/joiners.md).
-- Options live in Core.config.joiner (hub.json) so they apply after every teleport back to the lobby.
-- Pads (solo, friendsOnly) by default; each mode with a "Use Matchmaking" toggle goes through Joiner.matchmake instead (fills the game's captcha).
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local env = getgenv()

local cfg = Core.config.joiner or {}
Core.config.joiner = cfg
local defaults = {
    cooldown = 5,
    order = { "Challenge", "Daily Challenge", "Raid", "Legend", "Infinity Mansion", "World" },
    world = { enable = false, world = nil, act = "Act 1", hard = false, highest = false },
    legend = { enable = false, world = nil, stage = "Stage 1" },
    raid = { enable = false, world = nil, level = "Level 1" },
    artifact = { enable = false },
    challenge = { enable = false, rewards = {}, done = nil },
    daily = { enable = false, done = nil },
    mansion = { enable = false, hard = false },
    portal = { enable = false, portals = {}, order = "Lowest Tier First", min = 1, max = 5, highFrom = 6, lanes = true, skip = {} },
    relics = { enable = false },
    takedown = { enable = false }, -- src/takedown.lua owns the rest of this table
    misty = { enable = false, stage = "Night First", fallback = true, leave = true, idol = true, idolSlot = 6, skip = { high_cost = true } }, -- skip: ignored modifier families
    tower = { enable = false, replay = false, floor = 1 },
    paused = false, -- Pause Joiners: no new match is started by any joiner path; lobby jobs and running matches go on
    team = {}, -- mode key -> team slot "1".."6" loaded before that joiner starts (Team Equipper)
}
-- Tower Floor 0 meant "next uncleared floor": now an explicit Replay Floor toggle.
if type(cfg.tower) == "table" and cfg.tower.replay == nil then
    cfg.tower.replay = (tonumber(cfg.tower.floor) or 0) > 0
end
if type(cfg.tower) == "table" then
    cfg.tower.floor = math.max(1, tonumber(cfg.tower.floor) or 1)
end
for k, v in defaults do
    if cfg[k] == nil then
        cfg[k] = v
    elseif type(v) == "table" and k ~= "order" and type(cfg[k]) == "table" then
        for k2, v2 in v do
            if cfg[k][k2] == nil then
                cfg[k][k2] = v2
            end
        end
    end
end
-- Portal tiers (user, 2026-11-04): tiered portals (Sky Portal: portal_depth 3 to 8) are opened lowest or highest tier first, within Lowest / Highest Tier;
-- lanes: on a map with more than one lane Auto Play places where the lanes have met (src/summer.lua; every stage since 2026-11-09, toggle in the Auto Play tab).
-- Portals without a tier ignore the tier options.

local Joiner = {}
-- Pause Joiners and the status line (Plan tab reads both).
local status = { now = "Starting", next = "-", note = nil }
local notes, notified = {}, {}
Joiner.reasons = {} -- mode name -> why its last try did not start (Plan tab)
function Joiner.paused()
    return cfg.paused == true
end
function Joiner.setPaused(v)
    cfg.paused = v and true or false
    Core.save_config()
end
function Joiner.status()
    return { now = status.now, next = status.next, note = status.note }
end
-- A mode that is on but has nothing selected: kept as a note, one toast per session per mode.
local function note(modeName, text)
    notes[modeName] = text
    local list = {}
    for _, t in notes do
        table.insert(list, t)
    end
    table.sort(list)
    status.note = #list > 0 and table.concat(list, "; ") or nil
    if text and not notified[modeName] then
        notified[modeName] = true
        local L = Hub.UI and Hub.UI.Library
        if L and L.Notify then
            pcall(L.Notify, L, { Title = "Zeno Hub", Description = text, Time = 6 })
        end
    end
end
local function alive()
    return env.ZenoHub == Hub
end

local Worlds, Levels = Game.data("Worlds"), Game.data("Levels")
local function prog()
    return Game.loader().load_core_service(script, "ProgressionServiceCore")
end
-- Summer update (2026-11-02): both take (session, Levels[id], ...). The old calls passed profile.level_data and an id
-- string (a string has no .id), so every level read as locked and the World / Legend joiners never joined.
local function session()
    local ok, svc = pcall(Game.loader().load_client_service, script, "LobbyServiceClient")
    if ok and svc and svc.session then
        return svc.session
    end
    -- in a match the unit service holds the session (the Misty match check asks whether Night is unlocked)
    local ok2, svc2 = pcall(Game.loader().load_client_service, script, "UnitServiceClient")
    return ok2 and svc2 and svc2.session or nil
end
local function unlocked(levelId)
    local ok, res = pcall(prog().check_if_unlocked_level, session(), Levels[levelId])
    return ok and res == true
end
local function hardUnlocked(levelId)
    local ok, res = pcall(prog().check_if_unlocked_difficulty, session(), Levels[levelId], "Hard")
    return ok and res == true
end

-- Display name -> world id per kind, and the names in in-game order (Game.worlds).
local kinds, ordered = {}, {}
for _, kind in { "story", "legend", "raid" } do
    kinds[kind], ordered[kind] = {}, {}
    for _, id in Game.worlds(kind) do
        local n = Worlds[id].name
        if not kinds[kind][n] then
            kinds[kind][n] = id
            table.insert(ordered[kind], n)
        end
    end
end
local function names(kind)
    return table.clone(ordered[kind])
end
-- Worlds[id].levels is keyed "1", "2" ... with { id = levelId } values.
local function levelOf(worldId, label)
    local l = Worlds[worldId].levels[tostring(tonumber(label:match("%d+")))]
    return l and l.id
end

-- Highest unlocked story level by the game's own ranks.
local function highest()
    local best, bw, bl
    for id, l in Levels do
        local w, r = tonumber(l.story_world_rank), tonumber(l.story_level_rank)
        if
            w
            and r
            and kinds.story[Worlds[l.world] and Worlds[l.world].name or ""]
            and unlocked(id)
            and (not bw or w > bw or (w == bw and r > bl))
        then
            best, bw, bl = id, w, r
        end
    end
    return best
end

-- Pad folder of the main lobby; nil in the Stadium lobby (same place, but only its own pads).
function Joiner.folder(root, name)
    local r = workspace:FindFirstChild(root)
    return r and r:FindFirstChild(name)
end
local function freePad(folder)
    for _, p in folder:GetChildren() do
        if p:FindFirstChild("Owner") and p.Owner.Value == nil and not (p:FindFirstChild("Teleporting") and p.Teleporting.Value) then
            return p
        end
    end
end

local function rewardItems(c)
    local out = {}
    for _, r in (c and c.current_reward and c.current_reward._show_rewards) or {} do
        if r.type == "item" and r.params then
            out[r.params.item_id] = true
        end
    end
    return out
end

-- Matchmaking (user, 2026-11-03): the game draws a random 5-7 character code (digits or letters, new each time) on the client and checks it in
-- its own popup (NotificationWindowsUI._show_matchmaking_captcha), so we go through that popup: read the code it shows, type it into its box and
-- press Yes; the popup then sends request_matchmaking(id). A code accepted within 300 s skips the window; a second try within 30 s is refused by the game.
function Joiner.matchmake(id)
    if cfg.paused then
        return false
    end
    -- The game's popup UI does not exist for the first seconds after a lobby load (log 2026-11-23 00:11: "attempt to index nil with 'show_matchmaking_popup'"): wait for it.
    local ui
    for _ = 1, 60 do
        local ok, gui = pcall(Game.loader().load_client_service, script, "GUIService")
        ui = ok and gui and gui.notification_windows_ui
        if ui and ui.show_matchmaking_popup then
            break
        end
        task.wait(0.5)
    end
    if not (ui and ui.show_matchmaking_popup) then
        Core.log("joiner: matchmaking popup not available")
        return false
    end
    local sent, capErr
    -- Marks the next match as matchmade (read by Auto Play's Follow Teammates' Placement); saved because OnTeleport does not fire.
    cfg.mmAt = os.time()
    Core.save_config()
    ui:show_matchmaking_popup({
        _SkipFirst = true,
        OnFinish = function() end,
        OnMatchmaking = function()
            sent = true
            Game.invoke("request_matchmaking", id)
        end,
    })
    for _ = 1, 40 do
        -- The captcha UI is the game's own: an error here must not skip the cleanup below.
        local okc, errc = pcall(function()
            local w = ui.Popups:FindFirstChild("CaptchaWindow")
            -- Found at any depth: since 2026-12-31 the game wraps popup buttons in a slot frame (ButtonHolder.YesSlot.Yes).
            local yes = w and w.ButtonHolder:FindFirstChild("Yes", true)
            if yes and w.Captcha.Text ~= "" and w.TypeBox.Text == "" then
                w.TypeBox.Text = w.Captcha.Text
                -- Fire inside task.spawn: the game's handler yields.
                for _, c in getconnections(yes.Activated) do
                    task.spawn(c.Fire, c)
                end
            end
        end)
        if not okc and not capErr then
            capErr = true
            Core.log("ERROR joiner captcha", errc)
        end
        if sent then
            return true
        end -- checked even after a captcha error: the queue was already entered
        task.wait(0.25)
    end
    cfg.mmAt = nil
    -- Not sent: close the popup and leave the queue so the next try starts clean.
    pcall(function()
        local w = ui.Popups:FindFirstChild("CaptchaWindow")
        if w then
            w:Destroy()
        end
        -- Destroy skips the game's own close, which clears this; left on, no popup opens again until the next lobby load.
        ui.HAS_MATCHMAKING_PROMPT = false
    end)
    pcall(Game.invoke, "leave_matchmaking")
    return false
end

-- The loop asks every 3 s: a server answer is kept 30 s, never across a half hour (challenges change there) nor after a join was tried.
local answers = {}
local function ask(key, fn)
    local now, a = workspace:GetServerTimeNow(), answers[key]
    if a and now - a.at < 30 and math.floor(now / 1800) == math.floor(a.at / 1800) then
        return a.value
    end
    local v = fn()
    answers[key] = v and { at = now, value = v } or nil
    return v
end

-- A match cannot read the daily or the challenge (both answer nil there, seen live 2027-01-01), so the lobby's "nothing to play" is kept until the next
-- half hour (challenge) or hour (daily: its reset time is not known, so the lobby looks once an hour).
local function rest(mode, seconds)
    local t = (math.floor(workspace:GetServerTimeNow() / seconds) + 1) * seconds
    if Hub.mode == "lobby" and cfg[mode].rest ~= t then
        cfg[mode].rest = t
        Core.save_config()
    end
end
-- Each returns { pad folder, level id (nil = pad preset by the server), difficulty, tag, mm = matchmaking id } or nil + reason.
local modes = {}
function modes.challenge()
    local c = ask("challenge", function()
        return Game.invoke("get_normal_challenge")
    end)
    if not c then
        return nil, "no challenge"
    end
    -- shortcut: a challenge is tried once per uuid (win or loss); a retry option can come later.
    if cfg.challenge.done == c.current_uuid then
        rest("challenge", 1800)
        return nil, "done"
    end
    local items, want = rewardItems(c), cfg.challenge.rewards
    if next(want) then
        local hit = false
        for id in want do
            if items[id] then
                hit = true
            end
        end
        if not hit then
            rest("challenge", 1800)
            return nil, "reward not wanted"
        end
    end
    return { folder = Joiner.folder("_CHALLENGES", "Challenges"), tag = c.current_uuid, mm = "__NORMAL_CHALLENGE" }
end
function modes.daily()
    local c = ask("daily", function()
        return Game.invoke("get_daily_challenge")
    end)
    local tag = c and c.current_level and c.current_level._override_random_seed
    if not tag then
        return nil, "no daily"
    end
    if cfg.daily.done == tag then
        rest("daily", 3600)
        return nil, "done"
    end
    return { folder = Joiner.folder("_CHALLENGES", "DailyChallenge"), tag = tag, mm = "__DAILY_CHALLENGE" }
end
-- Nine raids allow 3 clears a day (`_raid_daily_tries`); the clears used are in profile raid_tries.levels[id] (what the game's own "Raids Available" reads).
-- An unreadable profile counts as tries left.
local noTries
local function triesLeft(lv, extra) -- extra: clears of this match that the profile may not show yet
    local cap = Levels[lv]._raid_daily_tries
    if not cap then
        return true
    end
    local pd = Game.profile()
    if not pd then -- in a match
        local s = session()
        pd = s and s.profile_data
    end
    local used = pd and pd.raid_tries and pd.raid_tries.levels and pd.raid_tries.levels[lv] or 0
    return used + (extra or 0) < cap
end
function modes.raid()
    local wid = kinds.raid[cfg.raid.world or ""]
    if not wid then
        return nil, "no world"
    end
    local lv = levelOf(wid, cfg.raid.level)
    if not lv or not unlocked(lv) then
        return nil, "locked"
    end
    if not triesLeft(lv) then
        if noTries ~= lv then
            noTries = lv
            Core.log("joiner: no raid tries left today, skipping", lv)
        end
        return nil, "no tries left"
    end
    noTries = nil
    return { folder = Joiner.folder("_RAID", "Raid"), level = lv, diff = "Hard", mm = Levels[lv]._MATCHMAKING and lv or nil }
end
-- Weekly Artifact stage (two a week). Joined as a portal (open_portal_level_new, then request_start_game), not a raid pad. Matchmaking: Hard max 6.
function modes.artifact()
    local lv, any, want = nil, nil, cfg.artifact.stage
    for _, wid in ask("artifact", Game.artifact_worlds) do -- bonus stage first, then this week's other one
        local l = levelOf(wid, "1")
        if l and unlocked(l) then
            any = any or l
            if Worlds[wid].name == want then
                lv = l
                break
            end
        end
    end
    lv = lv or any -- Auto (no pick), or the picked stage rotated out: the first unlocked one
    if not lv then
        return nil, "no unlocked artifact stage this week"
    end
    -- The game's stage picker opens the stage as a portal (LevelSelect _open_stage_portal, read from the live client 2026-12-06), like the Misty Tower.
    return { openLevel = lv, name = Levels[lv].name, mm = Levels[lv]._MATCHMAKING and lv or nil }
end
function modes.legend()
    local wid = kinds.legend[cfg.legend.world or ""]
    if not wid then
        return nil, "no world"
    end
    local lv = levelOf(wid, cfg.legend.stage)
    if not lv or not unlocked(lv) then
        return nil, "locked"
    end
    return { folder = Joiner.folder("_LOBBIES", "Story"), level = lv, diff = "Hard", mm = Levels[lv]._MATCHMAKING and lv or nil }
end
function modes.world()
    local w = cfg.world
    local lv
    if w.highest and not (w.act == "Infinite" and w.world) then -- a picked Infinite wins over Join Highest
        lv = highest()
    else
        local wid = kinds.story[w.world or ""]
        if not wid then
            return nil, "no world"
        end
        if w.act == "Infinite" then
            lv = Worlds[wid].infinite and Worlds[wid].infinite.id
        else
            lv = levelOf(wid, w.act)
        end
    end
    if not lv or not unlocked(lv) then
        return nil, "locked"
    end
    local diff = "Normal"
    -- Infinite is Hard only (the game's picker hides Normal for it; Normal is refused).
    if (Levels[lv] and Levels[lv].infinite) or lv:find("_infinite$") then
        diff = "Hard"
    elseif w.hard and hardUnlocked(lv) then
        diff = "Hard"
    end
    return { folder = Joiner.folder("_LOBBIES", "Story"), level = lv, diff = diff, mm = Levels[lv]._MATCHMAKING and lv or nil }
end

-- No pad: the game's own start button calls request_start_infinite_tower(floor, difficulty) (decompiled).
function modes.mansion()
    local pd = Game.profile()
    local t = pd and pd.level_data and pd.level_data.infinite_tower
    local floor, diff = t and t.floor_reached or 1, cfg.mansion.hard and "Hard" or "Normal"
    -- Mansion rooms 1 to 100 are multiplayer (update notes); higher rooms stay solo.
    if Hub.Mansion and not Hub.Mansion.equip(floor) then
        return nil, "team not equipped yet"
    end
    local mm = floor <= 100 and Game.loader().load_core_service(script, "InfiniteTowerServiceCore").make_room_id(floor, diff) or nil
    return { direct = { "request_start_infinite_tower", floor, diff }, mm = mm }
end

-- Portal: use_portal(itemUuid, {friends_only=true}) puts a ready pad (_PORTALS.Lobbies) under our name, request_start_game(pad)
-- teleports (verified live 2026-11-02, Divine Treasure Portal). Opening a portal costs one try of the item.
local LocalPlayer = game:GetService("Players").LocalPlayer
local function ownPortalPad()
    local lobbies = Joiner.folder("_PORTALS", "Lobbies")
    for _, p in lobbies and lobbies:GetChildren() or {} do
        if p:FindFirstChild("Owner") and p.Owner.Value == LocalPlayer and p.PortalReady.Value then
            return p
        end
    end
end
-- The Artifact stage and the Misty Tower open the same pads as a portal does.
local function isPortalPad(pad)
    local lv = pad:FindFirstChild("Level")
    local l = lv and Levels[lv.Value]
    local w = l and Worlds[l.world]
    return not (w and (w._artifact_stage or w._event_tower))
end
-- The profile is not readable in a match (Game.profile), but the GUI services hold the session.
-- shortcut: borrows hover_info_ui's session; switch to another ui if the game renames it.
local function matchSession()
    local ok, s = pcall(function()
        return Game.loader().load_client_service(script, "GUIService").hover_info_ui.session
    end)
    return ok and s or nil
end
-- First selected portal in the inventory with tries left. In a match it must also pass the game's own replay check
-- (same portal_group as the running one, tries left), so only that group's portals are offered.
-- A portal's modifiers: unique_portal_data._ctl._levelmodifiers = { {id = "high_cost_3"}, ... } (read live 2026-11-20). The tier suffix is
-- dropped so "High Cost" covers I to V.
local function family(id)
    return (id:gsub("_%d+$", ""))
end
local function hasSkipped(p)
    local ctl = p and p._ctl
    for _, m in ctl and ctl._levelmodifiers or {} do
        if cfg.portal.skip[family(m.id)] then
            return true
        end
    end
end
local function pickPortal(inMatch)
    local want = cfg.portal.portals
    if not next(want) then
        return nil, "no portal selected"
    end
    local s = inMatch and matchSession()
    local pd, Items = s and s.profile_data or Game.profile(), Game.data("Items")
    local LSC = inMatch and Game.loader().load_core_service(script, "LevelServiceCore")
    local best
    for _, it in (pd and pd.inventory.unique_items) or {} do
        local d, u = Items[it.item_id], it._unique_item_data
        if
            d
            and want[d.name]
            and (not u or (u._portal_tries or 0) < (u._portal_max_tries or 1))
            and not hasSkipped(u and u._unique_portal_data)
            and (not inMatch or LSC.is_valid_replay_portal_item(s, it.uuid))
        then
            local depth = u and u._unique_portal_data and u._unique_portal_data.portal_depth or 0
            if depth == 0 or (depth >= cfg.portal.min and depth <= cfg.portal.max) then
                -- no tier (secret portals, the plain ones) first, then the tiers in the chosen order; ties keep the inventory order
                local rank = depth == 0 and -1 or (cfg.portal.order == "Highest Tier First" and 100 - depth or depth)
                if not best or rank < best.rank then
                    best = { portal = it.uuid, name = d.name, depth = depth, rank = rank }
                end
            end
        end
    end
    if best then
        return best
    end
    return nil, "no portal in inventory"
end
function modes.portal()
    local plan, why = pickPortal(false)
    -- Opening costs the try: a portal opened on its last one is no longer offered, but its pad still waits for the start.
    local pad = why == "no portal in inventory" and ownPortalPad()
    if pad and isPortalPad(pad) then
        return { pad = pad }
    end
    return plan, why
end
-- Summer Hunt (src/summer.lua) waits while this is true: the Portal joiner is on and has a portal it would open (portals first, user 2026-11-20).
function Joiner.portal_left()
    if not cfg.portal.enable then
        return false
    end
    local ok, plan = pcall(modes.portal)
    return ok and plan ~= nil
end
-- Match end (src/match.lua): uuid of the next portal for set_game_finished_vote("replay", {item_uuid = uuid}), or nil.
function Joiner.next_portal()
    local ld = Game.loader().LevelData
    if not ld._is_map_or_portal_level or ld._owner_player_userid ~= LocalPlayer.UserId then
        return nil
    end
    local plan, why = pickPortal(true)
    if not plan then
        Core.log("portal replay:", why)
        return nil
    end
    Core.log("portal replay:", plan.name)
    return plan.portal
end

-- What the result webhook / run log says about the portal that was just played (nil outside a portal level). All of it is read live 2026-11-20 (Sky Portal tier 9):
-- LevelData._portal_depth / _portal_lanes / _levelmodifiers, the portal item's _portal_tries / _portal_max_tries in the session inventory. "left" = portals of
-- the same kind in the inventory that still have a try (this one included while it has one). Stage element buffs: no LevelData field found, not included.
function Joiner.portal_info()
    local ld = Game.loader().LevelData
    if not (ld._is_map_or_portal_level and ld._portal_map_item_uuid) then
        return nil
    end
    local mods, LM = {}, Game.data("LevelModifiers")
    for _, m in ld._levelmodifiers or {} do
        table.insert(mods, LM[m.id] and LM[m.id].name or m.id)
    end
    local info = { tier = ld._portal_depth, lanes = ld._portal_lanes, modifiers = mods }
    local s = matchSession()
    local want = tostring(ld._portal_map_item_uuid):gsub("[{}]", "")
    local this, left = nil, 0
    for _, it in (s and s.profile_data and s.profile_data.inventory.unique_items) or {} do
        if tostring(it.uuid):gsub("[{}]", "") == want then
            this = it
        end
    end
    if this then
        local u = this._unique_item_data or {}
        info.name = Game.data("Items")[this.item_id] and Game.data("Items")[this.item_id].name
        info.tries, info.max_tries = u._portal_tries, u._portal_max_tries
        for _, it in s.profile_data.inventory.unique_items do
            local x = it._unique_item_data
            if it.item_id == this.item_id and x and (x._portal_tries or 0) < (x._portal_max_tries or 1) then
                left += 1
            end
        end
        info.left = left
    end
    return info
end

-- Dungeon Run (src/dungeon.lua): does everything between fights, then names the room to enter.
function modes.dungeon()
    if not Hub.Dungeon then
        return nil, "no dungeon module"
    end
    local room, why = Hub.Dungeon.next_room()
    if not room then
        return nil, why
    end
    Hub.Dungeon.equip(room)
    return { direct = { "dungeon_run_enter", room } }
end

-- Relic Farm (src/relics.lua): crafts what is complete, then returns the stage that drops the missing ingredient.
-- Takedown Farm (src/takedown.lua): equips the farm team and returns the infinite stage.
function modes.takedown()
    if not Hub.Takedown then
        return nil, "no takedown module"
    end
    return Hub.Takedown.plan()
end
function modes.relics()
    if not Hub.Relics then
        return nil, "no relics module"
    end
    return Hub.Relics.plan()
end

-- Misty Village (update 21.5, 2026-11-22): the three stages are raid levels on the raid pads (seen live: request_lock_level accepted
-- swordsmith_day, a Hard match started and Auto Play placed). They open by the village clock: Day always, Night at night, Blood Moon on a blood moon night;
-- Night and Blood Moon need one Day clear. UNVERIFIED: that the Night stage is also open on a Blood Moon night (a refused lock backs off 60 s like any pad).
local MISTY = { Day = "swordsmith_day", Night = "swordsmith_night", ["Blood Moon"] = "swordsmith_blood_moon" }
local function mistyOpen(id)
    if id == "swordsmith_day" then
        return true
    end
    local ok, C = pcall(Game.loader().load_core_service, script, "SwordsmithServiceCore")
    if not ok or not C then
        return false
    end
    local ok2, res = pcall(id == "swordsmith_night" and C.is_night or C.is_blood_moon, workspace:GetServerTimeNow())
    return ok2 and res == true
end
-- The stage the joiner wants right now: "Night First" (default) is Night while it is open and unlocked, else Day; the other choices are that stage, then Day
-- when Play Day When Closed is on. Also asked by the match side (src/misty.lua) to leave a Day match when night falls.
-- Ignore Modifiers (user, 2026-11-23: High Cost is unplayable without Idol and an alt struggled): the Night stages rotate two modifiers every hour (apply_rotation), and a
-- stage carrying one the player ignores is not joined; the joiner falls back to the next stage (Day). High Cost is bypassed when the account owns Idol and Bring Idol is on,
-- because she is brought instead.
local function stageMods(levelId)
    local ok, C = pcall(Game.loader().load_core_service, script, "SwordsmithServiceCore")
    local c = Levels[levelId] and table.clone(Levels[levelId])
    local out = {}
    if ok and C and c and pcall(C.apply_rotation, c, workspace:GetServerTimeNow()) then
        for _, m in c._levelmodifiers or {} do
            table.insert(out, family(m.id))
        end
    end
    return out
end
local function ownsIdol()
    local s = session()
    local owned = s and s.profile_data and s.profile_data.collection and s.profile_data.collection.owned_units
    for _, u in owned or {} do
        if tostring(u.unit_id):find("^hoshino") then
            return true
        end
    end
    return false
end
local lastSkipLog
local function ignoredMod(levelId) -- the first modifier of this stage that the player ignores, nil when none
    for _, fam in stageMods(levelId) do
        if cfg.misty.skip[fam] and not (fam == "high_cost" and cfg.misty.idol and ownsIdol()) then
            local key = levelId .. fam .. math.floor(workspace:GetServerTimeNow() / 3600)
            if lastSkipLog ~= key then
                lastSkipLog = key
                Core.log("joiner: not joining", levelId, "this hour: it carries the ignored modifier", fam)
            end
            return fam
        end
    end
end
local function mistyWant()
    local want
    if cfg.misty.stage == "Blood Moon First" then
        want = { MISTY["Blood Moon"], MISTY.Night, MISTY.Day }
    elseif cfg.misty.stage == "Night First" then
        want = { MISTY.Night, MISTY.Day }
    else
        want = { MISTY[cfg.misty.stage] or MISTY.Day }
        if cfg.misty.fallback and want[1] ~= MISTY.Day then
            table.insert(want, MISTY.Day)
        end
    end
    for _, lv in want do
        if unlocked(lv) and mistyOpen(lv) and not ignoredMod(lv) then
            return lv
        end
    end
end
function modes.misty()
    local lv = mistyWant()
    if not lv then
        return nil, "no open stage"
    end
    return { folder = Joiner.folder("_RAID", "Raid"), level = lv, diff = "Hard", mm = Levels[lv]._MATCHMAKING and lv or nil }
end

-- Misty Tower (event tower, update 21.5): the floor to play is the next uncleared one (EventTowerServiceCore.get_floor_reached, read live: 1 on a fresh account,
-- slot "main" = event_tower_swordsmith). The game opens a floor as a portal: open_portal_level_new(levelId, { difficulty = "Hard", friends_only = true }),
-- then request_start_game(pad). UNVERIFIED: the open and start (read from the tower UI code, not run).
function modes.tower()
    local ok, E = pcall(Game.loader().load_core_service, script, "EventTowerServiceCore")
    if not ok or not E then
        return nil, "no tower service"
    end
    local w = E.get_current(workspace:GetServerTimeNow(), E.DEFAULT_SLOT)
    local s = session()
    if not w or not s then
        return nil, "no tower"
    end
    local floor = cfg.tower.replay and cfg.tower.floor or E.get_floor_reached(s, w)
    local lv = E.get_floor_level_id(w, floor)
    if not lv or not E.is_floor_unlocked(s, w, floor) then
        return nil, "floor locked"
    end
    return { openLevel = lv, name = "Misty Tower floor " .. floor, mm = Levels[lv]._MATCHMAKING and lv or nil }
end

-- UI name -> mode key; cfg.order is the user's priority (first = tried first).
local MODES = {
    World = "world",
    Legend = "legend",
    Raid = "raid",
    ["Infinity Mansion"] = "mansion",
    Artifact = "artifact",
    Challenge = "challenge",
    ["Daily Challenge"] = "daily",
    Portal = "portal",
    ["Dungeon Run"] = "dungeon",
    ["Relic Farm"] = "relics",
    ["Takedown Farm"] = "takedown",
    ["Misty Village"] = "misty",
    ["Misty Tower"] = "tower",
    ["Summer Hunt"] = "summer",
    ["Heaven's Stadium"] = "stadium",
}
local MODE_NAMES = {
    "World",
    "Legend",
    "Raid",
    "Artifact",
    "Infinity Mansion",
    "Challenge",
    "Daily Challenge",
    "Portal",
    "Dungeon Run",
    "Relic Farm",
    "Misty Village",
    "Misty Tower",
    "Takedown Farm",
    "Summer Hunt",
    "Heaven's Stadium",
}
-- A mode missing from the saved order (new mode, or a cleared slot) goes to the end, so it still runs.
-- Summer Hunt (user, 2026-12-07) goes in front of Dungeon Run when it is new: Raid, then the Starfall Hunt, then Dungeon Run.
for _, n in MODE_NAMES do
    if not table.find(cfg.order, n) then
        local gap = table.find(cfg.order, false)
        local dungeon = n == "Summer Hunt" and table.find(cfg.order, "Dungeon Run")
        if dungeon then
            table.insert(cfg.order, dungeon, n)
        elseif gap then
            cfg.order[gap] = n
        else
            table.insert(cfg.order, n)
        end
    end
end
-- Plan tab: mode on/off and priority. Each mode's switch is the one its own tab uses (config key + UI toggle id), so both stay in sync.
local ENABLE = { -- UI name -> { read(), write(v), toggle id }
    World = { "world", "JoinWorld" },
    Legend = { "legend", "JoinLegend" },
    Raid = { "raid", "JoinRaid" },
    ["Infinity Mansion"] = { "mansion", "JoinMansion" },
    Artifact = { "artifact", "JoinArtifact" },
    Challenge = { "challenge", "JoinChallenge" },
    ["Daily Challenge"] = { "daily", "JoinDaily" },
    Portal = { "portal", "JoinPortal" },
    ["Relic Farm"] = { "relics", "RelicFarm" },
    ["Takedown Farm"] = { "takedown", "TDEnable" },
    ["Misty Village"] = { "misty", "JoinMisty" },
    ["Misty Tower"] = { "tower", "JoinTower" },
}
function Joiner.modeEnabled(name)
    if name == "Dungeon Run" then
        return Hub.Dungeon and Hub.Dungeon.getEnabled() or false
    end
    if name == "Summer Hunt" then
        return Core.config.summer and Core.config.summer.enable == true or false
    end
    if name == "Heaven's Stadium" then
        return Core.config.stadium and Core.config.stadium.on == true or false
    end
    local e = ENABLE[name]
    return e ~= nil and cfg[e[1]] ~= nil and cfg[e[1]].enable == true
end
function Joiner.setModeEnabled(name, v)
    v = v and true or false
    if name == "Dungeon Run" then
        if Hub.Dungeon then
            Hub.Dungeon.setEnabled(v)
        end
        return
    end
    local t, key, id
    if name == "Summer Hunt" then
        t, key, id = Core.config.summer, "enable", "SummerHunt"
    elseif name == "Heaven's Stadium" then
        t, key, id = Core.config.stadium, "on", "StadiumOn"
    elseif ENABLE[name] then
        t, key, id = cfg[ENABLE[name][1]], "enable", ENABLE[name][2]
    end
    if not t then
        return
    end
    -- the toggle's own callback writes the key (and does extras, e.g. Takedown clears its target); no UI: write it here
    local tg = Hub.UI and Hub.UI.Library and Hub.UI.Library.Toggles[id]
    if tg then
        pcall(tg.SetValue, tg, v)
    end
    if t[key] ~= v then
        t[key] = v
        Core.save_config()
    end
end
-- Mode names in priority order (cfg.order without gaps or unknown entries) and a one-step move.
function Joiner.orderNames()
    local out, seen = {}, {}
    for _, n in cfg.order do
        if MODES[n] and not seen[n] then
            seen[n] = true
            table.insert(out, n)
        end
    end
    return out
end
function Joiner.moveMode(name, dir)
    local list = Joiner.orderNames()
    local i = table.find(list, name)
    if not i or not list[i + dir] then
        return
    end
    list[i], list[i + dir] = list[i + dir], list[i]
    cfg.order = list
    Core.save_config()
end

-- Puts a mode right before another one (nil = last): dragging a block in the Plan tab.
function Joiner.placeMode(name, before)
    local list = Joiner.orderNames()
    local i = table.find(list, name)
    if not i or name == before then
        return
    end
    table.remove(list, i)
    table.insert(list, before and table.find(list, before) or #list + 1, name)
    cfg.order = list
    Core.save_config()
end

local backoff = {} -- mode -> os.clock() before which it is not retried
local MODE_OF = {} -- mode key -> UI name
for n, k in MODES do
    MODE_OF[k] = n
end

-- Match end (src/match.lua): the results screen's Find Match queues for the same stage again, without the captcha (user, 2027-01-01: with Use Matchmaking
-- on, never a replay with the same players). Does the joiner of this match want the same stage once more?
local function wantsAgain(mode, victory, ld)
    if mode == "summer" then
        return Hub.Summer ~= nil and Hub.Summer.rematch()
    elseif mode == "mansion" then
        return ld._gamemode == "infinite_tower" -- the game queues the group's next room
    elseif mode == "daily" then
        return ld.id == "__DAILY_CHALLENGE" and not victory and Core.config.auto ~= nil and Core.config.auto.replay == true -- lost: tried again with Auto Replay on
    elseif mode == "artifact" then
        local w = Levels[ld.id] and Worlds[Levels[ld.id].world]
        return w ~= nil and w._artifact_stage ~= nil
    elseif mode == "tower" and victory and not cfg.tower.replay then
        return false -- the next floor, not this one
    elseif mode == "raid" and not triesLeft(ld.id, victory and 1 or 0) then
        return false
    elseif not (mode == "world" or mode == "legend" or mode == "raid" or mode == "misty" or mode == "tower") then
        return false -- a challenge is played once; the other modes have no matchmaking
    end
    local plan = modes[mode]()
    return plan ~= nil and plan.mm == ld.id
end
-- Could a mode above this one in the order start now? What cannot be read in a match counts as yes: the lobby decides.
local function mightPlay(mode)
    if mode == "portal" then
        return next(cfg.portal.portals) ~= nil
    elseif mode == "daily" or mode == "challenge" then
        return workspace:GetServerTimeNow() >= (cfg[mode].rest or 0)
    elseif table.find({ "world", "legend", "raid", "misty", "tower" }, mode) then
        local ok, plan = pcall(modes[mode])
        return not ok or plan ~= nil
    end
    return true
end
-- "queue" = press Find Match, "lobby" = a mode above this one may be ready or the game offers no Find Match here (the joiner queues from the lobby),
-- nil = not a matchmaking stage of an active joiner.
function Joiner.find_match(victory)
    if cfg.paused then
        return nil
    end
    local ld, above = Game.loader().LevelData, false
    local cyc = Hub.Cycle and Hub.Cycle.active()
    for _, name in (cyc and { MODE_OF[cyc] } or Joiner.orderNames()) do
        local mode = MODES[name]
        if cyc or Joiner.modeEnabled(name) then
            local mm = mode == "summer" and Core.config.summer.matchmaking or cfg[mode] and cfg[mode].mm
            if mm and wantsAgain(mode, victory, ld) then
                local rui = Game.loader().load_client_service(script, "GUIService").results_ui
                local can = rui and rui:_can_ingame_matchmake() and not rui:_party_owner_deciding()
                return can and not above and "queue" or "lobby"
            end
            above = above or mightPlay(mode)
        end
    end
end
-- Presses it: true while the queue runs or a match was found, false when it ended or never started. Auto Play reads mmAt.
function Joiner.queue_again()
    cfg.mmAt = os.time()
    Core.save_config()
    local rui = Game.loader().load_client_service(script, "GUIService").results_ui
    Game.invoke("request_matchmaking")
    for i = 1, 130 do -- under the watchdog's 3 min on the end screen
        task.wait(1)
        if not alive() or rui._teleport_locked and i < 130 then
            continue
        end
        if i >= 110 or (i >= 10 and not rui._in_matchmaking) then
            break
        end
    end
    if not alive() then
        return true
    end
    pcall(Game.invoke, "leave_matchmaking")
    cfg.mmAt = nil
    Core.save_config()
    task.wait(1.5) -- the server drops a call sent right after another one
    return false
end

-- Team Equipper: load the mode's team slot (load_team_loadout "<slot>", the Teams screen's Load button) unless the hotbar
-- already holds exactly that team. The server drops a call sent right after another, so check the profile and retry once.
local function teamMatches(slot)
    local pd = Game.profile()
    local l = pd and pd.loadouts_v2 and pd.loadouts_v2[slot]
    if not (l and l.saved_equipped and next(l.saved_equipped)) then
        return nil
    end -- nothing saved in that slot
    local have, nHave, nWant = {}, 0, 0
    for _, uuid in pd.collection.equipped_units do
        have[uuid] = true
        nHave += 1
    end
    for _, uuid in l.saved_equipped do
        -- A saved slot can point at a unit that is gone (sold / fused); the server skips it, so do we.
        if pd.collection.owned_units[uuid] then
            nWant += 1
            if not have[uuid] then
                return false
            end
        end
    end
    if nWant == 0 then
        return nil
    end
    return nWant == nHave
end
-- The units (uuids, slot order) of a saved team. The profile is only there in the lobby, so they are remembered for the pictures in a match.
function Joiner.teamUnits(slot)
    return cfg.teamSaved and cfg.teamSaved[tostring(slot)]
end
function Joiner.rememberTeams()
    local pd = Game.profile()
    if not (pd and pd.loadouts_v2) then
        return
    end
    local saved, changed = cfg.teamSaved or {}, false
    for slot, l in pd.loadouts_v2 do
        slot = tostring(slot)
        local list = {}
        for i = 1, 6 do
            local uuid = l.saved_equipped and (l.saved_equipped[tostring(i)] or l.saved_equipped[i])
            if uuid then
                table.insert(list, uuid)
            end
        end
        if table.concat(list, ",") ~= table.concat(saved[slot] or {}, ",") then
            saved[slot], changed = list, true
        end
    end
    if changed then
        cfg.teamSaved = saved
        Core.save_config()
    end
end
local function ownHotbar(mode)
    if Hub.Summer then
        pcall(Hub.Summer.hotbarBack, mode)
    end
end -- no team for this mode: not with the farm's or the Hunt's team
local function equipTeam0(mode, override)
    -- Takedown Farm and a dungeon room with its own team equip it themselves
    local own = mode == "takedown" or mode == "dungeon" and Hub.Dungeon.swapped or mode == "mansion" and Hub.Mansion and Hub.Mansion.swapped
    local slot = override or not own and cfg.team[mode]
    if not slot then
        return ownHotbar(mode)
    end
    local m = teamMatches(slot)
    if m == nil then
        Core.log("joiner: team slot", slot, "is empty, keeping the hotbar", mode)
        return ownHotbar(mode)
    end
    if m then
        return
    end
    for _ = 1, 2 do
        Core.log("joiner: equip team", slot, "for", mode)
        pcall(Game.invoke, "load_team_loadout", slot)
        for _ = 1, 12 do
            task.wait(0.5)
            if teamMatches(slot) ~= false then
                return
            end
        end
    end
    Core.log("joiner: team", slot, "not fully equipped, joining anyway", mode)
end

-- High Cost and Idol (user, 2026-11-22): the Misty Night stages carry two modifiers that rotate every hour (read live: Infested + High Cost, High Cost II + Elemental,
-- Short Range + Burst ... ; High Cost is every 50% more up to 250% more on all costs) and Idol (hoshino, Idol (Star) = hoshino_evolved) negates every High Cost effect.
-- With "Bring Idol on High Cost" on, an owned Idol that is not on the hotbar goes into the chosen slot when the stage about to be joined has High Cost, and the unit it
-- replaced comes back when a stage without High Cost is joined. Nobody who does not own her loses anything: nothing happens. UNVERIFIED live: no test account owns Idol.
local function highCost(levelId)
    return table.find(stageMods(levelId), "high_cost") ~= nil
end
local function equippedAt(pd, slot)
    return pd.collection.equipped_units[tostring(slot)] or pd.collection.equipped_units[tonumber(slot)]
end
local function equippedSlot(pd, uuid)
    for slot, id in pd.collection.equipped_units do
        if id == uuid then
            return tostring(slot)
        end
    end
end
local function setSlot(pd, slot, uuid) -- same pause-and-check as the Summer equip: the server drops a call sent right after another
    for _ = 1, 3 do
        if equippedAt(pd, slot) == uuid then
            return true
        end
        local cur = equippedAt(pd, slot)
        if cur then
            Game.invoke("unequip_unit", cur)
            task.wait(1.2)
        end
        if equippedSlot(pd, uuid) then
            Game.invoke("unequip_unit", uuid)
            task.wait(1.2)
        end
        Game.invoke("equip_unit", uuid, tostring(slot))
        task.wait(1.2)
    end
    return equippedAt(pd, slot) == uuid
end
local function idolSwap(levelId)
    if not cfg.misty.idol then
        return
    end
    local pd = Game.profile()
    if not pd then
        return
    end
    local idol, score
    for uuid, u in pd.collection.owned_units do
        if u.unit_id:find("^hoshino") then
            local s = (u.unit_id:find("evolved") and 1e9 or 0) + (u.xp or 0)
            if not score or s > score then
                idol, score = uuid, s
            end
        end
    end
    local sw = cfg.misty.swapped -- { slot, uuid }: what Idol replaced
    if idol and levelId and highCost(levelId) then
        if equippedSlot(pd, idol) then
            return
        end -- already on the team
        local slot = tostring(cfg.misty.idolSlot or 6)
        cfg.misty.swapped = { slot = slot, uuid = equippedAt(pd, slot) }
        Core.save_config()
        Core.log("joiner: High Cost stage, Idol into slot", slot)
        setSlot(pd, slot, idol)
    elseif sw then
        -- back to the normal team, only if Idol still sits where she was put (a team load in between already replaced her)
        if idol and equippedAt(pd, sw.slot) == idol and sw.uuid and pd.collection.owned_units[sw.uuid] then
            Core.log("joiner: no High Cost, unit back into slot", sw.slot)
            setSlot(pd, sw.slot, sw.uuid)
        end
        cfg.misty.swapped = nil
        Core.save_config()
    end
end
local planLevel -- the level the joiner is about to join (set in try)
local function equipTeam(mode, override)
    equipTeam0(mode, override)
    if mode == "misty" and planLevel or cfg.misty.swapped then -- another mode after a High Cost stage: the normal team back
        local ok, err = pcall(idolSwap, mode == "misty" and planLevel or nil)
        if not ok then
            Core.log("ERROR joiner idol", err)
        end
    end
end

-- What a try of a mode came to: "joined" (on the way, or the mode holds the lobby itself), "failed" + reason (something was started and nothing came of it),
-- "skip" + reason (nothing to join now). A teleport ends this script, so whatever must survive it is saved before the call that starts it.
-- Daily / Challenge: the tag waits in cfg[mode].pending and counts as played once the match is really there (end of this file).
local function setPending(mode, plan)
    if plan.tag then
        cfg[mode].pending = plan.tag
    end
end
-- Still in the lobby after the wait: the start did not take. Not alive = the hub was reloaded meanwhile, the new one has the lobby.
local function noTeleport(mode, pad)
    if not alive() then
        return "joined"
    end
    Core.log("joiner: no teleport after start", mode, pad and pad.Name or "")
    return "failed", "the match did not start"
end

local function joinQueue(mode, plan)
    equipTeam(mode)
    Core.log("joiner", mode, "matchmaking", plan.mm)
    setPending(mode, plan)
    Core.save_config()
    backoff[mode] = os.clock() + 35 -- the game refuses a second matchmaking try within 30 s
    if not Joiner.matchmake(plan.mm) then
        Core.log("joiner: matchmaking not entered", mode)
        cfg.mmAt = nil -- Auto Play reads it for 2 h: a failed queue is not a matchmade match
        Core.save_config()
        return "failed", "matchmaking did not open"
    end
    task.wait(120) -- UNVERIFIED: how long a queue can take; leave it and let the next try start fresh
    if not alive() then
        return "joined"
    end
    Core.log("joiner: no match found, leaving matchmaking", mode)
    pcall(Game.invoke, "leave_matchmaking")
    cfg.mmAt = nil
    Core.save_config()
    return "failed", "no match found"
end

local function joinDirect(mode, plan)
    equipTeam(mode)
    Core.log("joiner", mode, table.unpack(plan.direct, 2))
    Core.save_config()
    local ok, err = pcall(Game.invoke, table.unpack(plan.direct))
    if not ok then
        Core.log("ERROR joiner", mode, err)
    end
    task.wait(20)
    return noTeleport(mode)
end

local function joinPortal(mode, plan)
    -- A pad already ours (earlier attempt, start refused) is reused, so no second try is spent.
    local pad = plan.pad or ownPortalPad()
    local lv = pad and pad:FindFirstChild("Level")
    local other
    if plan.openLevel then
        other = lv and lv.Value ~= "" and lv.Value ~= plan.openLevel
    else
        other = pad and not isPortalPad(pad)
    end
    if other then -- opened by another mode: not this mode's stage or team
        if plan.openLevel and cfg.portal.enable and isPortalPad(pad) then
            return "skip", "another portal is open"
        end
        Core.log("joiner", mode, "leaves an open portal pad", lv.Value, pcall(Game.invoke, "request_leave_lobby", pad.Name))
        backoff[mode] = os.clock() + 10
        return "failed", "another portal is open"
    end
    if not pad then
        if not freePad(workspace._PORTALS.Lobbies) then
            return "skip", "no free pad"
        end
        -- user, 2026-11-04: the Summer team does not clear tier 8, so a tiered portal from cfg.portal.highFrom up loads its own team (Portal Team (High Tier)).
        equipTeam(mode, (plan.depth or 0) >= cfg.portal.highFrom and cfg.team.portal_high or nil)
        Core.log("joiner", mode, plan.name, plan.depth and plan.depth > 0 and ("tier " .. plan.depth) or "")
        if Hub.Party then
            pcall(Hub.Party.prepare)
        end
        if plan.openLevel then
            Game.invoke("open_portal_level_new", plan.openLevel, { difficulty = "Hard", friends_only = true })
        else
            Game.invoke("use_portal", plan.portal, { friends_only = true })
        end
        -- 15 s: a pad that shows up late must not lead to a second use_portal (4 "portal not opened" in the logs, each followed by another call 3 s later)
        for _ = 1, 60 do
            pad = ownPortalPad()
            if pad then
                break
            end
            task.wait(0.25)
        end
    end
    if not pad then
        Core.log("joiner: portal not opened", plan.name)
        backoff[mode] = os.clock() + 30
        return "failed", "the portal did not open"
    end
    Core.save_config() -- before the teleport (OnTeleport does not fire)
    if Hub.Party then
        pcall(Hub.Party.wait_for_party, pad)
    end
    Game.invoke("request_start_game", pad.Name)
    task.wait(20)
    -- The pad stays ours: the next pass starts it again. Leaving it and opening the portal again may cost another portal (UNVERIFIED either way).
    return noTeleport(mode, pad)
end

local function joinPad(mode, plan)
    if not plan.folder then
        return "skip", "lobby pads not loaded"
    end
    if Hub.Party then
        pcall(Hub.Party.arrive)
    end -- Host Mode: a listed player who is still loading in
    if not alive() or cfg.paused then
        return "skip", "paused"
    end -- both can change during that wait
    local pad = freePad(plan.folder)
    if not pad then
        return "skip", "no free pad"
    end
    equipTeam(mode)
    Core.log("joiner", mode, plan.level or pad.Level.Value, plan.diff or "", pad.Name)
    if Game.invoke("request_join_lobby", pad.Name) ~= true then
        Core.log("joiner: join refused", mode, pad.Name)
        backoff[mode] = os.clock() + 15
        return "failed", "the pad was refused"
    end
    if plan.level and Game.invoke("request_lock_level", pad.Name, plan.level, true, plan.diff) ~= true then
        Core.log("joiner: lock refused", mode, plan.level)
        backoff[mode] = os.clock() + 60 -- it was join, refused, leave again every 3 s
        Game.invoke("request_leave_lobby", pad.Name)
        if plan.on_fail then
            plan.on_fail()
        end
        return "failed", "the stage was refused"
    end
    if plan.on_join then
        plan.on_join()
    end
    setPending(mode, plan)
    Core.save_config() -- before the teleport (OnTeleport does not fire)
    -- Pads preset by the server (challenge, daily) ignore request_start_game and start when their timer ends.
    if plan.level then
        task.wait(1)
        -- Party farming, Host Mode: wait for the listed players to be on the pad first.
        if Hub.Party then
            pcall(Hub.Party.wait_for_party, pad)
        end
        Game.invoke("request_start_game", pad.Name)
    end
    task.wait(plan.level and 20 or 90)
    local result, why = noTeleport(mode, pad)
    if result == "failed" then
        pcall(Game.invoke, "request_leave_lobby", pad.Name)
    end -- free the pad and let the next mode try
    return result, why
end

-- A match started from the Stadium lobby ends there again, and no other mode has a pad in it: back to the main lobby first ("public" is the game's own
-- Leave button). At most once a minute.
local function leaveArena(mode, hour)
    if os.time() - (cfg.arenaLeft or 0) < 60 then
        return "skip", "leaving the Stadium lobby"
    end
    cfg.arenaLeft = os.time()
    if hour then
        cfg.arenaHour = hour
    end
    Core.save_config()
    Core.log("joiner", mode, "needs the main lobby, arena_lobby_leave", pcall(Game.invoke, "arena_lobby_leave", "public"))
    task.wait(20)
    if not alive() then
        return "joined"
    end
    return "failed", "still in the Stadium lobby"
end

local warnedIdle = false
local function try(mode)
    if cfg.paused then
        return "skip", "paused"
    end
    -- Summer Hunt joins itself (team for the weather, matchmaking or pad): src/summer.lua. false = nothing to join now (waiting for Starfall), so the next mode runs.
    if mode == "summer" then
        if not (Hub.Summer and Core.config.summer and Core.config.summer.enable) then
            return "skip", "Auto Summer Hunt is off"
        end
        if Game.loader().IsArenaLobby then
            -- The Hunt's weather shows only in the main lobby: look once an hour (it changes on the hour), or a wait for Starfall would leave and come back forever.
            local hour = math.floor(workspace:GetServerTimeNow() / 3600)
            if cfg.arenaHour == hour then
                return "skip", "no Hunt to join this hour"
            end
            return leaveArena(mode, hour)
        end
        if Hub.Cycle then
            pcall(Hub.Cycle.mark, mode)
        end
        if Hub.Summer.join() then
            return "joined"
        end
        return "skip", Hub.Summer.idleWhy
    end
    -- Heaven's Stadium enters itself too (src/stadium.lua: Fight / Climb / Survival, main lobby -> Stadium lobby); its team loads first.
    if mode == "stadium" then
        if not (Hub.Stadium and Hub.Stadium.join and Core.config.stadium and Core.config.stadium.on) then
            return "skip", "Stadium Auto Play is off"
        end
        local blocked = Hub.Stadium.blocked()
        if blocked then
            return "skip", blocked
        end -- before the team load: the modes below play with their own team
        -- Two slots (user, 2026-12-14): Survival (Host / Join) has its own team, Fight and Climb share the other.
        local surv = tostring(Core.config.stadium.mode):find("Survival") ~= nil
        equipTeam("stadium", surv and cfg.team.stadium_survival or nil)
        if Hub.Cycle then
            pcall(Hub.Cycle.mark, mode)
        end
        if Hub.Stadium.join() then
            return "joined"
        end
        return "skip", Hub.Stadium.blocked()
    end
    local ok, plan, why = pcall(modes[mode])
    if not ok then
        Core.log("ERROR joiner", mode, plan)
        return "skip", "error"
    end
    if not plan then
        return "skip", why
    end
    if Game.loader().IsArenaLobby then
        return leaveArena(mode)
    end
    planLevel = plan.level
    local ap, mc = Core.config.autoplay, Core.config.macro
    if not warnedIdle and mode ~= "takedown" and not (ap and ap.enable) and not (mc and mc.play) then -- 13 matches in a row were lost with nothing placed (12-20, 12-26)
        warnedIdle = true
        Core.log("joiner: joining with Auto Play and Play Macro off, nothing will be placed")
        Core.emit("trouble", "Joined with Auto Play off")
        if Hub.UI then
            Hub.UI.Library:Notify("Auto Play is off: nothing will place units in the next match", 10)
        end
    end
    if Hub.Cycle then
        pcall(Hub.Cycle.mark, mode)
    end -- Cycle Farmer: this match counts toward the step
    table.clear(answers)
    if plan.mm and cfg[mode].mm then
        return joinQueue(mode, plan)
    end
    cfg.mmAt = nil -- a pad, portal or direct join is not a matchmade match
    if plan.direct then
        return joinDirect(mode, plan)
    end
    if plan.pad or plan.portal or plan.openLevel then
        return joinPortal(mode, plan)
    end
    return joinPad(mode, plan)
end

if Hub.mode == "lobby" then
    cfg.mmAt = nil -- back in the lobby: the last match is over
    task.spawn(function()
        task.wait(cfg.cooldown)
        for _ = 1, 60 do
            if Hub.Cycle then
                break
            end
            task.wait(0.5)
        end -- the Cycle Farmer module loads after this one
        local function pass()
            -- Summons, shops, stars and claims finish first (Lobby.hold), so a join does not cut a summon short.
            local hold = Hub.Lobby and Hub.Lobby.hold and Hub.Lobby.hold()
            -- Cycle Farmer: only the current step's mode is tried, whatever the per-mode switches say.
            local cyc = Hub.Cycle and Hub.Cycle.active()
            local en = {} -- the modes to try in priority order (names)
            for _, name in (cyc and { MODE_OF[cyc] } or Joiner.orderNames()) do
                if cyc or Joiner.modeEnabled(name) then
                    table.insert(en, name)
                end
            end
            status.next = en[2] or "-"
            if cfg.paused then
                status.now = "Paused"
            elseif hold then
                status.now = "Lobby jobs (summons, shops, claims)"
            elseif Hub.Party and Hub.Party.following() then
                status.now = "Following the host"
            else
                status.now = en[1] and (en[1] .. " (waiting)") or "Nothing to join"
                for _, label in en do
                    local mode = MODES[label]
                    if (backoff[mode] or 0) < os.clock() then
                        status.now = label .. " (trying)"
                        -- An error in a remote or a pad value used to end this loop for the whole lobby visit, with nothing in the hub log.
                        local ok, result, why = xpcall(try, debug.traceback, mode)
                        if not ok then
                            Core.log("ERROR joiner", mode, result)
                            backoff[mode] = os.clock() + 30
                            result, why = "skip", "error"
                        end
                        if cyc then
                            pcall(Hub.Cycle.report, result, why)
                        end
                        Joiner.reasons[label] = result ~= "joined" and (why or "waiting") or nil
                        status.now = ("%s (%s)"):format(label, result == "joined" and "joining" or why or "waiting")
                        local unset = why == "no world" or why == "no portal selected" or why == "no relic selected"
                        note(label, unset and (label .. " Joiner: " .. (why == "no world" and "no world selected" or why)) or nil)
                        if result == "failed" and (backoff[mode] or 0) < os.clock() then
                            backoff[mode] = os.clock() + 60
                        end
                        if result ~= "skip" then
                            break
                        end -- joining, or time went by: the lobby jobs and Pause are asked again before the next mode
                    end
                end
            end
        end
        while alive() do
            local ok, err = xpcall(pass, debug.traceback) -- an error in the lobby, cycle or party checks must not end joining for the visit
            if not ok then
                Core.log("ERROR joiner loop", err)
            end
            task.wait(ok and 3 or 30)
        end
    end)
end

-- UI
local Tabs = Hub.UI and Hub.UI.Tabs
if Tabs then
    local function set(t, key)
        return function(v)
            t[key] = v
            Core.save_config()
        end
    end
    local T = Tabs.Joiner

    local setting = T:AddLeftGroupbox("Auto Join Setting", "settings-2")
    setting:AddSlider(
        "JoinCooldown",
        {
            Text = "Joiner Cooldown",
            Suffix = " s",
            Tooltip = "Waits this long in the lobby before joining. 0 = off.",
            Default = cfg.cooldown,
            Min = 0,
            Max = 60,
            Rounding = 0,
            Callback = set(cfg, "cooldown"),
        }
    )

    -- Team Equipper: one team slot per joiner, named as on the in-game Teams screen.
    local team = T:AddLeftGroupbox("Team Loadout", "users")
    team:AddLabel(
        "Loads the chosen team slot right before that joiner starts, so it changes your equipped units. None keeps your hotbar.",
        true
    )
    local pd = Game.profile()
    local teamValues = { "None" }
    for i = 1, Game.data("GameplaySettings").NUM_TEAM_SLOTS or 6 do
        local l = pd and pd.loadouts_v2 and pd.loadouts_v2[tostring(i)]
        table.insert(teamValues, l and l.name and l.name ~= "" and ("%d - %s"):format(i, l.name) or ("Team " .. i))
    end
    for _, n in MODE_NAMES do
        local key = MODES[n]
        local cur = cfg.team[key]
        if key ~= "summer" and key ~= "takedown" then -- both equip their own team
            team:AddDropdown("JoinTeam" .. key, {
                Text = key == "stadium" and "Stadium Fight / Climb Team" or (n .. " Team"),
                Values = teamValues,
                Default = cur and teamValues[tonumber(cur) + 1] or "None",
                Callback = function(v)
                    cfg.team[key] = v and v ~= "None" and v:match("%d+") or nil
                    Core.save_config()
                end,
            })
        end
    end
    local survCur = cfg.team.stadium_survival
    team:AddDropdown("JoinTeamStadiumSurvival", {
        Text = "Stadium Survival Team",
        Tooltip = "Host Survival and Join Survival load this team. None = the Fight / Climb team.",
        Values = teamValues,
        Default = survCur and teamValues[tonumber(survCur) + 1] or "None",
        Callback = function(v)
            cfg.team.stadium_survival = v and v ~= "None" and v:match("%d+") or nil
            Core.save_config()
        end,
    })
    local highCur = cfg.team.portal_high
    team:AddDropdown("JoinTeamPortalHigh", {
        Text = "Portal Team (High Tier)",
        Tooltip = "Tiered portals from High Tier Team From up load this team instead of the Portal Team. None = the Portal Team for every tier.",
        Values = teamValues,
        Default = highCur and teamValues[tonumber(highCur) + 1] or "None",
        Callback = function(v)
            cfg.team.portal_high = v and v ~= "None" and v:match("%d+") or nil
            Core.save_config()
        end,
    })

    local MM_TIP =
        "Queues in Global Matchmaking instead of a solo pad; the hub types the game's captcha for you. Levels without matchmaking still use the pad."
    local world = T:AddLeftGroupbox("World Joiner", "globe")
    world:AddToggle("JoinWorld", { Text = "Auto Join World", Default = cfg.world.enable, Callback = set(cfg.world, "enable") })
    world:AddDropdown(
        "JoinWorldWorld",
        { Text = "Select World", Values = names("story"), Default = cfg.world.world, AllowNull = true, Callback = set(cfg.world, "world") }
    )
    world:AddDropdown(
        "JoinWorldAct",
        {
            Text = "Select Act",
            Values = { "Act 1", "Act 2", "Act 3", "Act 4", "Act 5", "Act 6", "Infinite" },
            Default = cfg.world.act,
            Callback = set(cfg.world, "act"),
        }
    )
    world:AddToggle("JoinWorldHard", { Text = "Hard Mode", Default = cfg.world.hard, Callback = set(cfg.world, "hard") })
    world:AddToggle(
        "JoinWorldMM",
        {
            Text = "Use Matchmaking",
            Tooltip = MM_TIP .. " Only Infinite acts support it.",
            Default = cfg.world.mm,
            Callback = set(cfg.world, "mm"),
        }
    )
    world:AddToggle(
        "JoinWorldHighest",
        {
            Text = "Join Highest",
            Tooltip = "Furthest unlocked story act, unless Select Act is Infinite.",
            Default = cfg.world.highest,
            Callback = set(cfg.world, "highest"),
        }
    )

    local legend = T:AddLeftGroupbox("Legend Joiner", "crown")
    legend:AddToggle("JoinLegend", { Text = "Auto Join Legend", Default = cfg.legend.enable, Callback = set(cfg.legend, "enable") })
    legend:AddDropdown(
        "JoinLegendWorld",
        {
            Text = "Select World",
            Values = names("legend"),
            Default = cfg.legend.world,
            AllowNull = true,
            Callback = set(cfg.legend, "world"),
        }
    )
    legend:AddDropdown(
        "JoinLegendStage",
        {
            Text = "Select Stage",
            Values = { "Stage 1", "Stage 2", "Stage 3", "Stage 4", "Stage 5", "Stage 6" },
            Default = cfg.legend.stage,
            Callback = set(cfg.legend, "stage"),
        }
    )
    legend:AddToggle(
        "JoinLegendMM",
        { Text = "Use Matchmaking", Tooltip = MM_TIP, Default = cfg.legend.mm, Callback = set(cfg.legend, "mm") }
    )

    local raid = T:AddRightGroupbox("Raid Joiner", "swords")
    raid:AddToggle("JoinRaid", { Text = "Auto Join Raid", Default = cfg.raid.enable, Callback = set(cfg.raid, "enable") })
    raid:AddDropdown(
        "JoinRaidWorld",
        { Text = "Select World", Values = names("raid"), Default = cfg.raid.world, AllowNull = true, Callback = set(cfg.raid, "world") }
    )
    raid:AddDropdown(
        "JoinRaidLevel",
        {
            Text = "Select Level",
            Values = { "Level 1", "Level 2", "Level 3", "Level 4", "Level 5" },
            Default = cfg.raid.level,
            Callback = set(cfg.raid, "level"),
        }
    )
    raid:AddToggle("JoinRaidMM", { Text = "Use Matchmaking", Tooltip = MM_TIP, Default = cfg.raid.mm, Callback = set(cfg.raid, "mm") })

    local art = T:AddRightGroupbox("Artifact Joiner", "gem")
    art:AddToggle(
        "JoinArtifact",
        {
            Text = "Auto Join Artifact Stage",
            Tooltip = "Joins this week's Artifact stage (Hard) on a raid pad. The stage changes weekly; the hub follows it.",
            Default = cfg.artifact.enable,
            Callback = set(cfg.artifact, "enable"),
        }
    )
    do -- this week's two stages (read when the hub loads: a stage that rotated out falls back to Auto)
        local stages = {}
        for _, wid in Game.artifact_worlds() do
            table.insert(stages, Worlds[wid].name)
        end
        art:AddDropdown(
            "JoinArtifactStage",
            {
                Text = "Select Stage",
                Tooltip = "Which of this week's two Artifact stages to join. Auto = the bonus stage first.",
                Values = stages,
                Default = cfg.artifact.stage,
                AllowNull = true,
                Callback = set(cfg.artifact, "stage"),
            }
        )
    end
    art:AddToggle(
        "JoinArtifactMM",
        { Text = "Use Matchmaking", Tooltip = MM_TIP, Default = cfg.artifact.mm, Callback = set(cfg.artifact, "mm") }
    )

    local REWARDS = { "StarFruit", "StarFruitGreen", "StarFruitRed", "StarFruitPink", "StarFruitBlue", "StarFruitEpic", "star_remnant" }
    local chal = T:AddRightGroupbox("Challenge Joiner", "trophy")
    chal:AddToggle(
        "JoinChallenge",
        { Text = "Auto Join Challenge", Default = cfg.challenge.enable, Callback = set(cfg.challenge, "enable") }
    )
    chal:AddDropdown(
        "JoinChallengeReward",
        {
            Text = "Select Reward",
            Tooltip = "Join only if the current challenge gives one of these. None selected = any. StarFruitEpic = Rainbow.",
            Values = REWARDS,
            Multi = true,
            Default = Core.keys(cfg.challenge.rewards),
            Callback = set(cfg.challenge, "rewards"),
        }
    )
    chal:AddToggle(
        "JoinChallengeMM",
        { Text = "Use Matchmaking", Tooltip = MM_TIP, Default = cfg.challenge.mm, Callback = set(cfg.challenge, "mm") }
    )

    local mansion = (Tabs.Mansion or T):AddLeftGroupbox("Infinity Mansion", "castle") -- its own tab (src/mansionpage.lua)
    mansion:AddToggle(
        "JoinMansion",
        {
            Text = "Auto Join Infinity Mansion",
            Tooltip = "Starts the highest room reached.",
            Default = cfg.mansion.enable,
            Callback = set(cfg.mansion, "enable"),
        }
    )
    mansion:AddToggle(
        "MansionAutoTeam",
        {
            Text = "Auto Team",
            Tooltip = "Brings your strongest team for each room, based on what the room resists.",
            Default = cfg.mansion.auto == true,
            Callback = set(cfg.mansion, "auto"),
        }
    )
    mansion:AddToggle(
        "MansionSmartSkip",
        {
            Text = "Smart Skip",
            Tooltip = "Skips a wave once it is nearly beaten. Works without Auto Skip Wave.",
            Default = cfg.mansion.skip == true,
            Callback = function(v)
                set(cfg.mansion, "skip")(v)
                if Hub.Match and Hub.Match.skipChanged then
                    Hub.Match.skipChanged()
                end
            end,
        }
    )
    mansion:AddToggle("JoinMansionHard", { Text = "Hard Mode", Default = cfg.mansion.hard, Callback = set(cfg.mansion, "hard") })
    mansion:AddToggle(
        "JoinMansionMM",
        {
            Text = "Use Matchmaking",
            Tooltip = MM_TIP .. " Rooms 1 to 100 only; higher rooms stay solo.",
            Default = cfg.mansion.mm,
            Callback = set(cfg.mansion, "mm"),
        }
    )

    local seen, PORTALS = {}, {}
    for _, d in Game.data("Items") do
        if d.item_group == "Portals" and d.usage and d.usage.type == "open_portal" and not seen[d.name] then
            seen[d.name] = true
            table.insert(PORTALS, d.name)
        end
    end
    table.sort(PORTALS)
    local portal = T:AddRightGroupbox("Portal Joiner", "orbit")
    portal:AddToggle(
        "JoinPortal",
        {
            Text = "Auto Join Portal",
            Tooltip = "Opens a portal from your inventory (one try each) and starts it solo.",
            Default = cfg.portal.enable,
            Callback = set(cfg.portal, "enable"),
        }
    )
    portal:AddDropdown(
        "JoinPortalSelect",
        {
            Text = "Select Portal",
            Tooltip = "Only these portals are opened. Empty = none.",
            Values = PORTALS,
            Multi = true,
            Default = Core.keys(cfg.portal.portals),
            Callback = set(cfg.portal, "portals"),
        }
    )
    portal:AddDropdown(
        "JoinPortalOrder",
        {
            Text = "Portal Tier Order",
            Tooltip = "Tiered portals (Sky Portal) are opened lowest or highest tier first. Portals without a tier, like the secret Explosion Mage's Portal, always come first.",
            Values = { "Lowest Tier First", "Highest Tier First" },
            Default = cfg.portal.order,
            Callback = set(cfg.portal, "order"),
        }
    )
    portal:AddSlider(
        "JoinPortalMin",
        {
            Text = "Lowest Tier",
            Suffix = " tier",
            Tooltip = "Tiered portals below this tier are skipped.",
            Default = cfg.portal.min,
            Min = 1,
            Max = 12,
            Rounding = 0,
            Callback = set(cfg.portal, "min"),
        }
    )
    portal:AddSlider(
        "JoinPortalMax",
        {
            Text = "Highest Tier",
            Suffix = " tier",
            Tooltip = "Tiered portals above this tier are skipped.",
            Default = cfg.portal.max,
            Min = 1,
            Max = 12,
            Rounding = 0,
            Callback = set(cfg.portal, "max"),
        }
    )
    -- One entry per modifier family (High Cost covers I to V), labelled with the tier I name from the game data.
    local famLabel, labels = {}, {}
    for id, m in Game.data("LevelModifiers") do
        if type(m) == "table" and m.name and family(id) == id then
            famLabel[id] = m.name
            table.insert(labels, m.name)
        end
    end
    table.sort(labels)
    local labelFam = {}
    for f, l in famLabel do
        labelFam[l] = f
    end
    local skipDefault = {}
    for f in cfg.portal.skip do
        if famLabel[f] then
            table.insert(skipDefault, famLabel[f])
        end
    end
    portal:AddDropdown("JoinPortalSkip", {
        Text = "Ignore Modifiers",
        Tooltip = "Portals carrying any of these modifiers (any tier, so High Cost skips I to V) are never opened or picked as the next portal.",
        Values = labels,
        Multi = true,
        Default = skipDefault,
        Callback = function(v)
            cfg.portal.skip = {}
            for l, on in v do
                if on and labelFam[l] then
                    cfg.portal.skip[labelFam[l]] = true
                end
            end
            Core.save_config()
        end,
    })
    portal:AddSlider(
        "JoinPortalHighFrom",
        {
            Text = "High Tier Team From",
            Suffix = " tier",
            Tooltip = "Tiered portals at or above this tier load Portal Team (High Tier) (the Vegito team, say). Below it the normal Portal Team, or your hotbar, is used.",
            Default = cfg.portal.highFrom,
            Min = 1,
            Max = 12,
            Rounding = 0,
            Callback = set(cfg.portal, "highFrom"),
        }
    )

    local daily = T:AddRightGroupbox("Daily Challenge Joiner", "calendar")
    daily:AddToggle(
        "JoinDaily",
        {
            Text = "Auto Join Daily Challenge",
            Tooltip = "Solo, from the daily pad.",
            Default = cfg.daily.enable,
            Callback = set(cfg.daily, "enable"),
        }
    )
    daily:AddToggle("JoinDailyMM", { Text = "Use Matchmaking", Tooltip = MM_TIP, Default = cfg.daily.mm, Callback = set(cfg.daily, "mm") })
end

-- A match is there: a pending Daily / Challenge counts as played once this really is one. LevelData can be missing for a moment after the teleport.
if Hub.mode == "match" then
    task.spawn(function()
        for _ = 1, 60 do
            if not alive() then
                return
            end
            local ok, stage = pcall(function()
                return Game.stage(Game.loader().LevelData)
            end)
            if ok and stage then
                local c = stage == "Daily Challenge" and cfg.daily or stage == "Challenge" and cfg.challenge
                if c and c.pending ~= nil then
                    c.done, c.pending = c.pending, nil
                    Core.save_config()
                    Core.log("joiner:", stage, "counts as played", c.done)
                end
                return
            end
            task.wait(1)
        end
    end)
end

Joiner.modes, Joiner.highest, Joiner.unlocked, Joiner.triesLeft = modes, highest, unlocked, triesLeft
Joiner.toggles = ENABLE -- mode name -> { config key, toggle id }
Joiner.mode_names, Joiner.mode_keys = MODE_NAMES, MODES -- the Cycle Farmer steps use the same mode names
-- False for a Misty Village stage the village clock has closed (the relic planner skips it).
Joiner.mistyWant = mistyWant
Joiner.ignoredMod = ignoredMod -- read from the executor to check the rotation and the Ignore Modifiers setting
Joiner.highCost = highCost -- read from the executor to check the rotation
function Joiner.open(levelId)
    return not (Levels[levelId] and Levels[levelId]._swordsmith) or mistyOpen(levelId)
end
return Joiner

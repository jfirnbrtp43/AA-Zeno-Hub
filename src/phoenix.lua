-- Phoenix (Mythic Flames, `marco_evolved`) Reincarnation: selling him at max upgrade gives +50% attack to every Phoenix placed after that sale (docs/features/phoenix.md).
-- Smart: the rest of the match is forecast from what the last waves really paid. Only when the rebirth leaves the team with more damage is one Phoenix upgraded
-- to max first (src/autoplay.lua, upgradeList), sold, and the others sold too where that pays; Auto Play places them again and upgrades by its own method.
local Hub = ...
local Core, Game = Hub.Core, Hub.Game
local LP = game:GetService("Players").LocalPlayer
local env = getgenv()

local cfg = Core.config.phoenix or {}
Core.config.phoenix = cfg
if cfg.enable == nil then
    cfg.enable = false
end
cfg.max, cfg.others, cfg.others_max = nil, nil, nil -- sliders / toggles of earlier builds

local Phoenix = {}
local ID = "marco_evolved"
local function alive()
    return env.ZenoHub == Hub
end

local Tabs = Hub.UI and Hub.UI.Tabs
if Tabs then
    local box = (Hub.Units and Hub.Units.box(ID)) or Tabs.Game:AddRightGroupbox("Phoenix", "flame") -- his page in the Units tab (docs/features/units-tab.md)
    box:AddToggle("PhoenixReincarnate", {
        Text = "Smart Auto Ability",
        Tooltip = "Rebirths your Phoenixes for +50% attack, only in matches long enough to pay it back.",
        Default = cfg.enable,
        Callback = function(v)
            cfg.enable = v
            Core.save_config()
        end,
    })
end

if Hub.mode ~= "match" then
    return Phoenix
end

-- One line of what decides his damage. `_buffs` lists every buff the game knows (a NumberValue each, 0 = off), so only non-zero ones are named;
-- `marco_reincarnate` is the Reincarnation counter (1 on a unit placed after the first sale, verified 2026-11-17).
local STATS = { "damage", "base_damage", "damage_multiplier", "buff_damage_multiplier", "buff_multiplier" }
local function snap(u)
    local st, parts, active = u._stats, {}, {}
    for _, name in STATS do
        local v = st:FindFirstChild(name)
        parts[#parts + 1] = ("%s %s"):format(name, v and tostring(v.Value) or "-")
    end
    local b = u:FindFirstChild("_buffs") or st:FindFirstChild("_buffs")
    for _, v in b and b:GetChildren() or {} do
        if v:IsA("ValueBase") and v.Value ~= 0 and v.Value ~= false and v.Value ~= "" and v.Name ~= "marco_reincarnate" then
            active[#active + 1] = v.Name .. "=" .. tostring(v.Value)
        end
    end
    local rc = b and b:FindFirstChild("marco_reincarnate")
    return ("up %s/%s | %s | reincarnate %s | active [%s]"):format(
        st.upgrade.Value,
        st.max_upgrade.Value,
        table.concat(parts, ", "),
        rc and tostring(rc.Value) or "-",
        table.concat(active, ", ")
    )
end
local function log(...)
    Core.log("phoenix", ...)
end

-- Damage of the attackers over the coming waves, and at the end, when the money always goes to the best damage per yen.
-- units: { lvl, goal, dps[0..goal], cost[1..goal], price, spent, mult, bonus = a Phoenix's multiplier after the rebirth (nil = another unit) }
-- plan: nil = play on; "rebirth" = one Phoenix to max first, then all of them sold and placed again; a number = only that unit is sold now.
local REFUND = 0.25 -- of total_spent (live 2026-11-17: 87,000 gave 21,750, 47,000 gave 11,750)
local function forecast(units, money, yen, waves, plan)
    local own, lead, total, now = {}, nil, 0, 0
    for i, u in units do
        own[i] = table.clone(u)
        if plan == "rebirth" and u.bonus and u.mult < u.bonus and (not lead or u.lvl > lead.lvl) then
            lead = own[i]
        end
    end
    local function sell(u)
        money += u.spent * REFUND - u.price
        u.lvl, u.spent, u.mult = 0, u.price, u.bonus
    end
    if type(plan) == "number" then
        sell(own[plan])
    end
    for _ = 1, waves * 4 do -- four looks a wave
        money += yen / 4
        while true do
            if lead and lead.lvl >= lead.goal then
                lead = nil
                for _, u in own do
                    if u.bonus and u.mult < u.bonus then
                        sell(u)
                    end
                end
            end
            local pick, best = lead, 0
            for _, u in lead and {} or own do
                local cost = 0
                for l = u.lvl + 1, u.goal do -- a level can slow him down and the next one make up for it
                    cost += u.cost[l]
                    local v = (u.dps[l] - u.dps[u.lvl]) * u.mult / math.max(cost, 1)
                    if v > best then
                        pick, best = u, v
                    end
                end
            end
            local cost = pick and pick.cost[pick.lvl + 1]
            if not cost or money < cost then
                break
            end
            money -= cost
            pick.lvl += 1
            pick.spent += cost
        end
        now = 0
        for _, u in own do
            now += u.dps[u.lvl] * u.mult
        end
        total += now
    end
    return total, now
end
-- More damage over the whole rest of the match and no weaker at its end. Started = the yen already went into one Phoenix: no margin, so it does not flip back and forth.
local function pays(units, money, yen, waves, plan, started)
    if waves <= 0 then
        return false, 0
    end
    local a, aEnd = forecast(units, money, yen, waves)
    local b, bEnd = forecast(units, money, yen, waves, plan)
    return b > a * (started and 1 or 1.03) and bEnd >= aEnd, a > 0 and b / a - 1 or 0
end

-- What a wave pays: the average of the last three full waves (money that comes in, without our own refunds).
local earned, lastMoney, waveAt, waves3 = 0, nil, nil, {}
local resource = LP:WaitForChild("_stats"):WaitForChild("resource")
table.insert(
    Hub.connections,
    resource.Changed:Connect(function(v)
        if lastMoney and v > lastMoney then
            earned += v - lastMoney
        end
        lastMoney = v
    end)
)
local function perWave(wave)
    if waveAt and wave < waveAt then
        waveAt, waves3 = nil, {} -- a new round in the same server
    end
    if wave ~= waveAt then
        if waveAt and wave > waveAt then
            table.insert(waves3, earned / (wave - waveAt))
            if #waves3 > 3 then
                table.remove(waves3, 1)
            end
        end
        waveAt, earned = wave, 0
    end
    if #waves3 == 0 then
        return nil
    end
    local sum = 0
    for _, v in waves3 do
        sum += v
    end
    return sum / #waves3
end

local sold, seen, blocked, pendingCount, pendingAt = 0, {}, false, nil, 0
local lead, buffed, lastPlan = nil, 0, nil -- the Phoenix that gets the money first; the other damage buffs on them (running average); last decision logged
table.insert(
    Hub.connections,
    { Disconnect = Core.on("game_finished", function()
        sold, seen, blocked, pendingCount = 0, {}, false, nil
        lead, buffed, lastPlan = nil, 0, nil
    end) }
)
function Phoenix.lead() -- read by src/autoplay.lua: only he and the farms are upgraded while this is set
    return cfg.enable and lead and lead.Parent and lead or nil
end

local function mine()
    local out, folder = {}, workspace:FindFirstChild("_UNITS")
    for _, u in folder and folder:GetChildren() or {} do
        local st = u:FindFirstChild("_stats")
        local owner = st and st:FindFirstChild("player")
        if owner and owner.Value == LP and st:FindFirstChild("id") and st.id.Value == ID then
            table.insert(out, u)
        end
    end
    return out
end

local function reinc(u) -- Reincarnation counter (0 = placed before the first sale)
    local b = u:FindFirstChild("_buffs") and u._buffs:FindFirstChild("marco_reincarnate")
    return b and b.Value or 0
end

local function readyToSell()
    if not cfg.enable or blocked then
        return false
    end
    if not (Hub.AutoPlay and Hub.AutoPlay.running and Hub.AutoPlay.running()) then
        return false
    end -- nobody would place him again
    local finished = workspace:FindFirstChild("_DATA") and workspace._DATA:FindFirstChild("GameFinished")
    if finished and finished.Value then
        return false
    end
    local last = workspace:FindFirstChild("_is_last_wave")
    if last and last.Value then
        return false
    end -- a sale on the last wave only loses the unit
    local hp = Game.state()
    return not (hp.hp and hp.max_hp and hp.hp < hp.max_hp / 2) and not Hub.AutoPlay.bossAlive() -- the team is weaker for a moment after a sale
end

-- The Phoenix to push to max (nil = play on as usual) and the one to sell now.
local function decide(yen, wave, bonus)
    local AP = Hub.AutoPlay
    if not cfg.enable or blocked or not yen or not (AP and AP.running and AP.running()) then
        return nil
    end
    local team, stop = AP.attackers(), AP.endWave()
    -- shortcut: no known end (Infinite, Survival) = wave 40, where most logged runs of both ended, and always 15 more; an account that gets further could use its own runs.
    local left = math.min((stop or math.max(40, wave + 15)) - wave, 60)
    local money, gain, best, maxed = resource.Value, 1 + 0.5 / (1 + math.max(buffed, 0)), nil, nil
    for i, t in team do
        t.mult = 1
        if t.id == ID then
            t.bonus = gain
            if reinc(t.unit) > 0 then
                t.mult = gain
            elseif not best or t.lvl > team[best].lvl or t.lvl == team[best].lvl and t.unit == lead then
                best = i
            end
        end
    end
    local function tell(text, more)
        if text ~= lastPlan then
            lastPlan = text
            log(("%s | wave %d, %d to go | %.0f yen a wave | damage %+.0f%%"):format(text, wave, left, yen, more * 100))
        end
    end
    if not best then
        return nil
    end
    if sold > 0 or bonus then -- the bonus is there: each Phoenix without it is sold if that still pays, lowest upgrade first
        table.sort(team, function(a, b)
            return a.lvl < b.lvl
        end)
        for i, t in team do
            if t.bonus and t.mult == 1 then
                local ok, more = pays(team, money, yen, left, i)
                if ok then
                    return nil, t.unit
                end
                tell("a Phoenix without the bonus stays", more)
            end
        end
        return nil
    end
    local u = team[best]
    maxed = u.lvl >= u.max
    if u.goal < u.max or not maxed and (u.cost[u.lvl + 1] or 0) <= 0 then
        return nil
    end -- his Upgrade Cap stops him below max, or the game gives no prices to reckon with
    local ok, more = pays(team, money, yen, left, "rebirth", lead ~= nil)
    tell(ok and "rebirth pays: one Phoenix to max first" or "no rebirth: not worth it in this match", more)
    if not ok then
        return nil
    end
    return u.unit, maxed and u.unit or nil
end

task.spawn(function()
    while alive() do
        local ok, err = pcall(function()
            local list, bonus, pick = mine(), false, nil
            for _, u in list do
                if not seen[u] then -- a Phoenix we have not looked at yet: log it once its stats settled
                    seen[u] = true
                    task.delay(2, function()
                        if u.Parent then
                            log(("new after %d sales | wave %d | %s"):format(sold, workspace._wave_num.Value, snap(u)))
                        end
                    end)
                end
                local st = u._stats
                if reinc(u) > 0 then
                    bonus = true
                end
                local b = st:FindFirstChild("buff_damage_multiplier")
                buffed += ((b and b.Value or 0) - (reinc(u) > 0 and 0.5 or 0) - buffed) * 0.02
            end
            -- After a sale wait until Auto Play has placed him again (or 30 s): selling the next one earlier could leave the team without Phoenix.
            local waiting = pendingCount and #list < pendingCount
            if waiting and os.clock() - pendingAt >= 30 then
                blocked, waiting = true, false
                log("Auto Play did not place him again in 30 s: stopping")
            end
            if not waiting then
                pendingCount = nil
            end
            local wave = workspace._wave_num.Value
            local yen = perWave(wave)
            if not waiting then
                lead, pick = decide(yen, wave, bonus)
            end
            if pick and not waiting and readyToSell() then
                local st = pick._stats
                local before, money = snap(pick), LP._stats.resource.Value
                local res = Game.invoke("sell_unit_ingame", pick)
                if res == true then
                    sold += 1
                    pendingCount, pendingAt = #list, os.clock()
                    earned -= st.total_spent.Value * REFUND
                    log(
                        ("sold #%d | wave %d | money %.0f | spent %s | %s"):format(
                            sold,
                            workspace._wave_num.Value,
                            money,
                            tostring(st.total_spent and st.total_spent.Value),
                            before
                        )
                    )
                else
                    blocked = true -- refused (unsellable, bad state): do not hammer the server, try again next match
                    log("sell refused:", tostring(res))
                end
            end
        end)
        if not ok then
            Core.log("ERROR phoenix", err)
            task.wait(3)
        end
        task.wait(0.5)
    end
end)

return Phoenix

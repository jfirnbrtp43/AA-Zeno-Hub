-- Rank finished tournament builds separately from untested lineups.
local Hub = ...
local Game, Gear = Hub.Game, Hub.Gear
local Tournament = {}
local BUFF = 1 -- a running buff cycle doubles its damage type (user, 2027-01-01); a 20 minute match runs it nearly throughout
local buffers = { erwin = "physical", wendy = "magic", leafa_evolved = "magic" }
local function selectable(d)
    return d and d.name and d.rarity and d.cost and d.cost > 0 and not d._defense
end
local function family(u)
    return u.name:split(" (")[1]
end

-- Preserve the attack at each level. The lobby omits newer units' upgrade data.
local function hitParts(a)
    local parts = {}
    local function add(shape, weight, ticks)
        if type(weight) == "number" and weight > 0 then
            local x = type(shape) == "table" and shape or {}
            table.insert(parts, { kind = x.type, size = x.radius or x.angle or x.width, weight = weight * (ticks or 1) })
        end
    end
    for _, part in a.aoe or {} do
        add(part.aoe_type, part.hit and part.hit.damage)
    end
    for _, dot in a.aoe_dot or {} do
        local part = dot.aoe or {}
        local ticks = dot.interval and dot.interval > 0 and dot.time and math.max(1, math.round(dot.time / dot.interval)) or 1
        add(part.aoe_type, part.hit and part.hit.damage, ticks)
    end
    for _, hit in a.hit or {} do
        add({ type = "single" }, hit.damage)
    end
    for _, hit in a.global_hit or {} do
        if not hit.hit_allies then
            add({ type = "global" }, hit.damage)
        end
    end
    return parts
end
local function stages(d, attacks)
    local result, attack, range, damage, cd = {}, d.primary_attack_no_upgrades, d.range, d.damage, d.attack_cooldown
    for i = 0, #(d.upgrade or {}) do
        local v = i == 0 and d or d.upgrade[i]
        attack, range = v.primary_attack or attack, v.range or range
        damage, cd = v.damage or damage, v.attack_cooldown or cd
        local stage = { cost = v.cost, damage = damage, attack_cooldown = cd, range = range, hits = hitParts(attacks[attack] or {}) }
        local extras = {}
        local function extra(id)
            if id and attacks[id] then
                table.insert(extras, { range = range, hits = hitParts(attacks[id]) })
            end
        end
        extra(v.active_attack)
        extra(v.upgrade_attack)
        for _, other in v.secondary_attacks or {} do
            extra(type(other) == "table" and other.id or other)
        end
        if #extras > 0 then
            stage.extras = extras
        end
        table.insert(result, stage)
    end
    return result
end

-- Upgrade data the lobby does not have. A match loads it for every unit any player in it has equipped, so each account keeps what it meets.
-- One file per unit: accounts on one computer share the folder and never write over each other's finds.
local STORE = "Zeno Hub/Data/unitdata"
local request = request or http_request or (syn and syn.request)
-- Finds are shared between computers here (tools/unitdata-worker): only the game's unit stats, nothing about the player.
local SHARED = "https://zeno-unitdata.pages.dev/units"
local Store = { cache = {}, shared = {} }
Tournament.Store = Store
local function readJson(path)
    if not isfile(path) then
        return nil
    end
    local ok, v = pcall(function()
        return game:GetService("HttpService"):JSONDecode(readfile(path))
    end)
    return ok and type(v) == "table" and v or nil
end
local function writeJson(path, v)
    if not isfolder(STORE) then
        makefolder(STORE)
    end
    writefile(path, game:GetService("HttpService"):JSONEncode(v))
end
function Store.get(id)
    if Store.cache[id] == nil then
        Store.cache[id] = readJson(STORE .. "/" .. id .. ".json") or false
    end
    return Store.cache[id] or Store.shared[id]
end
function Store.put(id, levels)
    writeJson(STORE .. "/" .. id .. ".json", levels)
    Store.cache[id] = levels
end
-- Anyone can write to the shared list: only well-formed stages are used, and describe() drops those that do not match the game's base stats.
local function wellFormed(levels)
    if type(levels) ~= "table" or #levels == 0 then
        return false
    end
    for _, s in levels do
        if type(s) ~= "table" or type(s.hits) ~= "table" or (s.cost ~= nil and type(s.cost) ~= "number") then
            return false
        end
        for _, k in { "damage", "attack_cooldown", "range" } do
            if type(s[k]) ~= "number" then
                return false
            end
        end
        for _, part in { s, table.unpack(type(s.extras) == "table" and s.extras or {}) } do
            if type(part) ~= "table" or type(part.hits) ~= "table" or type(part.range) ~= "number" then
                return false
            end
            for _, hit in part.hits do
                if type(hit) ~= "table" or (hit.size ~= nil and type(hit.size) ~= "number") or (hit.kind ~= nil and type(hit.kind) ~= "string") then
                    return false
                end
            end
        end
    end
    return true
end
-- At most one download an hour for all accounts on this computer.
function Store.download(fetch)
    local path = STORE .. "/_shared.json"
    local saved = readJson(path)
    if not saved or os.time() - (saved.at or 0) > 3600 then
        local ok, units = pcall(function()
            return game:GetService("HttpService"):JSONDecode(fetch(SHARED))
        end)
        if ok and type(units) == "table" then
            saved = { at = os.time(), units = units }
            writeJson(path, saved)
        else
            Hub.Core.log("unit data: shared list not reachable")
        end
    end
    for id, levels in saved and saved.units or {} do
        if wellFormed(levels) then
            Store.shared[id] = levels
        end
    end
end
-- Send finds not sent before. A failed send is tried again with the next one.
function Store.upload(units, post)
    local path = STORE .. "/_sent.json"
    local sent, out, n = readJson(path) or {}, {}, 0
    for id, levels in units do
        if not sent[id] and n < 40 then
            out[id] = levels
            n += 1
        end
    end
    if n == 0 or not post(SHARED, game:GetService("HttpService"):JSONEncode(out)) then
        return 0
    end
    for id in out do
        sent[id] = true
    end
    writeJson(path, sent)
    return n
end

local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return a == b
    end
    for k, v in a do
        if not same(v, b[k]) then
            return false
        end
    end
    for k in b do
        if a[k] == nil then
            return false
        end
    end
    return true
end
local function upgradable(d)
    return selectable(d) and d.upgrade and #d.upgrade > 0
end
-- Lobby: which units every client has the upgrades of. A match saves only the others.
function Store.baseline(units)
    local known, count, total = {}, 0, 0
    for id, d in units do
        if upgradable(d) then
            known[id] = true
        elseif selectable(d) then
            total += 1
            count += Store.get(id) and 1 or 0
        end
    end
    writeJson(STORE .. "/_lobby.json", known)
    return count, total
end
function Store.collect(units, attacks, seen)
    local known, found = readJson(STORE .. "/_lobby.json"), {}
    if not known then
        return found
    end
    for id, d in units do
        if not seen[id] and not known[id] and upgradable(d) then
            local levels = stages(d, attacks)
            if #levels[#levels].hits > 0 then
                seen[id] = true
                local old = readJson(STORE .. "/" .. id .. ".json")
                Store.put(id, levels)
                Store.found = Store.found or {}
                Store.found[id] = levels
                if not old then
                    table.insert(found, d.name)
                elseif not same(old, levels) then -- rebalanced: send it again
                    table.insert(found, d.name)
                    local sent = readJson(STORE .. "/_sent.json") or {}
                    sent[id] = nil
                    writeJson(STORE .. "/_sent.json", sent)
                end
            end
        end
    end
    return found
end

function Tournament.coverage(stage, rangeScale)
    local reach = (stage.range or 0) * rangeScale
    local labels = {}
    for _, hit in stage.hits do
        local s, kind = hit.size, hit.kind
        local label = "?"
        if kind == "single" then
            label = "Single"
        elseif kind == "global" then
            label = "Global"
        elseif kind == "full_aoe" then
            local r = s or reach
            label = ("Full %.1f"):format(r)
        elseif kind == "cone" and s then
            label = ("Cone %g deg / %.1f"):format(s, reach)
        elseif kind == "straight" and s then
            label = ("Line %g x %.1f"):format(s, reach)
        elseif kind == "target_aoe_circ" and s then
            label = ("Circle r%g"):format(s)
        end
        if not table.find(labels, label) then
            table.insert(labels, label)
        end
    end
    return #labels > 0 and table.concat(labels, " + ") or "?"
end

-- Only actual tournament results are ranked. Drafts use base stats and visible attack data.
local function buildKey(team, traitless)
    local keys = {}
    for _, o in team do
        local parts = { o.unit_id, o.uuid, o._equipped_relic or "" }
        local function append(value)
            if type(value) ~= "table" then
                table.insert(parts, tostring(value))
                return
            end
            local fields = {}
            for k in value do
                table.insert(fields, k)
            end
            table.sort(fields, function(a, b)
                return tostring(a) < tostring(b)
            end)
            for _, k in fields do
                table.insert(parts, tostring(k))
                append(value[k])
            end
        end
        if not traitless then
            append(o.traits)
        end
        append(o.trait_stats)
        append(o._artifact)
        append(o.further_modifiers and o.further_modifiers.cursed)
        table.insert(keys, table.concat(parts, "/"))
    end
    table.sort(keys)
    return table.concat(keys, "|")
end

local function better(a, b, rules)
    if rules.objective == "kills" then
        if a.kills ~= b.kills then
            return a.kills > b.kills
        end
        return rules.tiebreak == true and (a.damage or 0) > (b.damage or 0)
    end
    return a.damage > b.damage
end

function Tournament.record(week, team, stats, tiebreak)
    local objective = week.score_type
    if not week.tournament_id or #team == 0 or not stats or (objective ~= "kills" and objective ~= "damage") then
        return
    end
    local result = { kills = stats.kills, damage = stats.damage_dealt, ids = {}, key = buildKey(team, week.traitless) }
    if type(result[objective]) ~= "number" then
        return
    end
    for _, o in team do
        table.insert(result.ids, o.uuid)
    end
    local history = Hub.Core.config.tournamentResults
    if not history or history.week ~= week.tournament_id or history.objective ~= objective then
        history = { week = week.tournament_id, objective = objective, teams = {} }
        Hub.Core.config.tournamentResults = history
    end
    history.tiebreak = tiebreak
    for i, old in history.teams do
        if old.key == result.key then
            if not better(result, old, history) then
                return
            end
            table.remove(history.teams, i)
            break
        end
    end
    table.insert(history.teams, result)
    table.sort(history.teams, function(a, b)
        return better(a, b, history)
    end)
    Hub.Core.save_config()
end

local summonNotes = {
    megumi2_evolved = "Ritual replaces the caster after 6s. One Warlord at a time.",
    ainz_evolved = "One Shade Birth every 10 takedowns. Nihilism requires 12s in range.",
    elyssia_evolved = "Jellies explode on contact. One Eel every 5 takedowns, up to 3 for 60s.",
    giselle_evolved = "Only new minions receive Undead Blessing. No bonus to their caster.",
}
local function describe(o, d, attacks, scale)
    local levels = Store.get(o.unit_id)
    if
        d.upgrade and #d.upgrade > 0
        or not levels
        or not levels[1]
        or levels[1].damage ~= d.damage
        or levels[1].attack_cooldown ~= d.attack_cooldown
    then
        levels = stages(d, attacks)
    end
    local lines, prev = {}, nil
    if summonNotes[o.unit_id] then
        table.insert(lines, summonNotes[o.unit_id])
    end
    local price = 0
    for i, stage in levels do
        price = price and stage.cost and price + stage.cost
        local label = Tournament.coverage(stage, scale)
        if label ~= prev then
            if label ~= "?" or #lines == 0 then
                local cost = price and (" / %g yen"):format(price) or ""
                table.insert(lines, ("U%d %s%s"):format(i - 1, label == "?" and "Shape unavailable" or label, cost))
            end
            prev = label
        end
        for _, extra in stage.extras or {} do
            local other = Tournament.coverage(extra, scale)
            if other ~= "?" then
                table.insert(lines, ("U%d extra  %s"):format(i - 1, other))
            end
        end
    end
    if #levels == 1 and not d.farm_amount then
        table.insert(lines, "Upgrade data unavailable")
    end
    return table.concat(lines, "\n"), levels
end
local function applies(d, kind)
    kind = kind:gsub("_damage$", "")
    return (d._base_damage_type or "physical"):gsub("_damage$", "") == kind or (d._secondary_damage_types or {})[kind .. "_damage"]
end

function Tournament.plan(units, owned, rules)
    local attacks, modifiers = Game.data("Attacks"), Game.data("LevelModifiers")
    local room = Hub.Mansion.make(0, rules.weak, rules.strong, rules.mods, rules.weather)
    local blocked, noFarms, cap = {}, false, nil
    for _, mod in rules.mods do
        local def = modifiers[mod.id] or {}
        if def.block_damage_type then
            table.insert(blocked, def.block_damage_type)
        end
        cap = mod.enemy_cap or cap
        noFarms = noFarms or mod.id == "block_farms"
    end
    local L = Game.loader()
    local core = L.load_core_service(script, "UnitServiceCore")
    local session = L.load_client_service(script, "GUIService").session
    local candidates, pool, seenIds = {}, {}, {}
    local function consider(id, source, key)
        local d = units[id]
        if not selectable(d) or rules.banned[id] then
            return
        end
        local farm = (d.farm_amount or 0) > 0 or d._show_as_farm_unit
        if farm and noFarms then
            return
        end
        if not farm then
            for _, kind in blocked do
                if applies(d, kind) then
                    return
                end
            end
        end
        local o = table.clone(source)
        o.uuid, o.unit_id = source.uuid or key, id
        if rules.noTraits then
            o.traits, o.trait = {}, nil
        end
        seenIds[id] = true
        pool[o.uuid] = o
        local function stat(k)
            if o.preview then
                return 1
            end
            return core.calculate_static_stat_multiplier(o, o.xp or 0, k, session)
        end
        local ok, damage, cd, range = pcall(function()
            return stat("damage"), stat("attack_cooldown"), stat("range")
        end)
        if not ok or not damage or not cd or not range then
            return
        end
        local factor = 1
        for _, w in room.weak_against do
            if applies(d, w.damage_type) then
                factor = math.max(factor, 1 + w.amplification)
            end
        end
        for kind, value in room.resist do
            if applies(d, kind) then
                factor *= 100 / (100 + value)
            end
        end
        local lines, levels = describe(o, d, attacks, range * room.range)
        o.coverage = lines
        local last = levels[#levels]
        local summon = d.attributes and d.attributes.Summon
        local role = farm and "farm" or id == "giselle_evolved" and "zombie" or buffers[id] or summon and "summon" or "direct"
        if role == "direct" and (d._show_as_buff_unit or (d.damage or 0) <= 0 or (d.attack_cooldown or 0) <= 0) then
            return
        end
        local rate = (d.attack_cooldown or 0) * cd
        local power = rate > 0 and (d.damage or 0) * damage * factor / rate or 0
        local area = false
        for _, hit in last.hits do
            if hit.kind and hit.kind ~= "single" then
                area = true
            end
        end
        local entry = {
            hit = (d.damage or 0) * damage * factor,
            o = o,
            role = role,
            id = id,
            family = family(d),
            power = power,
            cd = rate,
            area = area,
            income = d.farm_amount or 0,
            kind = d._base_damage_type,
        }
        if #levels > 1 and role == "direct" and (last.attack_cooldown or 0) > 0 then
            entry.final = last.damage * damage * factor / (last.attack_cooldown * cd)
        end
        table.insert(candidates, entry)
    end
    for k, o in owned do
        consider(o.unit_id, o, k)
    end
    if not rules.owned then
        for id in units do
            if not seenIds[id] then
                consider(id, { preview = true, traits = {}, trait_stats = {} }, "catalog/" .. id)
            end
        end
    end
    local results, seen = {}, {}
    local function add(team, name, status)
        if #team == 0 or #results == 3 then
            return
        end
        local ids = {}
        for _, o in team do
            table.insert(ids, o.unit_id)
        end
        table.sort(ids)
        local key = table.concat(ids, ",")
        if seen[key] then
            return
        end
        seen[key] = true
        table.insert(results, { team = team, name = name, status = status })
    end
    local history = Hub.Core.config.tournamentResults
    if history and history.week == rules.week and history.objective == rules.objective then
        for _, record in history.teams do
            local team = {}
            for _, id in record.ids do
                if pool[id] then
                    table.insert(team, pool[id])
                end
            end
            if #team == #record.ids and record.key == buildKey(team, rules.noTraits) then
                add(team, "Best run", tostring(record[rules.objective]) .. " " .. rules.objective)
            end
        end
    end
    local function power(a, b)
        if a.power ~= b.power then
            return a.power > b.power
        end
        return a.o.uuid < b.o.uuid
    end
    table.sort(candidates, power)
    local fastest, full = {}, {}
    for _, c in candidates do
        if c.role == "direct" then
            table.insert(fastest, c)
            if c.final then
                table.insert(full, c)
            end
        end
    end
    -- On kill weeks keep the fastest hitters that no other entry beats on both cadence and hit damage.
    table.sort(fastest, function(a, b)
        if a.cd ~= b.cd then
            return a.cd < b.cd
        end
        return power(a, b)
    end)
    local frontier, highest = {}, 0
    for _, c in fastest do
        if c.hit > highest then
            table.insert(frontier, c)
            highest = c.hit
        end
    end
    fastest = frontier
    table.sort(full, function(a, b)
        if a.final ~= b.final then
            return a.final > b.final
        end
        return power(a, b)
    end)
    -- Alternate the strongest opening hit with faster, non-dominated alternatives.
    table.sort(fastest, function(a, b)
        if a.hit ~= b.hit then
            return a.hit > b.hit
        end
        return power(a, b)
    end)
    local leader = full[1]
    if leader then
        for _, c in full do
            if c.area and c.final > 0 and c.final < leader.final then
                local n = math.floor(leader.final / c.final) + 1
                if not cap or n <= cap then
                    c.o.coverage ..= ("\nMax attack beats %s hitting one target if it hits %d targets per cast."):format(
                        units[leader.id].name,
                        n
                    )
                end
            end
        end
    end
    local function draft(style, title, farms)
        local team, used, chosen = {}, {}, {}
        local function take(c)
            if not c or #team >= rules.slots or used[c.family] then
                return false
            end
            used[c.family] = true
            table.insert(team, c.o)
            table.insert(chosen, c)
            return true
        end
        local function pick(role)
            if role == "farm" then
                local best
                for _, c in candidates do
                    if c.role == role and not used[c.family] and (not best or c.income > best.income) then
                        best = c
                    end
                end
                if take(best) then
                    return best
                end
                return
            end
            for _, c in candidates do
                if c.role == role and take(c) then
                    return c
                end
            end
        end
        local order = style == "fast" and fastest or style == "full" and full or candidates
        local first
        if style == "summon" then
            first = pick("summon")
            if not first then
                return
            end
            if not rules.noBuffers then
                pick("zombie")
            end
        else
            for _, c in order do
                if c.role == "direct" and take(c) then
                    first = c
                    break
                end
            end
            if not first then
                return
            end
        end
        if style == "fast" and not room.nostun and not rules.noBuffers then
            for _, c in candidates do
                if c.id == "rukia_bankai_evolved" then
                    take(c)
                    break
                end
            end
        end
        for _ = 1, farms do
            pick("farm")
        end
        for _, c in order do
            if c.role == "direct" and take(c) and style == "fast" then
                pick("direct")
            end
        end
        for _, c in candidates do
            if c.role == "direct" then
                take(c)
            end
        end
        -- A buffer replaces the weakest attacker only when it adds more to the others of its damage type.
        local best, bestGain, at
        for _, b in not rules.noBuffers and candidates or {} do
            if (b.role == "physical" or b.role == "magic") and not used[b.family] then
                local weak
                for i, c in chosen do
                    if c ~= first and c.role == "direct" and c.id ~= "rukia_bankai_evolved" and (not weak or c.power < chosen[weak].power) then
                        weak = i
                    end
                end
                local gain = weak and -chosen[weak].power or 0
                for i, c in chosen do
                    if i ~= weak and c.kind == b.role then
                        gain += BUFF * c.power
                    end
                end
                if weak and gain > (bestGain or 0) then
                    best, bestGain, at = b, gain, weak
                end
            end
        end
        if best then
            team[at] = best.o
        end
        if #team == rules.slots or #results == 0 then
            if title == "Economy" then
                local hasFarm = false
                for _, o in team do
                    if units[o.unit_id].farm_amount then
                        hasFarm = true
                    end
                end
                if not hasFarm then
                    title = "Opening damage"
                end
            end
            add(team, title, "Trial")
        end
    end
    if rules.objective == "kills" then
        draft("fast", "Attack speed", 0)
    else
        draft("full", "Max attack", 0)
    end
    draft("base", "Economy", noFarms and 0 or 2)
    draft("summon", "Minion support", 1)
    draft("full", "Max attack", 1)
    draft("base", "Opening damage", 0)
    return results,
        "Only finished runs rank by "
            .. (rules.objective or "score")
            .. (rules.tiebreak and " with damage breaking ties." or ".")
            .. " Trials compare listed attack stats, not predicted scores. Conditional effects count through actual results. Missing units use base stats."
end

-- Place a score on a board ({ key, value }, highest first). The boards lag some minutes, so the player's own row is replaced by the saved score.
function Tournament.place(rows, key, value)
    local list, rank = {}, nil
    for _, r in rows do
        if tostring(r.key) ~= tostring(key) then
            table.insert(list, { key = r.key, value = r.value })
        end
    end
    if value then
        table.insert(list, { key = key, value = value, me = true })
    end
    table.sort(list, function(a, b)
        if a.value ~= b.value then
            return a.value > b.value
        end
        return b.me == nil and a.me == true
    end)
    for i, r in list do
        r.rank = i
        rank = r.me and i or rank
    end
    return list, rank
end

-- The leaders and the players around rank; a gap is where the rank jumps.
function Tournament.around(list, rank, top, near)
    local out = {}
    for i, r in list do
        if i <= top or rank and math.abs(i - rank) <= near then
            table.insert(out, r)
        end
    end
    return out
end

local function savedScore(week)
    local pd = Game.profile()
    local all = pd and pd.tournament_data and pd.tournament_data.tournament_scores
    return all and all[week.tournament_id]
end

-- Lobby only: the game answers nil in a match.
function Tournament.standing()
    local L = Game.loader()
    local service = L.load_client_service(script, "TournamentServiceClient")
    local week = service and service._TOURNAMENT
    if not week then
        return nil
    end
    local core = L.load_core_service(script, "TournamentServiceCore")
    local me = game:GetService("Players").LocalPlayer
    local tie, damage = core.uses_tiebreak(week), week.score_type == "damage"
    local bracket = core.get_bracket(me, week.tournament_id)
    local rows = Game.invoke("get_tournament_leaderboard", bracket)
    if type(rows) ~= "table" then
        return nil
    end
    local s = savedScore(week)
    local value = s and s.high_score and core.ranked_score(s.high_score, s.high_score_damage, tie)
    local function points(v)
        return (core.split_ranked_score(v, tie))
    end
    local out = { week = week.tournament_id, bracket = bracket, unit = damage and "damage" or "kills" }
    function out.text(v)
        local score, dealt = core.split_ranked_score(v, tie)
        return (damage and core.format_compact(score) or Hub.Core.commas(score)) .. (dealt and " / " .. core.format_compact(dealt) or "")
    end
    local function gap(a, b)
        local d = points(a) - points(b)
        if d == 0 and tie then
            local _, x = core.split_ranked_score(a, tie)
            local _, y = core.split_ranked_score(b, tie)
            return core.format_compact(x - y) .. " damage"
        end
        return (damage and core.format_compact(d) or Hub.Core.commas(d)) .. " " .. out.unit
    end
    out.list, out.rank = Tournament.place(rows, me.UserId, value)
    out.value = value
    if out.rank then
        local up, down = out.list[out.rank - 1], out.list[out.rank + 1]
        out.ahead = up and ("%s behind #%d"):format(gap(up.value, value), out.rank - 1)
        out.behind = down and ("%s ahead of #%d"):format(gap(value, down.value), out.rank + 1)
    end
    local ok, global = pcall(Game.invoke, "get_tournament_global_leaderboard")
    if ok and type(global) == "table" and #global > 0 then
        out.top = #global
        out.leader = global[1].value
        local last = global[#global].value
        if value then
            local _, rank = Tournament.place(global, me.UserId, value)
            if rank <= #global then
                out.global = "#" .. rank
            else
                out.global = ("%s short of the top %d"):format(gap(last, value), #global)
            end
        else
            out.global = ("Top %d starts at %s"):format(#global, out.text(last))
        end
    end
    return out
end

local names = {}
function Tournament.name(key)
    if not names[key] then
        local ok, name = pcall(function()
            return game:GetService("Players"):GetNameFromUserIdAsync(tonumber(key))
        end)
        if not ok then
            return tostring(key)
        end
        names[key] = name
    end
    return names[key]
end

-- After a tournament run: wait in the lobby for the saved score, then post the board once. Leaving early keeps it for the next lobby.
local function postRun()
    local run = Hub.Core.config.tournamentPost
    if not run then
        return
    end
    local board, saved
    for _ = 1, 8 do
        local ok, res = pcall(Tournament.standing)
        board = ok and res or nil
        if board and board.week ~= run.week then
            break
        end
        saved = board and board.value and board.value + 1 >= (run.score or 0) * 0.999
        if saved then
            break
        end
        task.wait(4)
    end
    if board and board.week == run.week then
        Hub.Core.log("tournament: placement", board.bracket, tostring(board.rank), "of", #board.list, "global", tostring(board.global), "saved", tostring(saved))
        local cfg = Hub.Core.config.webhook or {}
        if cfg.tournament ~= false and (cfg.url or "") ~= "" then
            local last = Hub.Core.config.tournamentRank
            local ok, why = Hub.Webhook.send(Hub.Webhook.tournamentEmbed(board, run, saved, last and last.week == board.week and last.rank))
            Hub.Core.log("webhook: tournament", ok and "sent" or "failed", tostring(why))
            if not ok then
                return
            end
        end
        if board.rank then
            Hub.Core.config.tournamentRank = { week = board.week, rank = board.rank }
        end
    elseif not board then
        return
    end
    Hub.Core.config.tournamentPost = nil
    Hub.Core.save_config()
end
if Hub.mode == "lobby" then
    task.spawn(function()
        local ok, err = pcall(postRun)
        if not ok then
            Hub.Core.log("ERROR tournament placement", err)
        end
    end)
end

local units = Game.data("Units")
if Hub.mode == "match" then
    local week = (Game.loader().LevelData or {})._tournament
    if week and week.tournament_id then
        local tie = Game.loader().load_core_service(script, "TournamentServiceCore").uses_tiebreak(week)
        Hub.Core.on("game_finished", function(result)
            if type(result) == "table" then
                local stats, score = result.stats or {}, result.tournament_stats or {}
                Hub.Core.log("tournament: game score", tostring(score.score), "best before", tostring(score.previous_score), "new best", tostring(score.is_new_high))
                Hub.Core.config.tournamentPost = {
                    week = week.tournament_id,
                    score = week.score_type == "damage" and stats.damage_dealt or stats.kills,
                    kills = stats.kills,
                    damage = stats.damage_dealt,
                }
                Hub.Core.save_config()
                Tournament.record(week, Gear.equippedTeam(), result.stats, tie)
            end
        end)
    end
    task.spawn(function()
        local attacks, seen = Game.data("Attacks"), {}
        while getgenv().ZenoHub == Hub do
            local ok, found = pcall(Store.collect, units, attacks, seen)
            if not ok then
                Hub.Core.log("ERROR unit data", found)
                break
            elseif #found > 0 then
                Hub.Core.log("unit data saved:", table.concat(found, ", "))
            end
            if request and Store.found then
                local up, n = pcall(Store.upload, Store.found, function(url, body)
                    local sentOk, res = pcall(request, { Url = url, Method = "POST", Headers = { ["Content-Type"] = "application/json" }, Body = body })
                    return sentOk and res and res.StatusCode == 200
                end)
                if not up then
                    Hub.Core.log("ERROR unit data upload", n)
                elseif n > 0 then
                    Hub.Core.log("unit data shared:", n)
                end
            end
            task.wait(30) -- players who join later bring their units
        end
    end)
elseif Hub.mode == "lobby" then
    -- Finds of older builds lived in this account's config.
    for id, levels in Hub.Core.config.tournamentAttacks or {} do
        if not Store.get(id) then
            Store.put(id, levels)
        end
    end
    Hub.Core.config.tournamentAttacks = nil
end
function Tournament.lobbyRules(owned)
    local service = Game.loader().load_client_service(script, "TournamentServiceClient")
    local week = service and service._TOURNAMENT
    if not week or not week.tournament_id then
        return nil
    end
    local current = {
        owned = owned,
        slots = 6,
        banned = {},
        week = week.tournament_id,
        objective = week.score_type,
        tiebreak = Game.loader().load_core_service(script, "TournamentServiceCore").uses_tiebreak(week),
    }
    current.noTraits = week.traitless or false
    current.weather, current.mods = week.weather or "None", week.levelmodifiers or {}
    current.boost, current.weak, current.strong = "None", week.weak_against or {}, week.strong_against or {}
    local summary =
        { "Tournament #" .. week.tournament_id, current.noTraits and "No traits" or "Traits on", "Weather / " .. current.weather }
    if week.score_type then
        table.insert(summary, "Score / " .. week.score_type)
    end
    if week.level_time_limit then
        table.insert(summary, ("%g min"):format(week.level_time_limit / 60))
    end
    for _, mod in current.mods do
        table.insert(summary, mod.id:gsub("_", " ") .. (mod.enemy_cap and " " .. mod.enemy_cap or ""))
    end
    for _, w in current.weak do
        table.insert(summary, ("%s +%g%%"):format(w.damage_type, w.amplification * 100))
    end
    for _, r in current.strong do
        table.insert(summary, ("%s resistance %g"):format(r.damage_type, r.resistance))
    end
    return current, summary, week
end
local tab = Hub.UI and Hub.UI.Tabs.Tournament
if not tab then
    return Tournament
end
local D, at = Hub.UIKit.draw, UDim2.fromOffset
for _, side in tab.Sides do
    side.Visible = false
end
local strip = tab:AddTopStrip(30)
local body =
    D.new("Frame", { Name = "Lineups", BackgroundTransparency = 1, Position = at(2, 40), Size = UDim2.new(1, -5, 1, -42) }, tab.Frame)
local title = D.text(strip, at(10, 0), UDim2.new(1, -390, 1, 0), "Tournament", 14, D.WHITE)
local owned, rev = true, 0
local refresh
local scope
scope = D.button(strip, UDim2.new(1, -298, 0, 3), at(128, 24), "My collection", D.PURPLE, function()
    owned = not owned
    scope.Text = owned and "My collection" or "All units"
    refresh()
end)
local showRules, showBoard
D.button(strip, UDim2.new(1, -376, 0, 3), at(72, 24), "Board", D.ROW, function()
    if showBoard then
        showBoard()
    end
end)
D.button(strip, UDim2.new(1, -164, 0, 3), at(72, 24), "Rules", D.ROW, function()
    if showRules then
        showRules()
    end
end)
D.button(strip, UDim2.new(1, -86, 0, 3), at(82, 24), "Refresh", D.ROW, function()
    refresh()
end)
local function effects(o)
    if o.preview then
        return "Unowned. Base stats only."
    end
    local service = Game.loader().load_client_service(script, "UnitPassivesClient")
    local lines = {}
    if o._artifact then
        local item = Game.data("Items")[o._artifact.i]
        table.insert(lines, "Artifact / " .. (item and item.name or o._artifact.i) .. " " .. (o._artifact.g or ""))
    end
    local function append(list)
        for _, effect in list or {} do
            local name = effect.name or effect.id or "Effect"
            local text = (effect.description or ""):gsub("<.->", "")
            local cooldown = effect.cooldown and effect.cooldown < 999999 and (" (%gs)"):format(effect.cooldown) or ""
            table.insert(lines, name .. cooldown .. "  " .. text)
        end
    end
    local passives = service.get_unit_passives(o)
    if not passives then
        return "Effects unavailable"
    end
    append(passives)
    append(service.get_unit_actives(o))
    return table.concat(lines, "\n")
end
local function render(page, week, teams, relics, note, summary)
    local detail = D.box(page, at(330, 0), UDim2.new(1, -330, 1, 0), D.DARK, D.LINE, 9)
    local selected
    local function clear()
        for _, v in detail:GetChildren() do
            if v:IsA("GuiObject") then
                v:Destroy()
            end
        end
    end
    local function rules()
        clear()
        D.text(detail, at(12, 8), at(240, 24), "Weekly rules", 16, D.WHITE)
        local sc = D.new("ScrollingFrame", {
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Position = at(10, 40),
            Size = UDim2.new(1, -20, 1, -48),
            CanvasSize = UDim2.new(),
            AutomaticCanvasSize = Enum.AutomaticSize.Y,
            ScrollBarThickness = 3,
        }, detail)
        for i, s in summary do
            local row = D.box(sc, at(2, 2 + (i - 1) * 34), UDim2.new(1, -10, 0, 28), D.ROW, D.LINE, 6)
            D.text(row, at(9, 0), UDim2.new(1, -14, 1, 0), s, 13, D.WHITE)
        end
        local label = D.text(sc, at(4, #summary * 34 + 6), UDim2.new(1, -14, 0, 0), note, 12, D.DIM)
        label.TextWrapped = true
        label.AutomaticSize = Enum.AutomaticSize.Y
    end
    local boardRev = 0
    local function board()
        clear()
        boardRev += 1
        local token = boardRev
        D.text(detail, at(12, 8), at(240, 24), "Leaderboard", 16, D.WHITE)
        local sc = D.new("ScrollingFrame", {
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Position = at(10, 40),
            Size = UDim2.new(1, -20, 1, -48),
            CanvasSize = UDim2.new(),
            AutomaticCanvasSize = Enum.AutomaticSize.Y,
            ScrollBarThickness = 3,
        }, detail)
        local status = D.text(sc, at(4, 0), UDim2.new(1, -14, 0, 20), "Reading the board...", 13, D.DIM)
        task.spawn(function()
            local ok, b = pcall(Tournament.standing)
            if not ok then
                Hub.Core.log("ERROR tournament board", b)
            end
            if token ~= boardRev or not status.Parent then
                return
            end
            if not ok or not b then
                status.Text = "Leaderboard unavailable."
                return
            end
            status.Text = ("Bracket %s   /   %s"):format(b.bracket, b.rank and ("#%d of %d"):format(b.rank, #b.list) or "no score yet")
            status.TextColor3 = D.WHITE
            local y = 22
            for _, line in { b.ahead or "", b.behind or "", b.global and "Global   " .. b.global or "" } do
                if line ~= "" then
                    D.text(sc, at(4, y), UDim2.new(1, -14, 0, 18), line, 12, D.DIM)
                    y += 18
                end
            end
            y += 4
            for _, r in b.list do
                local row = D.box(sc, at(2, y), UDim2.new(1, -10, 0, 26), r.me and D.PURPLE or D.ROW, D.LINE, 6)
                D.text(row, at(8, 0), at(30, 26), "#" .. r.rank, 12, D.WHITE)
                local who = D.text(row, at(40, 0), UDim2.new(1, -140, 1, 0), "", 12, D.WHITE)
                who.TextTruncate = Enum.TextTruncate.AtEnd
                D.text(row, UDim2.new(1, -102, 0, 0), at(96, 26), b.text(r.value), 12, D.WHITE, Enum.TextXAlignment.Right)
                y += 29
                task.spawn(function()
                    who.Text = Tournament.name(r.key)
                end)
            end
        end)
    end
    local first
    for i, result in teams do
        local plan = Gear.planRelics(result.team, relics)
        local row = D.box(page, at(0, 36 + (i - 1) * 101), at(320, 93), D.ROW, D.LINE, 8)
        D.text(row, at(10, 4), at(141, 24), result.name, 14, D.WHITE)
        D.text(row, at(150, 4), at(158, 24), result.status, 12, D.DIM, Enum.TextXAlignment.Right)
        for j, o in result.team do
            local mark
            local function pick()
                if selected then
                    selected(false)
                end
                selected = mark
                mark(true)
                clear()
                local info = Gear.curseInfo(o)
                local rec = plan.assign[o.uuid]
                D.cell(detail, at(10, 10), 58)(o.unit_id, nil, o)
                local name = D.text(detail, at(78, 8), UDim2.new(1, -84, 0, 38), info.name, 15, D.WHITE)
                name.TextWrapped = true
                D.text(
                    detail,
                    at(78, 46),
                    UDim2.new(1, -84, 0, 20),
                    o.preview and "Not owned" or (week.traitless and "Traits off" or info.trait),
                    12,
                    o.preview and D.AMBER or D.DIM
                )
                D.field(detail, 80, "Suggested relic", rec and rec.relic.name or "None", D.MINT, rec and rec.relic.item_id)
                D.field(detail, 142, "Curse target", info.role == "farm" and "Skip" or info.bestCombo, D.WHITE)
                if o.coverage then
                    D.text(detail, at(12, 208), at(230, 18), "Attacks and effects", 12, D.DIM)
                    local sc = D.new("ScrollingFrame", {
                        Position = at(12, 230),
                        Size = UDim2.new(1, -22, 1, -238),
                        CanvasSize = UDim2.new(),
                        AutomaticCanvasSize = Enum.AutomaticSize.Y,
                        ScrollBarThickness = 3,
                        BackgroundTransparency = 1,
                        BorderSizePixel = 0,
                    }, detail)
                    local label = D.text(sc, at(0, 0), UDim2.new(1, -8, 0, 0), o.coverage, 13, D.WHITE)
                    label.TextWrapped = true
                    label.AutomaticSize = Enum.AutomaticSize.Y
                    task.defer(function()
                        if not label.Parent then
                            return
                        end
                        local ok, extra = pcall(effects, o)
                        if label.Parent and extra ~= "" then
                            label.Text ..= "\n" .. (ok and extra or "Effects unavailable")
                        end
                    end)
                end
            end
            mark = D.portrait(row, at(9 + (j - 1) * 51, 34), 46, o, pick)
            if o.preview then
                D.text(row, at(9 + (j - 1) * 51, 78), at(46, 14), "Missing", 10, D.AMBER, Enum.TextXAlignment.Center)
            end
            first = first or pick
        end
    end
    local headline = { week.score_type or "Weekly", week.traitless and "No traits" or "Traits on" }
    if week.level_time_limit then
        table.insert(headline, ("%g min"):format(week.level_time_limit / 60))
    end
    D.text(page, at(6, 0), at(310, 28), table.concat(headline, "    /    "), 14, D.WHITE)
    if first then
        first()
    else
        D.text(page, at(6, 42), at(310, 28), "No eligible teams", 14, D.DIM)
        rules()
    end
    local assets = game:GetService("ReplicatedStorage"):FindFirstChild("DamageTypeIcons", true)
    local n = 0
    local function badge(kind, value, color)
        if n == 2 then
            return
        end
        local key = kind:gsub("_damage$", "")
        local row = D.box(page, at(n * 164, 342), at(156, 32), D.DARK, D.LINE, 7)
        local icon = assets and assets:FindFirstChild(key .. "_damage")
        if icon and icon:IsA("GuiObject") then
            local pic = icon:Clone()
            pic.AnchorPoint, pic.Position, pic.Size, pic.Visible = Vector2.zero, at(5, 4), at(24, 24), true
            pic.Parent = row
        end
        D.text(row, at(32, 0), at(122, 32), key .. " " .. value, 12, color)
        n += 1
    end
    for _, w in week.weak_against or {} do
        badge(w.damage_type, ("+%g%%"):format(w.amplification * 100), D.MINT)
    end
    for _, r in week.strong_against or {} do
        badge(r.damage_type, ("resist %g"):format(r.resistance), D.AMBER)
    end
    D.text(page, at(6, n > 0 and 378 or 342), at(310, 22), "Trials are unranked   /   Select a unit", 12, D.DIM)
    return rules, board
end
refresh = function(initial)
    rev += 1
    local token = rev
    showRules, showBoard = nil, nil
    body:ClearAllChildren()
    title.Text = "Tournament"
    local status = D.text(body, at(10, 8), UDim2.new(1, -20, 0, 30), "Reading lobby rules...", 14, D.DIM)
    if Hub.mode ~= "lobby" then
        status.Text = "Teams update automatically in the lobby."
        return
    end
    task.spawn(function()
        local page = D.new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
        local ok, err = pcall(function()
            local rules, summary, week = Tournament.lobbyRules(owned)
            for _ = 1, initial and 10 or 0 do
                if rules or rev ~= token then
                    break
                end
                task.wait(1)
                rules, summary, week = Tournament.lobbyRules(owned)
            end
            if rev ~= token then
                return
            end
            if not rules then
                status.Text = "Weekly rules unavailable. Try Refresh in the lobby."
                return
            end
            Store.download(function(url)
                return game:HttpGet(url)
            end)
            local have, missing = Store.baseline(units)
            table.insert(summary, ("Unit data / %d of %d collected"):format(have, missing))
            local teams, note = Tournament.plan(units, Gear.ownedUnits(), rules)
            if rev ~= token then
                return
            end
            local open, openBoard = render(page, week, teams, Gear.ownedRelics(), note, summary)
            if rev ~= token then
                return
            end
            title.Text = "Tournament #" .. week.tournament_id
            showRules, showBoard = open, openBoard
            status:Destroy()
            page.Parent = body
        end)
        if not page.Parent then
            page:Destroy()
        end
        if not ok and token == rev then
            status.Text = "Could not load teams. Try Refresh."
            Hub.Core.log("Tournament", tostring(err))
        end
    end)
end
refresh(true)
return Tournament

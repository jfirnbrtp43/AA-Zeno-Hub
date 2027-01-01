-- Run manually with Zeno loaded. Review the local JSON before sharing it. No upload.
local units = getgenv().ZenoHub.Game.data("Units")
local function fields(source, names)
    local out = {}
    for _, key in names do
        local value = source[key]
        if type(value) == "string" or type(value) == "boolean" or type(value) == "number" and math.abs(value) < math.huge then
            out[key] = value
        end
    end
    return out
end
local records = {}
for id, u in units do
    if type(id) == "string" and type(u) == "table" then
        local row = fields(u, {"name","rarity","cost","range","damage","attack_cooldown","spawn_cap","hill_unit","hybrid_placement","_base_damage_type","farm_amount"})
        if type(u.attributes) == "table" and u.attributes.Summon == true then row.summon = true end
        for key, enabled in u._secondary_damage_types or {} do
            if enabled == true and type(key) == "string" and key:match("_damage$") then
                row.elements = row.elements or {}
                table.insert(row.elements, key)
            end
        end
        if row.elements then table.sort(row.elements) end
        if type(u.upgrade) == "table" then
            for i, level in ipairs(u.upgrade) do
                local stats = fields(level, {"cost","range","damage","attack_cooldown","farm_amount"})
                for key, value in stats do row["upgrade." .. i .. "." .. key] = value end
            end
        end
        if next(row) then records[id] = row end
    end
end
local path = "zeno-units-" .. game:GetService("HttpService"):GenerateGUID(false) .. ".json"
writefile(path, game:GetService("HttpService"):JSONEncode(records))
return path

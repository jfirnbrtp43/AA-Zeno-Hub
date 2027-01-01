-- Client dump -> JSON of the game's Waves and Levels tables, for tools/smartplay/validate.py.
-- lune run tools/smartplay/export_tables.luau <dump src folder> <out.json>
local fs, luau, serde, process =
	require("@lune/fs"), require("@lune/luau"), require("@lune/serde"), require("@lune/process")
local src, out = process.args[1], process.args[2]

-- JSON has no mixed or sparse tables: anything that is not a plain list gets string keys.
local function plain(v)
	if type(v) ~= "table" then
		return if type(v) == "number" and (v ~= v or math.abs(v) == math.huge) then tostring(v) else v
	end
	local count, list = 0, {}
	for _ in v do
		count += 1
	end
	local isList = count > 0 and count == #v
	for k, x in v do
		list[if isList then k else tostring(k)] = plain(x)
	end
	return list
end

local all, skipped = { Waves = {}, Levels = {} }, {}
for _, file in fs.readDir(src) do
	local kind = file:match("^ReplicatedStorage%.src%.Data%.(%a+)%.")
	if all[kind] then
		local ok, res = pcall(function()
			return luau.load(fs.readFile(src .. "/" .. file), { debugName = file })()
		end)
		if ok and type(res) == "table" then
			for k, v in res do
				all[kind][k] = plain(v)
			end
		else
			table.insert(skipped, file) -- modules that touch Instances cannot run here
		end
	end
end
fs.writeFile(out, serde.encode("json", all))
print("skipped (needs Roblox):", table.concat(skipped, ", "))

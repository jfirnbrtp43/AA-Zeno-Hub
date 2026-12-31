-- proof of a pure reformat: comments out, one line, compiled, compared
local fs, luau, proc = require("@lune/fs"), require("@lune/luau"), require("@lune/process")
local function flat(s)
    s = s:gsub("\r\n", "\n")
    local out, i, n = {}, 1, #s
    while i <= n do
        local c = s:sub(i, i)
        if s:sub(i, i + 1) == "--" then
            local eq = s:match("^%-%-%[(=*)%[", i)
            if eq then local _, e = s:find("]" .. eq .. "]", i, true) i = e + 1
            else i = s:find("\n", i, true) or n + 1 end
            table.insert(out, " ")
        elseif c == '"' or c == "'" or c == "`" then
            local j = i + 1
            while s:sub(j, j) ~= c do if s:sub(j, j) == "\\" then j += 1 end j += 1 end
            table.insert(out, s:sub(i, j)) i = j + 1
        elseif s:match("^%[=*%[", i) then
            local eq = s:match("^%[(=*)%[", i)
            local _, e = s:find("]" .. eq .. "]", i, true)
            table.insert(out, s:sub(i, e)) i = e + 1
        else
            table.insert(out, c == "\n" and " " or c) i += 1
        end
    end
    return table.concat(out)
end
local a, b = proc.args[1], proc.args[2]
local same, diff = 0, 0
local files = { "loader.lua" }
for _, f in fs.readDir(b .. "/src") do if f:sub(-4) == ".lua" then table.insert(files, "src/" .. f) end end
local opt = { optimizationLevel = 1, debugLevel = 0 }
for _, f in files do
    local x, y = luau.compile(flat(fs.readFile(a .. "/" .. f)), opt), luau.compile(flat(fs.readFile(b .. "/" .. f)), opt)
    if x == y then same += 1 else diff += 1 print("DIFFERENT", f, #x, #y) end
end
print(same, "same", diff, "different")

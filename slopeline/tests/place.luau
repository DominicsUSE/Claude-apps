-- Is SLOPELINE.rbxl built from the scripts that are in src now?
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local place = roblox.deserializePlace(fs.readFile("SLOPELINE.rbxl"))
local count, bad = 0, {}
local function walk(dir, node)
	for _, f in fs.readDir(dir) do
		local path = dir .. "/" .. f
		if fs.isDir(path) then
			walk(path, node and node:FindFirstChild(f))
		else
			count += 1
			local name = f:match("^[^.]+")
			local script = if name == "init" then node else node and node:FindFirstChild(name)
			if not script then
				table.insert(bad, path .. " is missing")
			elseif script.Source ~= fs.readFile(path) then
				table.insert(bad, path .. " is an older one")
			end
		end
	end
end
walk("src/shared", place:GetService("ReplicatedStorage"):FindFirstChild("Shared"))
walk("src/server", place:GetService("ServerScriptService"):FindFirstChild("Server"))
walk("src/client", place:GetService("StarterPlayer").StarterPlayerScripts:FindFirstChild("Client"))
walk("src/first", place:GetService("ReplicatedFirst"))
for k = 1, math.min(#bad, 12) do print("  FAIL", bad[k]) end
print(string.format("%d scripts, %d not as in src%s", count, #bad, if #bad > 0 then ". Rebuild with: lune run build.luau" else ""))
process.exit(if #bad > 0 then 1 else 0)

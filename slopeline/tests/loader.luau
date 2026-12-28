-- Loads the game's ModuleScripts under Lune: gives each file a `script`-shaped
-- object so `require(script.Parent.X)` resolves to files on disk.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local Loader = {}
Loader.env = {
	Vector3 = roblox.Vector3, Vector2 = roblox.Vector2, CFrame = roblox.CFrame, Color3 = roblox.Color3,
	UDim = roblox.UDim, UDim2 = roblox.UDim2, Enum = roblox.Enum, Region3 = roblox.Region3,
	NumberRange = roblox.NumberRange, NumberSequence = roblox.NumberSequence, ColorSequence = roblox.ColorSequence,
	NumberSequenceKeypoint = roblox.NumberSequenceKeypoint, ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
	Rect = roblox.Rect, Font = roblox.Font,
}

local cache = {}
local function node(path)
	return setmetatable({ __path = path }, {
		__index = function(_, key)
			if key == "Parent" then return node((path:match("^(.*)/[^/]+$"))) end
			if key == "Name" then return path:match("([^/]+)$") end
			return node(path .. "/" .. key)
		end,
	})
end

function Loader.require(target)
	local path = if type(target) == "string" then target else target.__path
	if cache[path] ~= nil then return cache[path] end
	local source = fs.readFile(path .. ".luau")
	local env = table.clone(Loader.env)
	env.script = node(path)
	env.require = Loader.require
	-- roblox-only `typeof` names come from lune's datatypes already
	local fn = luau.load(source, { debugName = path, environment = env, injectGlobals = true, codegenEnabled = true })
	local result = fn()
	cache[path] = result
	return result
end
return Loader

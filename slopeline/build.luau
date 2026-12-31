-- Builds SLOPELINE.rbxl from src/. Run from this folder: lune run build.luau
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local Instance, Enum = roblox.Instance, roblox.Enum
local Vector3, CFrame, Color3, UDim2 = roblox.Vector3, roblox.CFrame, roblox.Color3, roblox.UDim2
local OUT = "SLOPELINE.rbxl"

local game = Instance.new("DataModel")
local function make(class, name, parent, props)
	local item = Instance.new(class)
	item.Name = name
	for k, v in props or {} do item[k] = v end
	item.Parent = parent
	return item
end

-- Every player loads all of this when joining, so models that nothing shows stay out: the ridges
-- that stood round the pass road before shared/Realm brought the real country.
local realm = fs.isDir("src/shared/Realm")
local function idle(path)
	return realm and path:match("/Alps/Massif%d+%.luau$") ~= nil
end

-- init.* turns its folder into the script itself, as Rojo does.
local count = 0
local function mount(dir, name, parent)
	local files = fs.readDir(dir)
	table.sort(files)
	local class, source = "Folder", nil
	for _, f in files do
		if f:match("^init%.") then
			class = if f == "init.server.luau" then "Script" elseif f == "init.client.luau" then "LocalScript" else "ModuleScript"
			source = fs.readFile(dir .. "/" .. f)
		end
	end
	local node = make(class, name, parent)
	if source then node.Source = source count += 1 end
	for _, f in files do
		local path = dir .. "/" .. f
		if fs.isDir(path) then
			mount(path, f, node)
		elseif not f:match("^init%.") and not idle(path) then
			local base, kind = f:match("^(.-)%.(%a+)%.luau$")
			local script = make(if kind == "client" then "LocalScript" elseif kind == "server" then "Script" else "ModuleScript", base or f:gsub("%.luau$", ""), node)
			script.Source = fs.readFile(path)
			count += 1
		end
	end
	return node
end

mount("src/shared", "Shared", game:GetService("ReplicatedStorage"))
mount("src/server", "Server", game:GetService("ServerScriptService"))
local starter = game:GetService("StarterPlayer")
local scripts = make("StarterPlayerScripts", "StarterPlayerScripts", starter)
make("StarterCharacterScripts", "StarterCharacterScripts", starter)
mount("src/client", "Client", scripts)
local first = game:GetService("ReplicatedFirst")
local loading = make("LocalScript", "Loading", first)
loading.Source = fs.readFile("src/first/Loading.client.luau")
count += 1

local world = game:GetService("Workspace")
world.StreamingEnabled = true
world.StreamingMinRadius = 512
world.StreamingTargetRadius = 1536
-- What a rider has left behind goes. The summit looks out over the very land the pass stands on,
-- drawn anew for the view, and the real ground of a finished run would stand in the middle of it.
world.StreamOutBehavior = Enum.StreamOutBehavior.Opportunistic
-- Riders follow the course by calculation, so a late chunk of scenery must not freeze them.
world.StreamingIntegrityMode = Enum.StreamingIntegrityMode.Disabled
world.FallenPartsDestroyHeight = -2000
world.Gravity = 196.2
make("Terrain", "Terrain", world)
starter.CharacterUseJumpPower = true
starter.GameSettingsAvatar = Enum.GameAvatarType.R15
starter.AvatarJointUpgrade = Enum.RolloutState.Disabled
starter.EnableMouseLockOption = false
starter.LoadCharacterAppearance = false -- everyone rides as a Slopeline rider; see shared/Body
local players = game:GetService("Players")
players.CharacterAutoLoads = false
players.RespawnTime = 1
local light = game:GetService("Lighting")
light.Technology = Enum.Technology.ShadowMap
-- What the graphics presets start from. Each client sets these again to suit its preset.
pcall(function()
	light.LightingStyle = Enum.LightingStyle.Realistic
	light.PrioritizeLightingQuality = true
end)
light.EnvironmentDiffuseScale = 1
light.EnvironmentSpecularScale = 1
light.GlobalShadows = true
light.Ambient = Color3.fromRGB(110, 118, 132)
light.OutdoorAmbient = Color3.fromRGB(128, 136, 150)
light.Brightness = 2.6
light.ClockTime = 14

-- What you see before pressing Play. The server removes it at start.
local note = make("Model", "PressPlay", world)
local function plate(name, size, at, color, material)
	return make("Part", name, note, { Size = size, CFrame = at, Color = color, Material = material or Enum.Material.SmoothPlastic, Anchored = true, TopSurface = Enum.SurfaceType.Smooth, BottomSurface = Enum.SurfaceType.Smooth })
end
plate("Post", Vector3.new(1, 16, 1), CFrame.new(0, 8, 0.8), Color3.fromRGB(150, 156, 164), Enum.Material.Metal)
plate("Edge", Vector3.new(30, 14, 0.6), CFrame.new(0, 16, 0.1), Color3.fromRGB(23, 25, 28))
local face = plate("Sign", Vector3.new(29, 13, 0.6), CFrame.new(0, 16, 0), Color3.fromRGB(214, 242, 30))
plate("Ground", Vector3.new(120, 1, 120), CFrame.new(0, -0.5, 0), Color3.fromRGB(58, 60, 64), Enum.Material.Asphalt)
local gui = make("SurfaceGui", "Gui", face, { Face = Enum.NormalId.Front, CanvasSize = roblox.Vector2.new(1160, 520), SizingMode = Enum.SurfaceGuiSizingMode.FixedSize })
local function line(text, y, size)
	make("TextLabel", "Line", gui, { BackgroundTransparency = 1, Position = UDim2.fromOffset(40, y), Size = UDim2.fromOffset(1080, size * 1.3), FontFace = roblox.Font.fromEnum(Enum.Font.Highway), Text = text, TextSize = size, TextColor3 = Color3.fromRGB(23, 25, 28) })
end
line("Slopeline", 60, 170)
line("Press Play. The mountains are built when the server starts.", 330, 46)
-- Lune's own CFrame.lookAt is transposed, so the view is written out: 34 studs in front, looking at +Z.
make("Camera", "Camera", world, { CFrame = CFrame.new(0, 14, -36) * CFrame.Angles(0, math.pi, 0), FieldOfView = 70 })

fs.writeFile(OUT, roblox.serializePlace(game))

-- Read it back: every script must have survived, byte for byte.
local back = roblox.deserializePlace(fs.readFile(OUT))
local found = 0
local wrote = {}
for _, d in game:GetDescendants() do
	if d:IsA("LuaSourceContainer") then wrote[d:GetFullName()] = d.Source end
end
for _, d in back:GetDescendants() do
	if d:IsA("LuaSourceContainer") then
		assert(wrote[d:GetFullName()] == d.Source and #d.Source > 40, d:GetFullName() .. " did not survive")
		found += 1
	end
end
assert(found == count, `{found} scripts in the file, {count} expected`)

-- And every file under src/ must be in it.
local sources = {}
for _, d in back:GetDescendants() do
	if d:IsA("LuaSourceContainer") then sources[d.Source] = true end
end
local function check(dir)
	for _, f in fs.readDir(dir) do
		local path = dir .. "/" .. f
		if fs.isDir(path) then check(path) elseif not idle(path) then assert(sources[fs.readFile(path)], path .. " was left out of the place") end
	end
end
check("src")
print(`{OUT}: {found} scripts, {math.floor(#fs.readFile(OUT) / 1024)} KB`)

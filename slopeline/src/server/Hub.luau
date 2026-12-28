--!strict
-- The summit station: spawn plaza, three start gates, garage, times wall.
-- Everything a player can walk up to is named in the table this returns.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Courses = require(Shared.Courses)
local Catalog = require(Shared.Catalog)
local Board = require(Shared.Board)
local Kit = require(script.Parent.Kit)
local Noise = require(script.Parent.Noise)
local Terrain = require(script.Parent.Terrain)

local Hub = {}

local part = Kit.part
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new

Hub.Centre = V(0, 1800, 9400)
Hub.Spawn = CFrame.new(Hub.Centre + V(0, 4, 46)) -- looks down -Z, toward the gates and the valley
Hub.Radius = 92

local PATH = rgb(112, 116, 124)
local TIMBER = rgb(150, 106, 68)
local DARK = rgb(52, 46, 44)
local WARM = rgb(255, 214, 140)

local COURSE_COLORS = { Alpine = rgb(92, 200, 242), Coastal = rgb(255, 107, 74), Neon = rgb(196, 92, 255) } :: { [string]: Color3 }

function Hub.ground(x: number, z: number): (number, number)
	local c = Hub.Centre
	local dx, dz = x - c.X, z - c.Z
	local d = math.sqrt(dx * dx + dz * dz)
	local out = math.max(d - Hub.Radius - 6, 0)
	-- Open to the view on -Z, sheltered by the ridge everywhere else.
	local facing = -dz / math.max(d, 1)
	local rise = if facing > 0.25 then -1.1 * Track.smooth((facing - 0.25) / 0.4) else 0.95 * Track.smooth((0.25 - facing) / 0.6)
	local h = c.Y - 1.4 + rise * out ^ 1.1 * 0.85
	if out > 0 then
		local wx, wz = Noise.warp(x, z, 150, 40)
		h += Noise.fbm(wx / 90, wz / 90, 2.2, 4) * 28 * math.clamp(out / 70, 0, 1)
		-- Crests on the sheltering ridge only; the view stays open.
		h += Noise.ridge(wx / 170, wz / 170, 6.4, 4) * 62 * Track.smooth(out / 140) * math.max(rise, 0)
	end
	return h, d - Hub.Radius
end

local function terrain()
	local chunks: { [number]: { number } } = {}
	local cx, cz = math.floor(Hub.Centre.X / 64), math.floor(Hub.Centre.Z / 64)
	for a = -7, 6 do
		for b = -7, 7 do
			chunks[(cx + a) * 65536 + cz + b] = { cx + a, cz + b }
		end
	end
	local limit = 330
	Terrain.fill(chunks, Hub.ground, function(x, y, z, slope, edge)
		if slope > 1.2 then
			return M.Rock
		end
		return M.Snow
	end, limit)
end

local function prompt(at: BasePart, action: string, object: string, id: string)
	local p = Instance.new("ProximityPrompt")
	p.ActionText = action
	p.ObjectText = object
	p.HoldDuration = 0
	p.MaxActivationDistance = 13
	p.RequiresLineOfSight = false
	p.Name = id
	p.Parent = at
end

local function displayBoard(parent: Instance, equipped: { [string]: string }, cf: CFrame, scale: number)
	local model = Board.build(equipped)
	model:ScaleTo(scale)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
		end
	end
	model.Parent = parent
	model:PivotTo(cf)
	return model
end

function Hub.build(parent: Instance): { [string]: any }
	local folder = Instance.new("Folder")
	folder.Name = "Hub"
	folder.Parent = parent
	local rng = Random.new(12)
	local O = CFrame.new(Hub.Centre)
	local out: { [string]: any } = { times = {} }

	-- Plaza
	local plaza = Kit.model(folder, "Plaza", true)
	part(plaza, V(8, Hub.Radius * 2, Hub.Radius * 2), O * CFrame.new(0, -4, 0) * CFrame.Angles(0, 0, math.pi / 2), PATH, M.Pavement, { shape = "Cylinder", collide = true, shadow = false })
	part(plaza, V(0.3, 124, 124), O * CFrame.new(0, 0.02, 0) * CFrame.Angles(0, 0, math.pi / 2), rgb(92, 96, 104), M.Asphalt, { shape = "Cylinder", shadow = false })
	part(plaza, V(0.3, 118, 118), O * CFrame.new(0, 0.06, 0) * CFrame.Angles(0, 0, math.pi / 2), PATH, M.Pavement, { shape = "Cylinder", shadow = false })
	-- Painted arrow running from spawn to the gates
	part(plaza, V(5, 0.1, 58), O * CFrame.new(0, 0.26, 4), Kit.Hi, M.SmoothPlastic, { shadow = false })
	for _, side in { -1, 1 } do
		part(plaza, V(5, 0.1, 18), O * CFrame.new(side * 4.6, 0.26, -20) * CFrame.Angles(0, side * math.rad(38), 0), Kit.Hi, M.SmoothPlastic, { shadow = false })
	end
	-- Rail along the drop
	for k = -16, 16 do
		local a = math.rad(k * 4.4)
		local cf = O * CFrame.Angles(0, -a, 0) * CFrame.new(0, 0, -Hub.Radius + 2)
		if math.abs(k) % 7 > 2 or math.abs(k) > 15 then
			part(plaza, V(7.2, 0.7, 0.5), cf * CFrame.new(0, 3.4, 0), rgb(168, 176, 186), M.Metal, { shadow = false })
			part(plaza, V(0.8, 4.2, 0.8), cf * CFrame.new(3.4, 1.8, 0), TIMBER, M.Wood, { shadow = false })
		end
		part(plaza, V(7.4, 14, 0.5), cf * CFrame.new(0, 6, -1), Kit.Ink, M.SmoothPlastic, { collide = true, alpha = 1, shadow = false })
	end
	-- Unseen wall round the rest, so nobody walks off the summit
	for k = 0, 35 do
		local cf = O * CFrame.Angles(0, math.rad(k * 10), 0) * CFrame.new(0, 14, -Hub.Radius - 5)
		part(plaza, V(18, 40, 1), cf, Kit.Ink, M.SmoothPlastic, { collide = true, alpha = 1, shadow = false })
	end

	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "Spawn"
	spawn.Size = V(14, 1, 14)
	spawn.CFrame = CFrame.new(Hub.Centre + V(0, -0.2, 46))
	spawn.Anchored = true
	spawn.Transparency = 1
	spawn.CanCollide = false
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.TopSurface = Enum.SurfaceType.Smooth
	spawn.Parent = plaza
	for _, d in spawn:GetChildren() do
		d:Destroy()
	end

	-- Course gates, fanned along the edge
	for k, id in Courses.Order do
		local def = Courses.ById[id]
		local color = COURSE_COLORS[id]
		local angle = math.rad((k - 2) * -31)
		local cf = O * CFrame.Angles(0, angle, 0) * CFrame.new(0, 0, -Hub.Radius + 14)
		local gate = Kit.model(folder, "Gate" .. id, true)
		part(gate, V(24, 0.4, 26), cf * CFrame.new(0, 0.1, -2), rgb(74, 78, 86), M.Asphalt, { shadow = false })
		-- The road tips over the edge, promising the drop
		part(gate, V(24, 2, 40), cf * CFrame.new(0, -5, -33) * CFrame.Angles(math.rad(-15), 0, 0), rgb(74, 78, 86), M.Asphalt, { shadow = false })
		for _, side in { -1, 1 } do
			part(gate, V(0.6, 0.1, 26), cf * CFrame.new(side * 10.6, 0.34, -2), Kit.Chalk, M.SmoothPlastic, { shadow = false })
			part(gate, V(0.6, 0.1, 40), cf * CFrame.new(side * 10.6, -5, -33) * CFrame.Angles(math.rad(-15), 0, 0) * CFrame.new(0, 1.05, 0), Kit.Chalk, M.SmoothPlastic, { shadow = false })
			part(gate, V(2.4, 24, 2.4), cf * CFrame.new(side * 13, 11, 0), Kit.Ink, M.Metal, { collide = true })
			part(gate, V(2.6, 2, 2.6), cf * CFrame.new(side * 13, 8, 0), color, M.Neon, { shadow = false })
			-- Feather flags
			part(gate, V(0.3, 15, 0.3), cf * CFrame.new(side * 17, 7, 5), Kit.Chalk, M.Metal, { shadow = false })
			part(gate, V(0.15, 11, 3.6), cf * CFrame.new(side * 17, 9, 3.2) * CFrame.Angles(math.rad(6), 0, 0), color, M.Fabric)
		end
		part(gate, V(30, 7.5, 2), cf * CFrame.new(0, 22, 0), Kit.Ink, M.Metal)
		local plate = part(gate, V(28.6, 6.2, 0.2), cf * CFrame.new(0, 22, 1.1), color, M.SmoothPlastic, { shadow = false })
		Kit.text(plate, Enum.NormalId.Back, def.name, Kit.Ink, 0.66)
		local small = part(gate, V(16, 2.6, 0.3), cf * CFrame.new(0, 16.8, 0.6), Kit.Ink, M.SmoothPlastic, { shadow = false })
		Kit.text(small, Enum.NormalId.Back, `{def.difficulty}, {string.format("%.1f", Courses.get(id).finishS / 1000)} km`, Kit.Chalk, 0.7, Enum.Font.BuilderSansBold)
		local pad = part(gate, V(8, 0.3, 8), cf * CFrame.new(0, 0.4, 6), color, M.Neon, { shadow = false, alpha = 0.35, name = "Pad" })
		prompt(pad, "Drop in", def.name, "Course_" .. id)
	end

	-- Garage: open front, board rack on the back wall
	local garage = Kit.model(folder, "Garage", true)
	local g = O * CFrame.new(-58, 0, 6) * CFrame.Angles(0, math.rad(-90), 0) -- opening faces the plaza (+X)
	part(garage, V(46, 0.6, 28), g * CFrame.new(0, 0.2, 0), rgb(86, 78, 72), M.WoodPlanks, { collide = true, shadow = false })
	part(garage, V(46, 18, 1.4), g * CFrame.new(0, 9, 13.6), DARK, M.WoodPlanks, { collide = true })
	for _, side in { -1, 1 } do
		part(garage, V(1.4, 18, 28), g * CFrame.new(side * 22.6, 9, 0), TIMBER, M.WoodPlanks, { collide = true })
		part(garage, V(1.8, 18, 1.8), g * CFrame.new(side * 21.6, 9, -13), DARK, M.Wood, { collide = true })
	end
	part(garage, V(52, 1.6, 36), g * CFrame.new(0, 19.6, -1) * CFrame.Angles(math.rad(7), 0, 0), rgb(120, 58, 44), M.RoofShingles)
	part(garage, V(52, 1.2, 35), g * CFrame.new(0, 21, -1) * CFrame.Angles(math.rad(7), 0, 0), rgb(238, 243, 248), M.Snow, { shadow = false })
	part(garage, V(20, 4.6, 0.6), g * CFrame.new(0, 15.4, -14.4), Kit.Ink, M.SmoothPlastic)
	local gplate = part(garage, V(19, 3.8, 0.2), g * CFrame.new(0, 15.4, -14.8), Kit.Hi, M.SmoothPlastic, { shadow = false })
	Kit.text(gplate, Enum.NormalId.Front, "Garage", Kit.Ink)
	for k, x in { -16, -8, 0, 8, 16 } do
		local boards = Catalog.BySlot.Board
		local decks = { "HiVis", "Glacier", "Coral", "Checker", "Violet" }
		part(garage, V(3.4, 0.4, 1.4), g * CFrame.new(x, 3.4, 12.4), TIMBER, M.Wood, { shadow = false })
		-- Stood on its tail, graphic outward
		displayBoard(garage, { Board = boards[k].id, Deck = decks[k], Wheels = ({ "Lime", "Aqua", "Cherry", "Smoke", "Ember" })[k] }, g * CFrame.new(x, 8.2, 12.6) * CFrame.Angles(math.rad(90), 0, 0) * CFrame.Angles(0, 0, math.pi) * CFrame.new(0, -0.6, 0), 1.35)
		part(garage, V(5, 0.4, 1), g * CFrame.new(x, 14.4, 11.6), WARM, M.Neon, { shadow = false })
	end
	local lamp = part(garage, V(30, 0.4, 1.2), g * CFrame.new(0, 17.4, 0), WARM, M.Neon, { shadow = false })
	local light = Instance.new("PointLight")
	light.Color, light.Range, light.Brightness = WARM, 34, 1.4
	light.Parent = lamp
	part(garage, V(12, 3.4, 4), g * CFrame.new(-12, 2, 0), TIMBER, M.WoodPlanks, { collide = true })
	displayBoard(garage, { Board = "Street", Deck = "Pine", Wheels = "Cream" }, g * CFrame.new(-12, 3.9, 0) * CFrame.Angles(0, math.rad(80), 0), 1.2)
	local gpad = part(garage, V(10, 0.3, 6), g * CFrame.new(4, 0.6, -8), Kit.Hi, M.Neon, { shadow = false, alpha = 0.4, name = "Pad" })
	prompt(gpad, "Open", "Garage", "Garage")

	-- Times wall
	local wall = Kit.model(folder, "Times", true)
	local t = O * CFrame.new(60, 0, 8) * CFrame.Angles(0, math.rad(90), 0)
	for k, id in Courses.Order do
		local cf = t * CFrame.new((k - 2) * -17, 11, if k == 2 then 3 else 0) * CFrame.Angles(0, (k - 2) * math.rad(14), 0)
		part(wall, V(15.4, 18, 1.2), cf, Kit.Ink, M.SmoothPlastic, { collide = true })
		for _, side in { -1, 1 } do
			part(wall, V(0.9, 22, 0.9), cf * CFrame.new(side * 7.2, -2, 0.8), rgb(120, 126, 134), M.Metal)
		end
		part(wall, V(15.4, 0.6, 1.4), cf * CFrame.new(0, 9.2, 0), COURSE_COLORS[id], M.Neon, { shadow = false })
		local face = part(wall, V(14.4, 17, 0.1), cf * CFrame.new(0, 0, -0.62), rgb(30, 33, 38), M.SmoothPlastic, { shadow = false, name = "Times" .. id })
		out.times[id] = face
	end

	-- Monument: a board standing on its tail over the plaza
	local monument = Kit.model(folder, "Monument", true)
	part(monument, V(4, 13, 13), O * CFrame.new(0, 1, 66) * CFrame.Angles(0, 0, math.pi / 2), rgb(142, 146, 152), M.Rock, { shape = "Cylinder", collide = true })
	displayBoard(monument, { Board = "Longboard", Deck = "HiVis", Wheels = "Cherry" }, O * CFrame.new(0, 17, 66) * CFrame.Angles(math.rad(82), 0, 0) * CFrame.Angles(0, 0, math.pi), 4)

	-- Snack kiosk, benches, fire, fans
	local extras = Kit.model(folder, "Extras", true)
	Kit.house(extras, O * CFrame.new(-34, 0.2, 70) * CFrame.Angles(0, math.rad(-154), 0), 30, 13, 20, rgb(196, 160, 118), M.WoodPlanks, rgb(120, 58, 44), M.RoofShingles, WARM)
	Kit.house(extras, O * CFrame.new(38, 0.2, 68) * CFrame.Angles(0, math.rad(152), 0), 34, 22, 20, rgb(232, 224, 208), M.Plaster, rgb(70, 62, 60), M.RoofShingles, WARM)
	for _, b in { { -24, 14, 20 }, { 26, 18, -24 }, { -22, 34, 60 }, { 24, 38, -60 } } do
		local cf = O * CFrame.new(b[1], 0, b[2]) * CFrame.Angles(0, math.rad(b[3]), 0)
		part(extras, V(9, 0.6, 2.6), cf * CFrame.new(0, 2, 0), TIMBER, M.WoodPlanks, { collide = true })
		part(extras, V(9, 1.6, 0.4), cf * CFrame.new(0, 3.6, 1.2), TIMBER, M.WoodPlanks)
		for _, x in { -3.6, 3.6 } do
			part(extras, V(0.6, 2, 2.2), cf * CFrame.new(x, 1, 0), DARK, M.Metal)
		end
	end
	for k = 0, 7 do
		part(extras, V(2.6, 2, 1.4), O * CFrame.new(30, 0.8, -8) * CFrame.Angles(0, k * math.pi / 4, 0) * CFrame.new(0, 0, 3.6), rgb(128, 130, 136), M.Rock)
	end
	local ember = part(extras, V(3.4, 1, 3.4), O * CFrame.new(30, 0.7, -8), rgb(255, 128, 44), M.Neon, { shadow = false })
	local fire = Instance.new("Fire")
	fire.Size, fire.Heat = 7, 8
	fire.Parent = ember
	-- Quarter pipe for scale and swagger
	local pipe = O * CFrame.new(-30, 0, -34) * CFrame.Angles(0, math.rad(38), 0)
	for k = 0, 8 do
		local a0, a1 = math.rad(k * 9), math.rad((k + 1) * 9)
		local r = 13
		local p0, p1 = V(0, r - r * math.cos(a0), r * math.sin(a0)), V(0, r - r * math.cos(a1), r * math.sin(a1))
		part(extras, V(18, 0.8, (p1 - p0).Magnitude + 0.15), pipe * CFrame.lookAt((p0 + p1) / 2, p1) * CFrame.new(0, -0.4, 0), rgb(186, 140, 92), M.WoodPlanks, { collide = true })
	end
	part(extras, V(18, 0.8, 7), pipe * CFrame.new(0, 10.6, 16.4), rgb(186, 140, 92), M.WoodPlanks, { collide = true })
	part(extras, V(18.4, 0.7, 0.7), pipe * CFrame.new(0, 11, 13), rgb(200, 206, 212), M.Metal, { shape = "Cylinder" })
	for _, x in { -8.6, 8.6 } do
		part(extras, V(0.8, 10.6, 7), pipe * CFrame.new(x, 5.3, 16.4), TIMBER, M.WoodPlanks, { collide = true })
	end
	for _, f in { { 33, -2, 200 }, { 36, -12, 110 }, { 24, -13, 20 }, { -38, 30, 250 }, { -14, -48, 10 }, { 12, -50, -20 }, { 46, 36, 90 } } do
		Kit.fan(extras, O * CFrame.new(f[1], 0.2, f[2]) * CFrame.Angles(0, math.rad(f[3]), 0), rng)
	end

	-- Trees up the ridge and peaks across the valley
	local trees = Kit.model(folder, "Trees", true)
	for _ = 1, 95 do
		local a = rng:NextNumber(math.rad(-20), math.rad(200))
		local d = Hub.Radius + rng:NextNumber(14, 170)
		local x, z = Hub.Centre.X + math.cos(a) * d, Hub.Centre.Z + math.sin(a) * d
		Kit.pine(trees, V(x, (Hub.ground(x, z)), z), rng:NextNumber(0.9, 1.8), rng, 0.7)
	end
	local far = Kit.model(folder, "Peaks", true)
	for k = 1, 11 do
		local a = math.rad(-90 + (k - 6) * 13 + rng:NextNumber(-4, 4))
		local d = rng:NextNumber(1300, 2100)
		local w = rng:NextNumber(800, 1350)
		local h = w * rng:NextNumber(0.6, 0.85)
		local at = Hub.Centre + V(math.cos(a) * d, -rng:NextNumber(420, 620), math.sin(a) * d)
		local cf = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 1.5), 0)
		Kit.pyramid(far, w, h, cf, rgb(96, 108, 126):Lerp(rgb(128, 138, 152), rng:NextNumber()), M.Rock, { shadow = false })
		Kit.pyramid(far, w * 0.5, h * 0.5, cf * CFrame.new(0, h * 0.506, 0), rgb(238, 243, 248), M.Snow, { shadow = false })
	end
	terrain()
	return out
end

return Hub

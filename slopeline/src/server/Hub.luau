--!strict
-- The summit village: spawn plaza, three start gates, garage and times wall. World/SummitVillage
-- has what stands round the back of it: houses, the street up to the church, the cable car.
-- Everything a player can walk up to is named in the table this returns.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Courses = require(Shared.Courses)
local Catalog = require(Shared.Catalog)
local Board = require(Shared.Board)
local Kit = require(script.Parent.Kit)
local StandIns = require(script.Parent.World.StandIns)
local summitVillage = require(script.Parent.World.SummitVillage)
local Places = require(Shared.Places)
local Noise = require(Shared.Noise)
local Terrain = require(script.Parent.Terrain)

local Hub = {}

local part = Kit.part
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new

Hub.Centre = Places.Hub
Hub.Spawn = CFrame.new(Hub.Centre + V(0, 4, 46)) -- looks down -Z, toward the gates and the valley
Hub.Radius = 92

local hex = Color3.fromHex
local WINTER = 0.95 -- how deep in snow the models are
local TRODDEN, SETTS, KERB, ASPHALT = hex("DFE6EC"), hex("73716D"), hex("8E8A82"), hex("515356")
local LARCH, WEATHERED, DARK, STONE = hex("645041"), hex("7D6E5E"), hex("463A31"), hex("928D84")
local IRON, STEEL = hex("4A4D4C"), hex("9DA3A8")
local WORN, CREAM = hex("CFCEC8"), hex("E4DFD3") -- paint on the road, paint on wood
local WARM = rgb(255, 214, 140)

-- Each course's colour, as paint that has been out in the weather.
local COURSE_COLORS = { Alpine = hex("4E8CA6"), Coastal = hex("B5583F"), Neon = hex("7E5E9C") } :: { [string]: Color3 }

-- The village street, `along` studs from the plaza: how far it has wandered to one side, how
-- far it has climbed.
local STREET = 250
local function street(along: number): (number, number)
	return 30 * math.sin(along / 95), math.max(along, 0) * 0.13
end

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
	-- Level ground for the houses round the back and along the street.
	if facing < 0.3 then
		h += (c.Y - 1.4 - h) * (1 - Track.smooth((out - 40) / 60)) * Track.smooth((0.3 - facing) / 0.25)
		local along = dz - Hub.Radius
		if along > -20 and along < STREET + 80 then
			local bend, climb = street(along)
			local near = (1 - Track.smooth((math.abs(dx - bend) - 48) / 60)) * (1 - Track.smooth((along - STREET) / 70))
			h += (c.Y - 1.4 + climb - h) * near
		end
	end
	return h, d - Hub.Radius
end

-- A wooden hut on the market: a counter one can lean on, goods, a light, and a winter on the roof.
local function stall(parent: Instance, cf: CFrame, timber: Color3, trim: Color3, goods: { Color3 }, rng: Random)
	part(parent, V(10, 3, 4.9), cf * CFrame.new(0, 1.6, 0.7), timber, M.WoodPlanks, { collide = true })
	part(parent, V(10.8, 0.3, 5.5), cf * CFrame.new(0, 3.25, 0.4), DARK, M.Wood, { shadow = false })
	part(parent, V(10, 5.4, 0.3), cf * CFrame.new(0, 5.9, 3), timber, M.WoodPlanks)
	local pitch, ridge = math.rad(35), 0.6
	for _, x in { -5, 5 } do
		part(parent, V(0.3, 5.4, 4.4), cf * CFrame.new(x, 5.9, 0.9), timber, M.WoodPlanks)
		part(parent, V(0.6, 8.6, 0.6), cf * CFrame.new(x, 4.3, -1.6), DARK, M.Wood)
		for _, z in { -1, 1 } do
			part(parent, V(0.3, 2.1, 3), cf * CFrame.new(x, 9.6, ridge + z * 1.5) * CFrame.Angles(0, if z > 0 then math.pi else 0, 0), timber, M.WoodPlanks, { shape = "Wedge", shadow = false })
		end
	end
	for _, z in { -1, 1 } do
		local slope = cf * CFrame.new(0, 9.5, ridge + z * 2.2) * CFrame.Angles(z * pitch, 0, 0)
		part(parent, V(12, 0.3, 5.5), slope, DARK, M.WoodPlanks)
		part(parent, V(12.2, 0.9, 5.4), slope * CFrame.new(0, 0.6, 0), Kit.Snow, M.Snow, { shadow = false })
	end
	part(parent, V(9.4, 0.8, 0.2), cf * CFrame.new(0, 8, -1.8), trim, M.Wood, { shadow = false })
	for k = 1, 3 do -- crates, tipped toward whoever looks
		local crate = cf * CFrame.new(-6 + k * 3, 3.9, -0.5) * CFrame.Angles(math.rad(-14), 0, 0)
		part(parent, V(2.6, 0.8, 2), crate, WEATHERED, M.WoodPlanks, { shadow = false })
		part(parent, V(2.2, 0.5, 1.6), crate * CFrame.new(0, 0.35, 0), goods[k], M.Pebble, { shadow = false })
		part(parent, V(1.2, rng:NextNumber(1, 1.7), 1.2), cf * CFrame.new(-6 + k * 3 + rng:NextNumber(-0.6, 0.6), 4.2, 1.8), goods[(k + 1) % 3 + 1], M.Plaster, { shadow = false })
	end
	part(parent, V(0.7, 0.9, 0.7), cf * CFrame.new(0, 7.5, 0.4), WARM, M.Neon, { shadow = false, tag = "Lamp" })
end

-- A string of bulbs from a to b.
local function lights(parent: Instance, a: Vector3, b: Vector3, sag: number)
	Kit.wire(parent, a, b, sag, 6, 0.12, Kit.Ink)
	local n = math.floor((b - a).Magnitude / 5)
	for k = 1, n - 1 do
		local t = k / n
		part(parent, V(0.55, 0.7, 0.55), CFrame.new(a:Lerp(b, t) - V(0, sag * 4 * t * (1 - t) + 0.5, 0)), WARM, M.Neon, { shape = "Ball", shadow = false })
	end
end

-- A flat disc or strip on the ground, its top `y` over the plaza.
local function round(parent: Instance, x: number, z: number, y: number, r: number, color: Color3, material: Enum.Material)
	part(parent, V(0.3, r * 2, r * 2), CFrame.new(Hub.Centre + V(x, y - 0.15, z)) * CFrame.Angles(0, 0, math.pi / 2), color, material, { shape = "Cylinder", shadow = false })
end
local function strip(parent: Instance, cf: CFrame, y: number, wide: number, long: number, color: Color3, material: Enum.Material)
	part(parent, V(wide, 0.1, long), cf * CFrame.new(0, y - 0.05, 0), color, material, { shadow = false })
end
-- An arrowhead on the ground that points to -Z.
local function chevron(parent: Instance, cf: CFrame, y: number, size: number, color: Color3)
	for _, side in { -1, 1 } do
		strip(parent, cf * CFrame.new(side * size * 0.32, 0, 0) * CFrame.Angles(0, side * math.pi / 4, 0), y + side * 0.004, size * 0.2, size, color, M.Concrete)
	end
end

-- What a prompt hangs on: a steel plate let into the ground, framed in its colour, that points the way in.
local function pad(parent: Instance, cf: CFrame, wide: number, long: number, color: Color3): BasePart
	part(parent, V(wide + 0.9, 0.5, long + 0.9), cf * CFrame.new(0, -0.1, 0), color, M.SmoothPlastic, { shadow = false })
	local plate = part(parent, V(wide, 0.3, long), cf, hex("3E4246"), M.DiamondPlate, { shadow = false, name = "Pad" })
	chevron(parent, cf * CFrame.new(0, 0, -0.4), 0.2, 3.6, color)
	chevron(parent, cf * CFrame.new(0, 0, 1.6), 0.2, 3.6, color)
	return plate
end

-- Square, market and terrace: what lies and stands about between the gates and the houses.
local function square(folder: Instance, O: CFrame, rng: Random)
	-- Snow trodden hard, setts where it has been cleared, and asphalt where the boards roll.
	local ground = Kit.model(folder, "Ground", true)
	round(ground, 0, 0, 0.04, 72, SETTS, M.Cobblestone)
	for _, way in { { 0, 18 }, { 74, 15 }, { -45, 11 }, { -90, 9 } } do
		strip(ground, O * CFrame.Angles(0, math.rad(180 + way[1]), 0) * CFrame.new(0, 0, -81), 0.05, way[2], 24, SETTS, M.Cobblestone)
	end
	for k, r in { 12, 11.2, 4.2, 3.6 } do -- a ring of paler stone laid where everybody arrives
		round(ground, 0, 46, 0.04 + k * 0.02, r, if k % 2 == 1 then KERB else SETTS, if k % 2 == 1 then M.Slate else M.Cobblestone)
	end
	round(ground, 0, -24, 0.08, 49, KERB, M.Slate)
	round(ground, 0, -24, 0.12, 48, ASPHALT, M.Asphalt)
	for k = 0, 27 do -- the edge the snow has crept back over
		local deg = k * 360 / 28 + rng:NextNumber(-4, 4)
		local clear = math.abs(deg) < 9 or deg > 351 or math.abs(deg - 74) < 9 or math.abs(deg - 315) < 7 or math.abs(deg - 270) < 6 or math.abs(deg - 180) < 46
		if not clear then
			local a, r = math.rad(deg), rng:NextNumber(70, 75)
			round(ground, math.sin(a) * r, math.cos(a) * r, 0.14 + k * 0.004, rng:NextNumber(4, 9), TRODDEN, M.Snow)
		end
	end
	for k, p in { { -33, 47, 6 }, { 42, 30, 5 }, { 20, 58, 5.5 }, { -11, 72, 4.5 }, { 57, -27, 6 } } do -- and what the shovels left
		for j = 0, 2 do
			local r = p[3] * (1 - j * 0.28)
			round(ground, p[1] + math.sin(k + j * 2.3) * j * r * 0.95, p[2] + math.cos(k + j * 2.3) * j * r * 0.95, 0.1 + k * 0.012 + j * 0.02, r, TRODDEN, M.Snow)
		end
	end
	-- The line from the spawn to the gates
	for z = 28, 1, -6 do
		strip(ground, O * CFrame.new(0, 0, z), 0.15, 0.5, 3.4, WORN, M.Concrete)
	end
	for k, id in Courses.Order do
		local gate = CFrame.Angles(0, math.rad((k - 2) * -31), 0)
		local a, b, c = V(0, 0, -4), V(0, 0, -34), gate * V(0, 0, -62)
		local n = if k == 2 then 8 else 10
		for j = 0, n do
			local t = j / n
			local p = a:Lerp(b, t):Lerp(b:Lerp(c, t), t)
			local way = b:Lerp(c, t) - a:Lerp(b, t)
			if k ~= 2 and j < 2 then
				continue -- they part from the middle one only where there is room beside it
			elseif j < n - 1 then
				strip(ground, O * CFrame.lookAt(p, p + way), 0.15 + k * 0.004, 0.5, 3, WORN, M.Concrete)
			else
				chevron(ground, O * CFrame.lookAt(p, p + way), 0.16, 6, COURSE_COLORS[id])
			end
		end
	end

	local rail = Kit.model(folder, "Rail", true)
	for k = -12, 16 do
		local far = math.abs(k)
		if far > 9 or far == 3 or far == 4 then -- open where the roads go over the edge
			local cf = O * CFrame.Angles(0, -math.rad(k * 4.4), 0) * CFrame.new(0, 0, -Hub.Radius + 2)
			part(rail, V(7.2, 0.7, 0.5), cf * CFrame.new(0, 3.3, 0), WEATHERED, M.Wood)
			part(rail, V(7.2, 0.6, 0.4), cf * CFrame.new(0, 1.7, 0), WEATHERED, M.Wood, { shadow = false })
			part(rail, V(7, 0.35, 0.7), cf * CFrame.new(0, 3.8, 0), Kit.Snow, M.Snow, { shadow = false })
			part(rail, V(0.9, 4.4, 0.9), cf * CFrame.new(3.4, 1.8, 0), DARK, M.Wood)
		end
	end

	-- The market between the well and the shops, with strings of lights over it.
	local market = Kit.model(folder, "Market", true)
	StandIns.put(market, "Villagewell", O * CFrame.new(0, 0, 66), WINTER, 1, 1.2)
	local stalls = {
		{ -40, 58, hex("66564A"), hex("8A443B"), { hex("9A4B3F"), hex("B08B4A"), hex("6F7D52") } },
		{ -26, 68, hex("7D6E5E"), hex("55684F"), { hex("A07C55"), hex("C7B48E"), hex("6E5340") } },
		{ 34, 64, hex("6E6157"), hex("556A7A"), { hex("C9CED2"), hex("5F7C92"), hex("A9AE6A") } },
		{ 47, 54, hex("8A7B69"), hex("8F7440"), { hex("7F4E60"), hex("CFC3A6"), hex("56705F") } },
	}
	for _, m in stalls do
		local at = O * CFrame.new(m[1], 0.1, m[2])
		stall(market, CFrame.lookAt(at.Position, V(Hub.Centre.X, at.Y, Hub.Centre.Z + 20)), m[3], m[4], m[5], rng)
	end
	local posts: { Vector3 } = {}
	for _, p in { { -52, 40 }, { -20, 80 }, { 20, 80 }, { 52, 38 } } do
		part(market, V(0.6, 20, 0.6), O * CFrame.new(p[1], 9, p[2]), DARK, M.Wood)
		table.insert(posts, (O * CFrame.new(p[1], 18.4, p[2])).Position)
	end
	for k = 1, #posts - 1 do
		lights(market, posts[k], posts[k + 1], 3)
	end
	StandIns.put(market, "Noticeboard", O * CFrame.new(13.5, 0, 84) * CFrame.Angles(0, 0.3, 0), WINTER, 1)
	StandIns.put(market, "Sled", O * CFrame.new(-33, 0, 72.5) * CFrame.Angles(0, 0.9, 0), WINTER, 1)
	StandIns.put(market, "Woodpile", O * CFrame.new(42, 0, -16) * CFrame.Angles(0, 0.6, 0), WINTER, 1)
	for _, p in { { -64, 47, 2, 0.42 }, { 65, 45, 4, 0.9 } } do
		local cf = O * CFrame.new(p[1], 0, p[2]) * CFrame.Angles(0, p[1], 0)
		local m = Kit.model_of(market, "SpruceLoaded", cf, p[4], WINTER, p[3])
		StandIns.tree(m, cf, "Spruce", p[3], p[4], WINTER);
		(m:FindFirstChildWhichIsA("BasePart") :: BasePart).CanCollide = true
	end
	-- Where the plough has pushed it all
	for _, d in { { 17, 87, 0.8 }, { -17, 87, 0.7 }, { 49, 87, 1 }, { 66, 87, 1.2 }, { 80, 86, 1 }, { 97, 88, 0.9 }, { 143, 88, 0.8 }, { -152, 88, 0.8 } } do
		Kit.model_of(market, "Drift", O * CFrame.Angles(0, math.rad(-d[1]), 0) * CFrame.new(0, 0, -d[2]) * CFrame.Angles(0, rng:NextNumber(-0.3, 0.3), 0), d[3], 1, rng:NextInteger(1, 3))
	end

	-- The terrace where the menu's rider stands: stone, out over the valley, nothing tall behind.
	local deck = Kit.model(folder, "Terrace", true)
	local s = Places.Showroom
	part(deck, V(12, 27, 27), s * CFrame.new(0, -6, 0) * CFrame.Angles(0, 0, math.pi / 2), STONE, M.Cobblestone, { shape = "Cylinder", collide = true })
	part(deck, V(12, 24, 24), s * CFrame.new(0, -5.97, 0) * CFrame.Angles(0, 0, math.pi / 2), WEATHERED, M.WoodPlanks, { shape = "Cylinder", shadow = false })
	for deg = -90, 90, 15 do
		local cf = s * CFrame.Angles(0, math.rad(180 + deg), 0) * CFrame.new(0, 0, -12.6)
		part(deck, V(0.5, 3.4, 0.5), cf * CFrame.new(0, 1.7, 0), IRON, M.Metal, { shadow = false })
		if deg < 90 then
			local mid = s * CFrame.Angles(0, math.rad(187.5 + deg), 0) * CFrame.new(0, 0, -12.5)
			part(deck, V(3.4, 0.35, 0.6), mid * CFrame.new(0, 3.3, 0), LARCH, M.Wood, { shadow = false })
			for y = 0.7, 2.7, 0.65 do
				part(deck, V(3.3, 0.1, 0.1), mid * CFrame.new(0, y, 0), STEEL, M.Metal, { shadow = false })
			end
			part(deck, V(3.3, 0.3, 0.8), mid * CFrame.new(0, 3.6, 0), Kit.Snow, M.Snow, { shadow = false })
		end
	end
	for _, side in { -1, 1 } do
		local at = s * CFrame.new(side * 11, 0, 3.4)
		part(deck, V(3, 1.8, 3), at * CFrame.new(0, 0.9, 0), STONE, M.Cobblestone)
		local cf = at * CFrame.new(0, 1.7, 0) * CFrame.Angles(0, side, 0)
		StandIns.tree(Kit.model_of(deck, "MountainPineLoaded", cf, 0.26, WINTER, 1), cf, "MountainPine", 1, 0.26, WINTER)
		part(deck, V(0.7, 0.8, 0.7), s * CFrame.new(side * 10.4, 1.2, -3), WARM, M.Neon, { shadow = false, tag = "Lamp" })
		part(deck, V(1, 1, 1), s * CFrame.new(side * 10.4, 0.4, -3), IRON, M.Metal, { shadow = false })
	end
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
			d.CastShadow = false -- they hang against a wall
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
	part(plaza, V(8, Hub.Radius * 2, Hub.Radius * 2), O * CFrame.new(0, -4, 0) * CFrame.Angles(0, 0, math.pi / 2), TRODDEN, M.Snow, { shape = "Cylinder", collide = true, shadow = false })
	for k = -16, 16 do -- unseen, along the drop
		local cf = O * CFrame.Angles(0, -math.rad(k * 4.4), 0) * CFrame.new(0, 0, -Hub.Radius + 2)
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

	-- Course gates, fanned along the edge: larch on stone feet, under a little roof
	for k, id in Courses.Order do
		local def = Courses.ById[id]
		local color = COURSE_COLORS[id]
		local angle = math.rad((k - 2) * -31)
		local cf = O * CFrame.Angles(0, angle, 0) * CFrame.new(0, 0, -Hub.Radius + 14)
		local gate = Kit.model(folder, "Gate" .. id, true)
		part(gate, V(24, 0.4, 26), cf * CFrame.new(0, -0.05, -2), ASPHALT, M.Asphalt, { shadow = false })
		-- The road tips over the edge, promising the drop
		local drop = cf * CFrame.new(0, -5, -33) * CFrame.Angles(math.rad(-15), 0, 0)
		part(gate, V(24, 2, 40), drop, ASPHALT, M.Asphalt, { shadow = false })
		for _, side in { -1, 1 } do
			strip(gate, cf * CFrame.new(side * 10.6, 0, -2), 0.18, 0.5, 26, WORN, M.Concrete)
			strip(gate, drop * CFrame.new(side * 10.6, 1, 0), 0.05, 0.5, 40, WORN, M.Concrete)
			part(gate, V(40, 3, 4), drop * CFrame.new(side * 13, 0.6, 0) * CFrame.Angles(0, math.pi / 2, 0), Kit.Snow, M.Snow, { shape = "Cylinder", shadow = false })
			part(gate, V(2.4, 24, 2.4), cf * CFrame.new(side * 13, 11, 0), LARCH, M.Wood, { collide = true })
			part(gate, V(3.4, 4, 3.4), cf * CFrame.new(side * 13, 1.2, 0), STONE, M.Cobblestone)
			part(gate, V(2.6, 1.4, 2.6), cf * CFrame.new(side * 13, 12.6, 0), color, M.Wood, { shadow = false })
			part(gate, V(1, 7, 1), cf * CFrame.new(side * 9.9, 16.2, 0) * CFrame.Angles(0, 0, -side * math.pi / 4), LARCH, M.Wood, { shadow = false })
			part(gate, V(0.3, 0.3, 1.6), cf * CFrame.new(side * 13, 10.4, 1.9), IRON, M.Metal, { shadow = false })
			part(gate, V(0.8, 1.2, 0.8), cf * CFrame.new(side * 13, 9.6, 2.4), WARM, M.Neon, { shadow = false, tag = "Lamp" })
			local flag = cf * CFrame.new(side * 18, 0, 5) * CFrame.Angles(0, 0.4, 0)
			local m = Kit.model_of(gate, "KettleFlag", flag, 1, 0, k)
			part(m, V(0.4, 21, 0.4), flag * CFrame.new(0, 10.5, 0), Kit.Chalk, M.Metal, { shadow = false })
			part(m, V(7.8, 5.4, 0.2), flag * CFrame.new(4.1, 17, 0), color, M.Plaster)
			local slope = cf * CFrame.new(0, 26.5, side * 1.5) * CFrame.Angles(side * math.rad(30), 0, 0)
			part(gate, V(34, 0.4, 3.8), slope, DARK, M.WoodPlanks)
			part(gate, V(34.4, 1, 3.7), slope * CFrame.new(0, 0.7, 0), Kit.Snow, M.Snow, { shadow = false })
		end
		part(gate, V(31, 1.6, 1.8), cf * CFrame.new(0, 18.8, 0), LARCH, M.Wood)
		part(gate, V(31, 1.4, 1.8), cf * CFrame.new(0, 25, 0), LARCH, M.Wood)
		part(gate, V(23.8, 5, 0.6), cf * CFrame.new(0, 21.9, 0), DARK, M.WoodPlanks)
		local plate = part(gate, V(23.2, 4.4, 0.2), cf * CFrame.new(0, 21.9, 0.4), color, M.Wood, { shadow = false })
		Kit.text(plate, Enum.NormalId.Back, def.name, CREAM, 0.72)
		part(gate, V(23.2, 4.4, 0.2), cf * CFrame.new(0, 21.9, -0.4), color, M.Wood, { shadow = false })
		local small = part(gate, V(16, 2.6, 0.3), cf * CFrame.new(0, 16.2, 0.6), DARK, M.Wood, { shadow = false })
		Kit.text(small, Enum.NormalId.Back, `{def.difficulty}, {string.format("%.1f", Courses.get(id).finishS / 1000)} km`, CREAM, 0.7, Enum.Font.BuilderSansBold)
		for _, x in { -6.4, 6.4 } do
			part(gate, V(0.2, 1.4, 0.2), cf * CFrame.new(x, 17.8, 0.6), IRON, M.Metal, { shadow = false })
		end
		prompt(pad(gate, cf * CFrame.new(0, 0.4, 6), 8, 8, color), "Drop in", def.name, "Course_" .. id)
	end

	-- Garage: an old shed with its gable to the plaza, open in front, board rack on the back wall
	local garage = Kit.model(folder, "Garage", true)
	local g = O * CFrame.new(-58, 0, 6) * CFrame.Angles(0, math.rad(-90), 0) -- opening faces the plaza (+X)
	part(garage, V(46, 0.6, 28), g * CFrame.new(0, 0.2, 0), hex("77736C"), M.Concrete, { collide = true, shadow = false })
	part(garage, V(46, 18, 1.4), g * CFrame.new(0, 9, 13.6), LARCH, M.WoodPlanks, { collide = true })
	part(garage, V(46.4, 3.4, 1.8), g * CFrame.new(0, 1.7, 13.6), STONE, M.Cobblestone, { shadow = false })
	local eave, pitch, half = 18, 0.36, 23.3
	for _, side in { -1, 1 } do
		part(garage, V(1.4, 18, 28), g * CFrame.new(side * 22.6, 9, 0), LARCH, M.WoodPlanks, { collide = true })
		part(garage, V(1.8, 3.4, 28.2), g * CFrame.new(side * 22.6, 1.7, 0), STONE, M.Cobblestone, { shadow = false })
		part(garage, V(1.8, 18, 1.8), g * CFrame.new(side * 21.6, 9, -13), DARK, M.Wood, { collide = true })
		part(garage, V(1.1, 8, 1.1), g * CFrame.new(side * 18.6, 14, -13) * CFrame.Angles(0, 0, -side * math.pi / 4), DARK, M.Wood, { shadow = false })
		for _, z in { -12.6, 13.6 } do
			part(garage, V(0.8, half * pitch, half), g * CFrame.new(side * half / 2, eave + half * pitch / 2, z) * CFrame.Angles(0, -side * math.pi / 2, 0), WEATHERED, M.WoodPlanks, { shape = "Wedge" })
		end
		local reach = half + 3.4
		local slope = g * CFrame.new(side * reach / 2, eave + pitch * (half - reach / 2) + 0.5, -1) * CFrame.Angles(0, 0, -side * math.atan(pitch))
		local long = reach * math.sqrt(1 + pitch * pitch)
		part(garage, V(long, 0.8, 36), slope, DARK, M.WoodPlanks)
		part(garage, V(long + 0.3, 1.6, 36.4), slope * CFrame.new(0, 1.1, 0), Kit.Snow, M.Snow, { shadow = false })
		part(garage, V(36.2, 2.2, 2.2), slope * CFrame.new(side * long / 2, 0.8, 0) * CFrame.Angles(0, math.pi / 2, 0), Kit.Snow, M.Snow, { shape = "Cylinder", shadow = false })
		part(garage, V(1, 1, 36), g * CFrame.new(side * 12, eave + pitch * (half - 12) - 0.5, -1), DARK, M.Wood, { shadow = false })
	end
	part(garage, V(1, 1.2, 36), g * CFrame.new(0, eave + pitch * half - 0.6, -1), DARK, M.Wood, { shadow = false })
	part(garage, V(46, 1.8, 1.8), g * CFrame.new(0, 17.4, -13), DARK, M.Wood)
	part(garage, V(19.6, 4.4, 0.6), g * CFrame.new(0, 15.2, -14.2), LARCH, M.Wood)
	local gplate = part(garage, V(19, 3.8, 0.2), g * CFrame.new(0, 15.2, -14.6), hex("2A2D2E"), M.Wood, { shadow = false })
	Kit.text(gplate, Enum.NormalId.Front, "Garage", Kit.Hi)
	-- The trade it plies, over the door
	displayBoard(garage, { Board = "Longboard", Deck = "HiVis", Wheels = "Cherry" }, g * CFrame.new(0, 21.4, -13.8) * CFrame.Angles(0, 0, math.pi / 2) * CFrame.Angles(math.pi / 2, 0, 0) * CFrame.Angles(0, 0, math.pi), 3.4)
	for k, x in { -16, -8, 0, 8, 16 } do
		local boards = Catalog.BySlot.Board
		local decks = { "HiVis", "Glacier", "Coral", "Checker", "Violet" }
		part(garage, V(3.4, 0.4, 1.4), g * CFrame.new(x, 3.4, 12.4), DARK, M.Wood, { shadow = false })
		-- Stood on its tail, graphic outward
		displayBoard(garage, { Board = boards[k].id, Deck = decks[k], Wheels = ({ "Lime", "Aqua", "Cherry", "Smoke", "Ember" })[k] }, g * CFrame.new(x, 8.2, 12.6) * CFrame.Angles(math.rad(90), 0, 0) * CFrame.Angles(0, 0, math.pi) * CFrame.new(0, -0.6, 0), 1.35)
		part(garage, V(1.6, 0.5, 0.9), g * CFrame.new(x, 14, 12), WARM, M.Neon, { shadow = false })
	end
	for _, x in { -11, 11 } do -- enamel lamps on long wires
		part(garage, V(0.12, 5, 0.12), g * CFrame.new(x, 17.4, -1), IRON, M.Metal, { shadow = false })
		part(garage, V(0.9, 3, 3), g * CFrame.new(x, 14.8, -1) * CFrame.Angles(0, 0, math.pi / 2), hex("55684F"), M.Metal, { shape = "Cylinder", shadow = false })
		local lamp = part(garage, V(0.3, 2.4, 2.4), g * CFrame.new(x, 14.3, -1) * CFrame.Angles(0, 0, math.pi / 2), WARM, M.Neon, { shape = "Cylinder", shadow = false })
		if x > 0 then
			local light = Instance.new("PointLight")
			light.Color, light.Range, light.Brightness = WARM, 34, 1.4
			light.Parent = lamp
		end
	end
	part(garage, V(12, 3.4, 4), g * CFrame.new(-12, 2, 0), WEATHERED, M.WoodPlanks, { collide = true })
	part(garage, V(12.6, 0.4, 4.6), g * CFrame.new(-12, 3.6, 0), DARK, M.Wood, { shadow = false })
	displayBoard(garage, { Board = "Street", Deck = "Pine", Wheels = "Cream" }, g * CFrame.new(-12, 4.2, 0) * CFrame.Angles(0, math.rad(80), 0), 1.2)
	prompt(pad(garage, g * CFrame.new(4, 0.6, -8) * CFrame.Angles(0, math.pi, 0), 10, 6, hex("B9CC3C")), "Open", "Garage", "Garage")
	StandIns.put(garage, "Skirack", g * CFrame.new(24.8, 0, -4) * CFrame.Angles(0, -math.pi / 2, 0), WINTER, 1)

	-- Times wall: three boards under their own small roofs
	local wall = Kit.model(folder, "Times", true)
	local t = O * CFrame.new(60, 0, 8) * CFrame.Angles(0, math.rad(90), 0)
	for k, id in Courses.Order do
		local cf = t * CFrame.new((k - 2) * -17, 11, if k == 2 then 3 else 0) * CFrame.Angles(0, (k - 2) * math.rad(14), 0)
		part(wall, V(15.4, 18, 1.2), cf, WEATHERED, M.WoodPlanks, { collide = true })
		for _, side in { -1, 1 } do
			part(wall, V(1.2, 24, 1.2), cf * CFrame.new(side * 7.6, -1, 0.4), LARCH, M.Wood)
			part(wall, V(2.4, 3, 2.6), cf * CFrame.new(side * 7.6, -10.2, 0.4), STONE, M.Cobblestone, { shadow = false })
		end
		part(wall, V(14.4, 1, 0.3), cf * CFrame.new(0, 9.4, -0.5), COURSE_COLORS[id], M.Wood, { shadow = false })
		local slope = cf * CFrame.new(0, 11.3, -0.2) * CFrame.Angles(math.rad(12), 0, 0)
		part(wall, V(18, 0.4, 5), slope, DARK, M.WoodPlanks)
		part(wall, V(18.2, 1, 5), slope * CFrame.new(0, 0.7, 0), Kit.Snow, M.Snow, { shadow = false })
		local face = part(wall, V(14.4, 17, 0.1), cf * CFrame.new(0, 0, -0.62), rgb(30, 33, 38), M.SmoothPlastic, { shadow = false, name = "Times" .. id })
		out.times[id] = face
	end

	-- Benches, fire, fans
	local extras = Kit.model(folder, "Extras", true)
	for _, b in { { -24, 14, 20 }, { 26, 18, -24 }, { -22, 34, 60 }, { 24, 38, -60 } } do
		local cf = O * CFrame.new(b[1], 0, b[2]) * CFrame.Angles(0, math.rad(b[3]), 0)
		local bench = StandIns.put(extras, "Logbench", cf, WINTER, 1, 1.25)
		part(bench, V(6.6, 1.8, 1.2), cf * CFrame.new(0, 0.9, 0), DARK, M.Wood, { collide = true, shadow = false })
	end
	round(extras, 30, -8, 0.16, 7, SETTS, M.Cobblestone)
	for k = 0, 7 do
		part(extras, V(2.7, 1.5 + k % 3 * 0.2, 1.4), O * CFrame.new(30, 0.7, -8) * CFrame.Angles(0, k * math.pi / 4, 0) * CFrame.new(0, 0, 3.6) * CFrame.Angles(0.12, 0, 0), STONE, M.Slate)
	end
	for k = 0, 3 do
		part(extras, V(0.7, 3.6, 0.7), O * CFrame.new(30, 1.6, -8) * CFrame.Angles(0, k * math.pi / 2 + 0.4, 0) * CFrame.Angles(0.6, 0, 0) * CFrame.new(0, 0, 0.7), hex("3A302A"), M.Wood, { shadow = false })
	end
	local ember = part(extras, V(2.8, 0.6, 2.8), O * CFrame.new(30, 0.5, -8), rgb(255, 128, 44), M.Neon, { shadow = false })
	local fire = Instance.new("Fire")
	fire.Size, fire.Heat = 7, 8
	fire.Parent = ember
	-- Quarter pipe for scale and swagger: plywood gone grey on a timber frame
	local PLY = hex("9C9284")
	local pipe = O * CFrame.new(-30, 0, -34) * CFrame.Angles(0, math.rad(38), 0)
	for k = 0, 8 do
		local a0, a1 = math.rad(k * 9), math.rad((k + 1) * 9)
		local r = 13
		local p0, p1 = V(0, r - r * math.cos(a0), r * math.sin(a0)), V(0, r - r * math.cos(a1), r * math.sin(a1))
		part(extras, V(18, 0.8, (p1 - p0).Magnitude + 0.15), pipe * CFrame.lookAt((p0 + p1) / 2, p1) * CFrame.new(0, -0.4, 0), PLY, M.WoodPlanks, { collide = true })
	end
	part(extras, V(18, 0.8, 7), pipe * CFrame.new(0, 10.6, 16.4), PLY, M.WoodPlanks, { collide = true })
	part(extras, V(18.4, 0.7, 0.7), pipe * CFrame.new(0, 11, 13), STEEL, M.Metal, { shape = "Cylinder" })
	part(extras, V(17, 9.6, 0.3), pipe * CFrame.new(0, 5, 19.2), WEATHERED, M.WoodPlanks)
	for _, x in { -8.6, 8.6 } do
		part(extras, V(0.8, 10.6, 7), pipe * CFrame.new(x, 5.3, 16.4), LARCH, M.WoodPlanks, { collide = true })
		part(extras, V(1, 10.4, 0.7), pipe * CFrame.new(x, 5.2, 19.7), DARK, M.Wood, { shadow = false })
		part(extras, V(0.7, 12.2, 0.4), pipe * CFrame.new(x / 2, 5.2, 19.6) * CFrame.Angles(0, 0, if x > 0 then 0.72 else -0.72), DARK, M.Wood, { shadow = false })
	end
	for _, y in { 0.6, 9.9 } do
		part(extras, V(17.6, 0.8, 0.7), pipe * CFrame.new(0, y, 19.7), DARK, M.Wood, { shadow = false })
	end
	part(extras, V(0.7, 10.4, 0.6), pipe * CFrame.new(0, 5.2, 19.7), DARK, M.Wood, { shadow = false })
	for _, f in { { 33, -2, 200 }, { 36, -12, 110 }, { 24, -13, 20 }, { -38, 30, 250 }, { -14, -48, 10 }, { 12, -50, -20 }, { 46, 36, 90 } } do
		Kit.fan(extras, O * CFrame.new(f[1], 0.2, f[2]) * CFrame.Angles(0, math.rad(f[3]), 0), rng)
	end

	square(folder, O, rng)
	summitVillage({ folder = folder, origin = O, ground = Hub.ground, street = street, long = STREET - 42 })

	local far = Kit.model(folder, "Peaks", true)
	local seed = 500
	-- Four rings: the valley's own hills, then three ranges, each higher. Round the back only the
	-- tallest look over the ridge.
	for _, range in { { 9, 820, 1000, 760, 1050, 0.24, 560, "Foothill", 84 }, { 10, 1350, 1750, 1000, 1450, 0.5, 600, "Alp", 92 }, { 9, 2100, 2600, 1500, 2000, 0.56, 640, "Alp", 100 }, { 9, 3000, 3500, 1800, 2040, 0.68, 700, "Alp", 108 } } do
		for k = 1, range[1] do
			seed += 1
			local a = math.rad(-90 + ((k - 0.5) / range[1] * 2 - 1) * range[9] + rng:NextNumber(-3, 3))
			local d, w = rng:NextNumber(range[2], range[3]), rng:NextNumber(range[4], range[5])
			local at = Hub.Centre + V(math.cos(a) * d, -range[7], math.sin(a) * d)
			Kit.massif(far, CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0), V(w, w * range[6] * rng:NextNumber(0.85, 1.2), w * rng:NextNumber(0.85, 1)), range[8], seed, rgb(72, 82, 98):Lerp(rgb(104, 112, 126), rng:NextNumber()), Kit.Snow)
		end
	end
	for k = 1, 5 do
		local a = math.rad(k * 30)
		local w = rng:NextNumber(1000, 1400)
		Kit.massif(far, CFrame.new(Hub.Centre + V(math.cos(a) * 1150, -140, math.sin(a) * 1150)) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0), V(w, w * 0.52, w), "Alp", 560 + k, rgb(110, 120, 134), Kit.Snow)
	end
	terrain()
	return out
end

return Hub

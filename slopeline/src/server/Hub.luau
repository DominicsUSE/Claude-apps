--!strict
-- The summit village: spawn plaza, three start gates, garage, times wall, and round the back
-- of it shops, a street up to the clock tower and the gondola station.
-- Everything a player can walk up to is named in the table this returns.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Courses = require(Shared.Courses)
local Catalog = require(Shared.Catalog)
local Board = require(Shared.Board)
local CourseWorld = require(script.Parent.CourseWorld)
local Kit = require(script.Parent.Kit)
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

local PATH = rgb(112, 116, 124)
local TIMBER = rgb(150, 106, 68)
local DARK = rgb(52, 46, 44)
local WARM = rgb(255, 214, 140)

local COURSE_COLORS = { Alpine = rgb(92, 200, 242), Coastal = rgb(255, 107, 74), Neon = rgb(196, 92, 255) } :: { [string]: Color3 }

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

-- A market stall under a striped cloth.
local function stall(parent: Instance, cf: CFrame, cloth: Color3, goods: { Color3 }, rng: Random)
	part(parent, V(10, 3, 3.4), cf * CFrame.new(0, 1.7, 0), TIMBER, M.WoodPlanks, { collide = true })
	part(parent, V(10.6, 0.3, 4), cf * CFrame.new(0, 3.3, 0), DARK, M.Wood, { shadow = false })
	for _, x in { -5, 5 } do
		part(parent, V(0.5, 9, 0.5), cf * CFrame.new(x, 4.5, -2), DARK, M.Wood)
		part(parent, V(0.5, 10.4, 0.5), cf * CFrame.new(x, 5.2, 3), DARK, M.Wood)
	end
	for k = -2, 2 do
		part(parent, V(2.4, 0.2, 7), cf * CFrame.new(k * 2.4, 9.8, 0.2) * CFrame.Angles(math.rad(-15), 0, 0), if k % 2 == 0 then cloth else Kit.Chalk, M.Fabric)
		part(parent, V(2.4, 1, 0.15), cf * CFrame.new(k * 2.4, 8.4, -3.2), if k % 2 == 0 then cloth else Kit.Chalk, M.Fabric, { shadow = false })
	end
	for k = 1, 7 do
		part(parent, V(1.1, rng:NextNumber(0.7, 1.4), 1.1), cf * CFrame.new(-4.6 + k * 1.15, 4, rng:NextNumber(-0.8, 0.8)) * CFrame.Angles(0, rng:NextNumber(0, 1), 0), goods[k % #goods + 1], M.SmoothPlastic, { shape = if k % 3 == 0 then "Ball" else nil, shadow = false })
	end
	part(parent, V(1, 1.2, 1), cf * CFrame.new(0, 7.9, -1), WARM, M.Neon, { shadow = false, tag = "Lamp" })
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

-- The village, its street and the trees stream like the courses do: three quarters of the hub's
-- parts, which nobody needs down on the road.
local function village(folder: Instance, O: CFrame, rng: Random)
	local paving = rgb(142, 140, 138)
	-- Houses round the back of the plaza, shops below and balconies above.
	local ring = Kit.model(folder, "Village")
	for deg = -100, 100, 10 do
		part(ring, V(20, 3, 13), O * CFrame.Angles(0, math.rad(180 + deg), 0) * CFrame.new(0, -1.65, -98), paving, M.Cobblestone, { shadow = false })
	end
	for _, deg in { -84, -68, -52, -36, -20, 20, 36, 52, 97 } do
		local w, d = rng:NextNumber(25, 29), rng:NextNumber(20, 26)
		local cf = O * CFrame.Angles(0, math.rad(180 + deg), 0) * CFrame.new(0, -0.25, -(104 + d / 2)) * CFrame.Angles(0, math.pi, 0)
		Kit.chalet(ring, cf, w, d, rng:NextInteger(2, 3), CourseWorld.home("Alpine", rng, true), rng)
	end
	for deg = -92, 92, 23 do
		if math.abs(deg) > 12 then
			Kit.lantern(ring, O * CFrame.Angles(0, math.rad(180 + deg), 0) * CFrame.new(0, 0, -86), WARM, true)
		end
	end
	-- The street, climbing away between more houses to the clock tower.
	local up = Kit.model(folder, "Street")
	local function on(along: number, lat: number): CFrame
		local x0, y0 = street(along)
		local x1 = street(along + 4)
		local at = O * CFrame.new(x0, y0 - 1.2, Hub.Radius + along)
		return CFrame.lookAt(at.Position, at.Position + V(x1 - x0, 0, 4)) * CFrame.new(lat, 0, 0)
	end
	for along = 4, STREET - 16, 10 do
		local slope = on(along, 0) * CFrame.Angles(math.atan(0.13), 0, 0)
		part(up, V(17, 2, 11), slope * CFrame.new(0, -0.6, 0), paving, M.Cobblestone, { shadow = false })
		for _, x in { -9, 9 } do
			part(up, V(1.4, 2.4, 11), slope * CFrame.new(x, -0.5, 0), rgb(112, 110, 108), M.Rock, { shadow = false })
		end
	end
	for k = 0, 5 do
		for _, side in { -1, 1 } do
			local along = 44 + k * 33 + (if side > 0 then 8 else 0)
			local w, d = rng:NextNumber(23, 28), rng:NextNumber(20, 26)
			local cf = on(along, side * (13 + d / 2)) * CFrame.Angles(0, side * math.pi / 2, 0)
			Kit.chalet(up, cf, w, d, rng:NextInteger(2, 3), CourseWorld.home("Alpine", rng, rng:NextNumber() < 0.6), rng)
			if k % 2 == 0 then
				Kit.lantern(up, on(along + 17, side * 10.4) * CFrame.Angles(0, side * math.pi / 2, 0), WARM, true)
			end
		end
		if k < 5 then
			local a, b = on(56 + k * 33, -11).Position, on(62 + k * 33, 11).Position
			lights(up, a + V(0, 17, 0), b + V(0, 17, 0), 2.4)
		end
	end
	Kit.tower(up, on(STREET + 6, 0) * CFrame.Angles(0, math.pi, 0), 64, CourseWorld.home("Alpine", rng))
	part(up, V(44, 3, 40), on(STREET + 2, 0) * CFrame.new(0, -1.4, 0), paving, M.Cobblestone, { shadow = false })

	-- Gondola station, and its line away over the ridge.
	local station = Kit.model(folder, "Gondola", true)
	local g = O * CFrame.Angles(0, math.rad(180 + 74), 0) * CFrame.new(0, -0.6, -122) * CFrame.Angles(0, math.pi, 0)
	part(station, V(40, 22, 30), g * CFrame.new(0, -1, 0), rgb(168, 166, 162), M.Concrete, { query = true, tag = "Wall" })
	part(station, V(41, 9, 31), g * CFrame.new(0, 14.4, 0), rgb(142, 98, 62), M.WoodPlanks)
	part(station, V(36, 6, 0.5), g * CFrame.new(0, 14.4, -15.6), rgb(150, 190, 214), M.Glass, { shadow = false, reflect = 0.2 })
	for x = -16, 16, 8 do
		part(station, V(0.6, 6.4, 0.5), g * CFrame.new(x, 14.4, -15.9), DARK, M.Metal, { shadow = false })
	end
	for _, x in { -11, 0, 11 } do
		part(station, V(8, 7.4, 0.5), g * CFrame.new(x, 4, -15), WARM, M.Neon, { shadow = false, alpha = 0.1 })
		part(station, V(0.5, 7.4, 0.6), g * CFrame.new(x, 4, -15.1), DARK, M.Metal, { shadow = false })
	end
	part(station, V(48, 1.4, 38), g * CFrame.new(0, 19.8, 0) * CFrame.Angles(math.rad(6), 0, 0), DARK, M.Metal)
	part(station, V(47, 2, 37), g * CFrame.new(0, 21.4, 0) * CFrame.Angles(math.rad(6), 0, 0), Kit.Snow, M.Snow, { shadow = false })
	local plate = part(station, V(26, 3.6, 0.5), g * CFrame.new(0, 9.6, -15.6), Kit.Ink, M.SmoothPlastic, { shadow = false })
	Kit.text(plate, Enum.NormalId.Front, "Summit Gondola", WARM, 0.7)
	local points = { (g * CFrame.new(0, 26, 6)).Position }
	for k = 1, 3 do
		local at = (g * CFrame.new(0, 0, 26 + k * 74)).Position
		local foot = V(at.X, (Hub.ground(at.X, at.Z)), at.Z)
		local top = foot + V(0, 40, 0)
		CourseWorld.truss(station, foot - V(0, 8, 0), top, g.LookVector, 4, rgb(168, 48, 44))
		part(station, V(18, 1.4, 2), g.Rotation + top, rgb(168, 48, 44), M.Metal)
		table.insert(points, top + V(0, 1.6, 0))
	end
	CourseWorld.cableway(station, points, 7.6, 4, "Cabin")

	-- Market stalls and strings of lights over the square.
	local market = Kit.model(folder, "Market", true)
	for k, m in { { -40, 58, rgb(176, 48, 44) }, { -26, 68, rgb(46, 98, 78) }, { 34, 64, rgb(48, 86, 140) }, { 47, 54, rgb(198, 140, 52) } } do
		local at = O * CFrame.new(m[1], 0.1, m[2])
		stall(market, CFrame.lookAt(at.Position, V(Hub.Centre.X, at.Y, Hub.Centre.Z + 20)), m[3], ({ { rgb(196, 60, 48), rgb(226, 170, 60), rgb(110, 150, 70) }, { rgb(186, 130, 80), rgb(226, 200, 150), rgb(120, 80, 54) }, { rgb(214, 220, 228), rgb(92, 140, 190), rgb(206, 226, 60) }, { rgb(150, 70, 110), rgb(236, 226, 200), rgb(70, 110, 90) } })[k], rng)
	end
	local posts: { Vector3 } = {}
	for _, p in { { -52, 40 }, { -20, 80 }, { 20, 80 }, { 52, 38 } } do
		part(market, V(0.5, 20, 0.5), O * CFrame.new(p[1], 9, p[2]), DARK, M.Wood)
		table.insert(posts, (O * CFrame.new(p[1], 18.4, p[2])).Position)
	end
	for k = 1, #posts - 1 do
		lights(market, posts[k], posts[k + 1], 3)
	end
	Kit.logs(market, O * CFrame.new(42, 0, -16) * CFrame.Angles(0, 0.6, 0), rng, true)

	-- The terrace where the menu's rider stands: stone, out over the valley, nothing tall behind.
	local deck = Kit.model(folder, "Terrace", true)
	local s = Places.Showroom
	part(deck, V(12, 27, 27), s * CFrame.new(0, -6, 0) * CFrame.Angles(0, 0, math.pi / 2), rgb(136, 132, 128), M.Cobblestone, { shape = "Cylinder", collide = true })
	part(deck, V(12, 24, 24), s * CFrame.new(0, -5.97, 0) * CFrame.Angles(0, 0, math.pi / 2), rgb(150, 112, 78), M.WoodPlanks, { shape = "Cylinder", shadow = false })
	for deg = -90, 90, 15 do
		local cf = s * CFrame.Angles(0, math.rad(180 + deg), 0) * CFrame.new(0, 0, -12.6)
		part(deck, V(0.5, 3.4, 0.5), cf * CFrame.new(0, 1.7, 0), DARK, M.Metal, { shadow = false })
		if deg < 90 then
			local mid = s * CFrame.Angles(0, math.rad(187.5 + deg), 0) * CFrame.new(0, 0, -12.5)
			part(deck, V(3.4, 0.35, 0.6), mid * CFrame.new(0, 3.3, 0), TIMBER, M.Wood, { shadow = false })
			part(deck, V(3.1, 2.4, 0.15), mid * CFrame.new(0, 1.7, 0), rgb(176, 206, 222), M.Glass, { alpha = 0.72, shadow = false })
			part(deck, V(3.3, 0.3, 0.8), mid * CFrame.new(0, 3.6, 0), Kit.Snow, M.Snow, { shadow = false })
		end
	end
	for _, side in { -1, 1 } do
		local at = s * CFrame.new(side * 11, 0, 3.4)
		part(deck, V(3, 1.8, 3), at * CFrame.new(0, 0.9, 0), rgb(120, 116, 112), M.Cobblestone)
		Kit.pine(deck, (at * CFrame.new(0, 1.6, 0)).Position, 0.24, rng, 0.6)
		part(deck, V(0.7, 0.8, 0.7), s * CFrame.new(side * 10.4, 1.2, -3), WARM, M.Neon, { shadow = false, tag = "Lamp" })
		part(deck, V(1, 1, 1), s * CFrame.new(side * 10.4, 0.4, -3), DARK, M.Metal, { shadow = false })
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
		if (math.abs(k) % 7 > 2 or math.abs(k) > 15) and k > -13 then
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

	-- Benches, fire, fans
	local extras = Kit.model(folder, "Extras", true)
	for _, b in { { -24, 14, 20 }, { 26, 18, -24 }, { -22, 34, 60 }, { 24, 38, -60 } } do
		local cf = O * CFrame.new(b[1], 0, b[2]) * CFrame.Angles(0, math.rad(b[3]), 0)
		Kit.bench(extras, cf, TIMBER, true)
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

	village(folder, O, rng)

	-- Trees up the ridge and peaks across the valley
	local trees = Kit.model(folder, "Trees")
	for _ = 1, 240 do
		local a = rng:NextNumber(math.rad(-14), math.rad(194))
		local d = Hub.Radius + rng:NextNumber(46, 230)
		local x, z = Hub.Centre.X + math.cos(a) * d, Hub.Centre.Z + math.sin(a) * d
		local along = z - Hub.Centre.Z - Hub.Radius
		local bend = street(along)
		local station = math.abs(math.deg(a) - 16) < 14 and d < 340 -- under the gondola
		if (along > STREET + 34 or math.abs(x - Hub.Centre.X - bend) > 44) and not station then
			Kit.pine(trees, V(x, (Hub.ground(x, z)), z), rng:NextNumber(0.8, 2.1), rng, 0.7)
		end
	end
	for _ = 1, 26 do
		local a = rng:NextNumber(math.rad(-10), math.rad(190))
		local d = Hub.Radius + rng:NextNumber(60, 210)
		local x, z = Hub.Centre.X + math.cos(a) * d, Hub.Centre.Z + math.sin(a) * d
		if math.abs(x - Hub.Centre.X - street(z - Hub.Centre.Z - Hub.Radius)) > 50 then
			local big = rng:NextNumber(0.8, 2.6)
			local y = Hub.ground(x, z)
			-- Sunk as deep as the slope falls away under it.
			local fall = math.max(math.abs(Hub.ground(x + 4, z) - y), math.abs(Hub.ground(x, z + 4) - y))
			Kit.rock(trees, V(x, y - math.min(fall * big * 0.9, big * 3), z), big, rng, rgb(142, 146, 152), M.Rock, 0.8)
		end
	end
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

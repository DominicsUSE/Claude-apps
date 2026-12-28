--!nonstrict
-- Procedural instancing. Grass, flowers, stones and drifts are never stored or sent:
-- each stretch of roadside is worked out from its number and the noise that shaped the
-- land, just ahead of the camera, and its parts are taken back once it is behind.
-- Every copy of a kind is the same size, colour and material, so Roblox can draw them
-- in batches, and reusing one only ever changes where it stands. Where meshes are allowed
-- each kind is a small model of the real thing; otherwise it is a plain part.

local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Courses = require(Shared.Courses)
local Land = require(Shared.Land)
local Noise = require(Shared.Noise)
local Track = require(Shared.Track)
local Gfx = require(script.Parent.Gfx)
local Paint = require(script.Parent.Paint)
local Ride = require(script.Parent.Ride)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)
local Wind = require(script.Parent.Wind)

local Scatter = {}

local STRETCH = 12 -- studs of road
local BEHIND = 3 -- stretches kept; the preset says how many ahead
local V, rgb, M, SHAPE = Vector3.new, Color3.fromRGB, Enum.Material, Enum.PartType
local HIDDEN = CFrame.new(0, 20000, 0)

-- { shape, size, colour, material, height of its centre above the ground, tumbles, grows in clumps }
local KINDS: { [string]: { any } } = {
	tuft1 = { SHAPE.CornerWedge, V(1.1, 1.7, 1.1), rgb(98, 146, 70), M.Grass, 0.6, false, true },
	tuft2 = { SHAPE.CornerWedge, V(0.9, 1.2, 0.9), rgb(126, 168, 78), M.Grass, 0.4, false, true },
	tuft3 = { SHAPE.CornerWedge, V(1.4, 2.2, 1.2), rgb(78, 124, 62), M.Grass, 0.8, false, true },
	flower1 = { SHAPE.Block, V(0.5, 0.5, 0.5), rgb(250, 214, 92), M.SmoothPlastic, 0.4, true, true },
	flower2 = { SHAPE.Block, V(0.5, 0.5, 0.5), rgb(246, 240, 236), M.SmoothPlastic, 0.4, true, true },
	flower3 = { SHAPE.Block, V(0.55, 0.55, 0.55), rgb(222, 112, 160), M.SmoothPlastic, 0.4, true, true },
	shrub = { SHAPE.Ball, V(3, 3, 3), rgb(74, 116, 62), M.Grass, 0.6 },
	stone1 = { SHAPE.Block, V(1.7, 1.2, 1.4), rgb(128, 132, 140), M.Slate, 0.2, true },
	stone2 = { SHAPE.Block, V(0.9, 0.7, 0.8), rgb(150, 154, 160), M.Slate, 0.15, true },
	drift = { SHAPE.Ball, V(7, 7, 7), rgb(238, 243, 248), M.Snow, -2.9 },
	ice = { SHAPE.CornerWedge, V(0.9, 2.6, 0.9), rgb(170, 216, 240), M.Ice, 0.9 },
	reed = { SHAPE.Wedge, V(0.25, 2.8, 0.6), rgb(196, 176, 104), M.Grass, 1.1, false, true },
	pebble = { SHAPE.Block, V(1.2, 0.8, 1), rgb(206, 176, 128), M.Sandstone, 0.15, true },
	lamp1 = { SHAPE.Block, V(1.1, 1.5, 1.1), rgb(255, 176, 92), M.Neon, 0 },
	lamp2 = { SHAPE.Block, V(0.9, 1.2, 0.9), rgb(255, 104, 180), M.Neon, 0 },
	lamp3 = { SHAPE.Block, V(0.9, 1.2, 0.9), rgb(110, 210, 255), M.Neon, 0 },
}

-- The same kinds as meshes. A clump is one mesh. `flex` and `rate` are for the wind, `skin` a
-- painted map, `size` a scale; `sunk` ones tumble about their middle as the parts do,
-- and ones that `lie` follow the slope.
local MESHES: { [string]: any } = {
	tuft1 = { shape = Shapes.grass(26, 1.9, 1.5, 1), flex = 0.42, rate = 3.1 },
	tuft2 = { shape = Shapes.grass(20, 1.3, 1.3, 2), flex = 0.36, rate = 3.7 },
	tuft3 = { shape = Shapes.grass(30, 2.6, 1.6, 3), flex = 0.48, rate = 2.6 },
	flower1 = { shape = Shapes.blossoms(9, 1), flex = 0.3, rate = 3.3, among = "tuft2" },
	flower2 = { shape = Shapes.blossoms(9, 2), flex = 0.3, rate = 3.3, among = "tuft2" },
	flower3 = { shape = Shapes.blossoms(8, 3), flex = 0.3, rate = 3.3, among = "tuft2" },
	shrub = { shape = Shapes.shrub(0, 1), flex = 0.12, rate = 2.2, skin = "leaf" },
	stone1 = { shape = Shapes.rock(1, 5), size = 0.95, sunk = true },
	stone2 = { shape = Shapes.rock(1, 6), size = 0.52, sunk = true },
	drift = { shape = Shapes.drift(1), lies = true },
	ice = { shape = Shapes.crystals(1) },
	reed = { shape = Shapes.grass(14, 4.2, 1.1, 4), flex = 0.34, rate = 1.9 },
	pebble = { shape = Shapes.rock(1, 7), size = 0.6, sunk = true },
}

local folder: Folder = nil :: any
local simple: { [string]: BasePart } = {}
local meshes: { [string]: { part: BasePart, offset: CFrame } } = {}
local detailed = false
local originals: { [string]: BasePart } = {}
local free: { [string]: { BasePart } } = {}
local live: { [number]: { { any } } } = {} -- stretch number to its { kind, part } pairs
local course: any = nil
local ground: any, paint: any = nil, nil
local at, nextLook = 0, 0

local pull: (n: number, parts: { BasePart }, places: { CFrame }) -> ()
local move: (parts: { BasePart }, places: { CFrame }) -> ()

local function take(kind: string): BasePart
	local p = table.remove(free[kind])
	if not p then
		p = originals[kind]:Clone()
		p.Parent = folder
	end
	return p :: BasePart
end

local function pullAll()
	local parts, places = {}, {}
	for n in live do
		pull(n, parts, places)
	end
	move(parts, places)
end

-- Starts again with the kinds the preset calls for. Meshes take a moment to make; until
-- all are ready the simple ones stand in.
local function restock()
	pullAll()
	for kind, list in free do
		for _, p in list do
			p:Destroy()
		end
		table.clear(list)
		originals[kind] = simple[kind]
	end
	detailed = false
	if not Gfx.q.meshes then
		return
	end
	for kind, m in MESHES do
		if not meshes[kind] then
			local part, offset = Shapes.bake({ p = table.clone(m.shape.p), n = m.shape.n, t = m.shape.t, f = m.shape.f })
			if not part then
				return
			end
			local size = m.size or 1
			part.Name = kind
			part.Size *= size
			part.DoubleSided = true
			part.Material, part.Color = KINDS[kind][4], KINDS[kind][3]
			part.CastShadow = false
			part.CFrame = HIDDEN
			meshes[kind] = { part = part, offset = CFrame.new(offset * size) }
		end
	end
	-- Bushes need their leaves painted first.
	local skin = Paint.skin("leaf")
	while not skin and not Paint.failed do
		task.wait(0.5)
		skin = Paint.skin("leaf")
	end
	if not Gfx.q.meshes or detailed then
		return
	end
	pullAll()
	for kind, list in free do
		for _, p in list do
			p:Destroy()
		end
		table.clear(list)
		if meshes[kind] and not (MESHES[kind].skin and not skin) then
			originals[kind] = meshes[kind].part
		end
	end
	if skin and not meshes.shrub.part:FindFirstChildWhichIsA("SurfaceAppearance") then
		skin:Clone().Parent = meshes.shrub.part
	end
	detailed = true
end
Scatter.detailed = function()
	return detailed
end

-- What grows here, or nil for bare ground. `r` picks within the mix.
local function choose(material: Enum.Material, x: number, z: number, r: number): string?
	local patch = Noise.fbm(x / 45, z / 45, 33.1, 2)
	if material == M.Snow then
		return if patch > 0.32 and r < 0.5 then "ice" elseif r < 0.16 then "drift" elseif r < 0.26 then "stone1" elseif r < 0.4 then "stone2" else nil
	elseif material == M.Grass or material == M.LeafyGrass then
		if patch > 0.12 and r < 0.45 then
			-- One colour to a meadow, changing slowly from place to place.
			return if Noise.fbm(x / 160, z / 160, 71.9, 1) > 0.15 then "flower1" elseif r < 0.2 then "flower2" else "flower3"
		end
		return if r < 0.55 then "tuft1" elseif r < 0.78 then "tuft2" elseif r < 0.9 then "tuft3" elseif r < 0.96 then "shrub" else "stone2"
	elseif material == M.Sand then
		return if patch > 0 and r < 0.7 then "reed" elseif r < 0.4 then "pebble" else nil
	elseif material == M.Sandstone or material == M.Limestone then
		return if r < 0.35 then "pebble" else nil
	end
	return if r < 0.25 then "stone1" elseif r < 0.5 then "stone2" else nil
end

-- Shortcuts leave the main road, so a spot beside one road can be over another.
local function overShortcut(s: number, pos: Vector3): boolean
	for _, path in course.paths do
		if path ~= course.main then
			for i = math.max(path.i0, s // Track.DS - 40), math.min(path.i1, s // Track.DS + 40), 2 do
				if (path.P[i] - pos).Magnitude < path.half[i] + 16 then
					return true
				end
			end
		end
	end
	return false
end

local function plant(n: number, parts: { BasePart }, places: { CFrame })
	local main = course.main
	local rng = Random.new(n * 7919 + #course.id) -- the same stretch always grows the same way
	local set = {}
	live[n] = set
	local function put(kind: string, cf: CFrame)
		local p = take(kind)
		table.insert(set, { kind, p })
		table.insert(parts, p)
		table.insert(places, cf)
	end
	-- Stands a mesh kind on the ground, growing up out of it.
	local function grow(kind: string, foot: Vector3, turn: CFrame)
		local m = MESHES[kind]
		local offset = meshes[kind].offset
		local p = take(kind)
		table.insert(set, { kind, p })
		table.insert(parts, p)
		local root = CFrame.new(foot) * turn
		table.insert(places, root * offset)
		if m.flex then
			Wind.add(p, root, offset, m.flex, m.rate)
		end
	end
	local count = Gfx.q.plants
	for side = -1, 1, 2 do
		for _ = 1, if ground then count else 3 do
			local s = (n + rng:NextNumber()) * STRETCH
			local out, r, turn = rng:NextNumber(), rng:NextNumber(), rng:NextNumber(0, math.pi * 2)
			local half = Track.halfAt(main, s)
			if not ground then
				-- The city has no ground beside the road, so lanterns hang over the drop.
				if r < 0.6 then
					local cf = Track.point(main, s, side * (half + 5 + out * 9), 6 + rng:NextNumber() * 26)
					if overShortcut(s, cf.Position) then
						continue
					end
					put(if r < 0.3 then "lamp1" elseif r < 0.45 then "lamp2" else "lamp3", CFrame.new(cf.Position) * CFrame.Angles(0, turn, 0))
				end
				continue
			end
			-- Thick by the road, thinning out up the hill.
			local road = Track.point(main, s, side * (half + 4 + out ^ 1.7 * 75), 0).Position
			local x, z = road.X, road.Z
			local h, edge = ground(x, z)
			if edge < 7 or h < road.Y - 30 or rng:NextNumber() > 0.7 + Noise.fbm(x / 38, z / 38, 52.3, 2) then
				continue
			end
			local dx, dz = (ground(x + 2, z)) - h, (ground(x, z + 2)) - h
			local slope = math.max(math.abs(dx), math.abs(dz)) / 2
			local kind = choose(paint(x, h, z, slope, edge), x, z, r)
			if kind and slope < 2.5 then
				local k = KINDS[kind]
				if originals[kind] ~= simple[kind] then
					local m = MESHES[kind]
					local tilt = if m.sunk then CFrame.Angles(turn * 3, turn, turn * 5) else CFrame.Angles(0, turn, 0)
					if m.lies then
						local up = Vector3.new(-dx / 2, 1, -dz / 2).Unit
						local right = up:Cross(Vector3.zAxis).Unit
						tilt = CFrame.fromMatrix(Vector3.zero, right, up) * tilt
					end
					grow(kind, Vector3.new(x, h + (if m.sunk then k[5] else 0), z), tilt)
					if m.among then
						grow(m.among, Vector3.new(x, h, z), tilt)
					end
					continue
				end
				for c = 0, if not k[7] then 0 elseif count < 10 then 1 else 3 do
					-- The rest of a clump rings the first, on the same slope of ground.
					local a = turn + c * 2.4
					local reach = if c == 0 then 0 else 0.9 + c * 0.35
					local ox, oz = math.cos(a) * reach, math.sin(a) * reach
					local tilt = if k[6] then CFrame.Angles(a * 3, a, a * 5) else CFrame.Angles(0, a, 0)
					local y = if c == 0 then h else (ground(x + ox, z + oz))
					if math.abs(y - h) < 4 then -- not over the lip of a cliff
						put(kind, CFrame.new(x + ox, y + k[5], z + oz) * tilt)
					end
				end
			end
		end
	end
end

function pull(n: number, parts: { BasePart }, places: { CFrame })
	for _, pair in live[n] do
		Wind.drop(pair[2])
		table.insert(free[pair[1]], pair[2])
		table.insert(parts, pair[2])
		table.insert(places, HIDDEN)
	end
	live[n] = nil
end

function move(parts: { BasePart }, places: { CFrame })
	if #parts > 0 then
		workspace:BulkMoveTo(parts, places, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

-- Watching someone else: the nearest bit of road to the camera, looked up now and then.
local function look()
	local t = os.clock()
	if t < nextLook then
		return
	end
	nextLook = t + 0.2
	local eye = workspace.CurrentCamera.CFrame.Position
	local best = math.huge
	for i = 1, course.n, 6 do
		local d = (course.main.P[i] - eye).Magnitude
		if d < best then
			best, at = d, (i - 1) * Track.DS
		end
	end
end

local function step()
	if not course then
		return
	end
	if Ride.active and Ride.st then
		at = Ride.st.s
	else
		look()
	end
	local here = at // STRETCH
	local parts, places = {}, {}
	local on, ahead = State.setting("scenery"), Gfx.q.ahead
	for n in live do
		if not on or n < here - BEHIND or n > here + ahead then
			pull(n, parts, places)
		end
	end
	if on then
		-- One stretch a frame, nearest first: no spike, and faster than anyone rides.
		for n = math.max(here - BEHIND, 0), math.min(here + ahead, course.length // STRETCH - 1) do
			if not live[n] then
				plant(n, parts, places)
				break
			end
		end
	end
	move(parts, places)
end

function Scatter.load(id: string)
	Scatter.unload()
	course = Courses.get(id)
	at, nextLook = course.startS, 0
	local style = Land.Styles[course.def.theme]
	if style then
		ground = Land.forCourse(course, style)
		paint = Land.painter(course.def.theme, course.top, course.bottom)
	end
end

function Scatter.unload()
	pullAll()
	course, ground, paint = nil, nil, nil
end

function Scatter.init()
	folder = Instance.new("Folder")
	folder.Name = "SlopelineScatter"
	folder.Parent = workspace
	for kind, k in KINDS do
		local p = Instance.new("Part")
		p.Name = kind
		p.Shape, p.Size, p.Color, p.Material = k[1], k[2], k[3], k[4]
		p.CFrame = HIDDEN
		p.Anchored = true
		p.CanCollide, p.CanTouch, p.CanQuery, p.CastShadow = false, false, false, false
		p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		simple[kind], originals[kind], free[kind] = p, p, {}
	end
	State.on("Graphics", restock)
	State.on("Repainted", function(name)
		if name == "leaf" and meshes.shrub then
			meshes.shrub.part:ClearAllChildren()
			restock()
		end
	end)
	RunService.PreRender:Connect(step)
end

return Scatter

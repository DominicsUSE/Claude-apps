--!nonstrict
-- Procedural instancing. Grass, flowers, stones and drifts are never stored or sent:
-- each stretch of roadside is worked out from its number and the noise that shaped the
-- land, just ahead of the camera, and its parts are taken back once it is behind.
-- Every copy of a kind is the same size, colour and material, so Roblox can draw them
-- in batches, and reusing one only ever changes where it stands. Where meshes are allowed
-- each kind is a small model of the real thing; otherwise it is a plain part.
-- The mountain has plants of its own, and a carpet of needles or leaves under each of its trees.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Courses = require(Shared.Courses)
local Land = require(Shared.Land)
local Noise = require(Shared.Noise)
local Track = require(Shared.Track)
local Alps = require(script.Parent.Alps)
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

-- What the mountain grows, as in KINDS, then its place in the Undergrowth model, `flex` and
-- `rate` for the wind, and whether it lies along the slope.
for kind, k in {
	tussock = { SHAPE.CornerWedge, V(1.3, 1.6, 1.3), rgb(152, 146, 100), M.Grass, 0.6, false, true, 1, 0.34, 3 },
	straw = { SHAPE.CornerWedge, V(1.2, 1.8, 1.2), rgb(163, 154, 107), M.Grass, 0.7, false, true, 2, 0.4, 2.8 },
	meadow = { SHAPE.CornerWedge, V(1.3, 1.2, 1.3), rgb(110, 127, 75), M.Grass, 0.4, false, true, 3, 0.34, 3.4 },
	hay = { SHAPE.CornerWedge, V(1.1, 1.8, 1.1), rgb(124, 136, 84), M.Grass, 0.6, false, true, 4, 0.42, 2.8 },
	fern = { SHAPE.CornerWedge, V(2.4, 1.2, 2.4), rgb(98, 122, 68), M.LeafyGrass, 0.4, false, false, 5, 0.16, 2.3 },
	blueberry = { SHAPE.Block, V(1.9, 0.9, 1.7), rgb(98, 112, 66), M.LeafyGrass, 0.3, false, false, 6, 0.06, 3 },
	alpenrose = { SHAPE.Block, V(2.4, 1.3, 2.2), rgb(84, 106, 62), M.LeafyGrass, 0.5, false, false, 7, 0.05, 2.6 },
	moss = { SHAPE.Block, V(1.8, 0.5, 1.6), rgb(104, 114, 66), M.LeafyGrass, 0.1, false, false, 8, nil, nil, true },
	gentian = { SHAPE.Block, V(0.7, 0.35, 0.7), rgb(66, 88, 152), M.Grass, 0.2, false, true, 9, 0.12, 4 },
	buttercup = { SHAPE.Block, V(0.5, 0.4, 0.5), rgb(196, 170, 66), M.Grass, 0.7, false, true, 10, 0.3, 3.3 },
	clover = { SHAPE.Block, V(0.6, 0.4, 0.6), rgb(192, 174, 178), M.Grass, 0.4, false, true, 11, 0.2, 3.6 },
	needles = { SHAPE.Block, V(5.2, 0.3, 5.2), rgb(92, 74, 56), M.Ground, 0.02, false, false, 12, nil, nil, true },
	leaves = { SHAPE.Block, V(4.6, 0.3, 4.6), rgb(120, 94, 68), M.Ground, 0.02, false, false, 13, nil, nil, true },
	branch = { SHAPE.Block, V(5, 0.3, 0.4), rgb(110, 97, 85), M.Wood, 0.15, false, false, 14, nil, nil, true },
	bough = { SHAPE.Block, V(4, 0.35, 1.4), rgb(82, 98, 70), M.LeafyGrass, 0.15, false, false, 15, nil, nil, true },
	cones = { SHAPE.Block, V(0.6, 0.25, 0.3), rgb(122, 94, 69), M.Wood, 0.12, false, true, 16, nil, nil, true },
	stalks = { SHAPE.CornerWedge, V(0.4, 1.8, 0.4), rgb(154, 135, 98), M.Grass, 0.7, false, true, 17, 0.3, 3.4 },
	seedling = { SHAPE.CornerWedge, V(1.8, 3, 1.8), rgb(64, 88, 62), M.LeafyGrass, 1.4, false, false, 18, 0.07, 2.6 },
	seedling2 = { SHAPE.CornerWedge, V(2.4, 4.6, 2.4), rgb(64, 88, 62), M.LeafyGrass, 2.2, false, false, 19, 0.06, 2.2 },
	snowling = { SHAPE.CornerWedge, V(2.4, 4.2, 2.4), rgb(150, 166, 162), M.LeafyGrass, 2, false, false, 20, 0.03, 2 },
	beechling = { SHAPE.Block, V(1.6, 1.8, 1.6), rgb(134, 154, 88), M.LeafyGrass, 2, false, false, 21, 0.14, 2.6 },
	rush = { SHAPE.CornerWedge, V(1.2, 2.2, 1.2), rgb(84, 98, 54), M.Grass, 0.9, false, true, 22, 0.26, 2.6 },
	earth = { SHAPE.Block, V(5.6, 0.3, 4.6), rgb(86, 72, 58), M.Ground, 0, false, false, 23, nil, nil, true },
	windrow = { SHAPE.Ball, V(5, 5, 5), rgb(238, 243, 248), M.Snow, -2.2, false, false, 24, nil, nil, true },
} do
	KINDS[kind] = k
	MESHES[kind] = { wild = k[8], flex = k[9], rate = k[10], lies = k[11] }
end

-- What gathers at the foot of a tree
local UNDER = { Spruce = "needles", SpruceLoaded = "needles", Fir = "needles", Larch = "needles", LarchDusted = "needles", StonePine = "needles", StonePineLoaded = "needles", Maple = "leaves", Beech = "leaves", Birch = "leaves" }

-- What comes up beside the things people have put on the meadow: the scythe does not reach the foot
-- of a fence, and cattle tread the ground bare where they drink and where they are let out.
-- `box` is half as wide and long as the thing; it all grows within `past` of that, `many` in all.
local BY: { [string]: any } = {
	Farmfence = { box = V(8, 0, 0.2), past = 1, many = 11, { "hay", 0.5 }, { "straw", 0.72 }, { "meadow", 0.9 }, { "tussock", 1 } },
	Drystone = { box = V(8, 0, 1), past = 1.6, many = 11, { "hay", 0.45 }, { "fern", 0.6 }, { "straw", 0.8 }, { "moss", 1 } },
	Villagewell = { box = V(4, 0, 4), past = 4, many = 7, { "earth", 1 } },
	Stable = { box = V(7.5, 0, 15.5), past = 4, many = 9, front = true, { "earth", 1 } },
	Stadel = { box = V(6, 0, 7), past = 1.8, many = 10, { "hay", 0.6 }, { "straw", 1 } },
	Brook = { box = V(1.2, 0, 0), past = 5, many = 5, { "rush", 0.62 }, { "hay", 0.86 }, { "buttercup", 1 } },
}
BY.BrookBelow = BY.Brook

-- The colours of the land on the mountain, and what Roblox gives them everywhere else
local LAND = {
	[M.LeafyGrass] = { rgb(110, 127, 75), rgb(115, 132, 74) },
	[M.Grass] = { rgb(128, 133, 87), rgb(106, 127, 63) },
	[M.Ground] = { rgb(92, 76, 59), rgb(102, 92, 59) },
	[M.Mud] = { rgb(76, 78, 52), rgb(58, 46, 36) },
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
local alpine = false
local feet: { [number]: { any } } = {} -- the trees beside each stretch of a mountain road
local yards: { [number]: { any } } = {} -- and the fences, troughs and brooks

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
-- all are ready the simple ones stand in, and longer for a kind there is no room for just now.
-- A later call takes over from one still at work.
local restocked = 0
local function restock()
	restocked += 1
	local turn = restocked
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
	local wild = Alps.item("Undergrowth")
	local shown = 0
	while true do
		local missing, ready = false, 0
		for kind, m in MESHES do
			if turn ~= restocked then
				return
			end
			if not meshes[kind] and (alpine or not m.wild) then
				local piece = if m.wild then wild.variants[m.wild][1][1] else nil
				local shape = if piece then Alps.shape(wild, piece, Shapes.breathe) else { p = table.clone(m.shape.p), n = m.shape.n, t = m.shape.t, f = m.shape.f }
				local part, offset = Shapes.bake(shape)
				if Shapes.failed then
					return
				elseif not part then
					missing = true
					continue
				end
				local size = m.size or 1
				part.Name = kind
				part.Size *= size
				part.DoubleSided = true
				part.Material, part.Color = KINDS[kind][4], KINDS[kind][3]
				if piece then
					part.Material, part.Color = M[piece.mat or "Grass"], Color3.fromHex(piece.color or "FFFFFF")
					m.skin, m.tint = piece.skin, if piece.skin then Alps.tint(shape) else nil
				end
				part.CastShadow = false
				part.CFrame = HIDDEN
				meshes[kind] = { part = part, offset = CFrame.new(offset * size) }
			end
		end
		-- Some need their leaves painted first.
		local patience = os.clock() + 15
		for kind, m in MESHES do
			if not meshes[kind] then
				continue
			elseif m.skin then
				local skin = Paint.skin(m.skin)
				while not skin and not Paint.failed and os.clock() < patience do
					task.wait(0.5)
					skin = Paint.skin(m.skin)
				end
				m.bare = not skin
				if skin and not meshes[kind].part:FindFirstChildWhichIsA("SurfaceAppearance") then
					Paint.dress(meshes[kind].part, m.skin, m.tint)
				end
			end
			missing = missing or m.bare and not Paint.failed
			ready += if m.bare then 0 else 1
		end
		if not Gfx.q.meshes or turn ~= restocked then
			return
		end
		if ready > shown then
			shown = ready
			pullAll()
			for kind, list in free do
				for _, p in list do
					p:Destroy()
				end
				table.clear(list)
				if meshes[kind] and not MESHES[kind].bare then
					originals[kind] = meshes[kind].part
				end
			end
			detailed = true
		end
		if not missing then
			return
		end
		task.wait(40)
	end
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

-- The same for the mountain, by how far down the road it is: s counts the villages, the woods
-- and the meadows off, and `out` is how far from the road. slope: how steep it is just here.
-- sunny: how much it leans to the sun.
local function chooseWild(material: Enum.Material, s: number, out: number, x: number, z: number, r: number, slope: number, sunny: number): string?
	local patch = Noise.fbm(x / 45, z / 45, 33.1, 2)
	local drift = Noise.fbm(x / 26, z / 26, 71.9, 2) -- flowers keep to small places
	local wooded = (s > 470 and s < 1600) or (s > 2230 and s < 3180) or (s > 7540 and s < 8420)
	if material == M.Rock or material == M.Slate or material == M.Basalt then
		-- Only the ledges hold any soil, and only there does a stone come to rest.
		if slope > 0.55 then
			return nil
		end
		return if r < 0.24 then "stone1" elseif r < 0.44 then "stone2" elseif r < 0.55 then "moss" elseif r < 0.66 then "straw" else nil
	elseif slope > 1.1 then
		return nil
	elseif material == M.Snow then
		if s > 2230 and patch > 0.06 and r < 0.6 then
			-- Where the wind or the sun has thinned the snow, the ground shows through in clumps.
			return if r < 0.2 then "straw" elseif r < 0.3 then "tussock" elseif r < 0.38 then "alpenrose" elseif r < 0.46 then "blueberry" elseif r < 0.54 then "stone2" else "moss"
		elseif wooded then
			if out > 6 and r < 0.4 and Noise.fbm(x / 19, z / 19, 44.6, 1) > 0.22 then
				return "snowling" -- young spruce come up in troops, where one old tree fell
			end
			return if r < 0.05 then "windrow" elseif r < 0.12 then "stone1" elseif r < 0.17 then "snowling" elseif r < 0.28 then "branch" elseif r < 0.37 then "bough" elseif r < 0.44 then "cones" elseif r < 0.5 then "stalks" elseif r < 0.56 and out > 8 then "needles" else nil
		end
		return if r < 0.13 then "windrow" elseif r < 0.21 then "stone1" elseif r < 0.3 then "stone2" elseif r < 0.44 then "stalks" elseif r < 0.48 and s < 3000 then "snowling" else nil
	elseif s < 6500 then -- the first bare ground, and the gorge
		return if r < 0.24 then "tussock" elseif r < 0.44 then "straw" elseif r < 0.55 then "blueberry" elseif r < 0.62 then "alpenrose" elseif r < 0.7 then "moss" elseif r < 0.76 then "stone2" elseif r < 0.8 then "stone1" elseif r < 0.86 and drift > 0.1 then "gentian" elseif r < 0.9 then "seedling" else nil
	elseif wooded and patch < 0.24 then
		if out < 5 then
			return if r < 0.5 then "meadow" elseif r < 0.7 then "fern" elseif r < 0.8 then "stone2" else "hay"
		end
		return if r < 0.24 then "fern" elseif r < 0.4 then "blueberry" elseif r < 0.5 then "moss" elseif r < 0.62 then "leaves" elseif r < 0.7 then "beechling" elseif r < 0.76 then "seedling2" elseif r < 0.82 then "branch" elseif r < 0.86 then "stone1" elseif r < 0.95 then "meadow" else nil
	elseif material == M.Mud then
		return if r < 0.55 then "rush" elseif r < 0.7 then "hay" elseif r < 0.76 and drift > 0 then "buttercup" else nil
	elseif sunny > 0.22 + patch * 0.3 then -- the dry side of a hump: thin, pale, and first in seed
		return if r < 0.34 then "tussock" elseif r < 0.62 then "straw" elseif r < 0.7 then "stone2" elseif drift > 0.1 and r < 0.8 then "clover" else nil
	end
	-- Meadow in parcels: one is cut short, the next left for hay with its flowers, another grazed.
	local parcel = Noise.fbm(x / 130, z / 130, 5.7, 1)
	if parcel > 0.1 then
		return if r < 0.6 then "meadow" elseif r < 0.63 then "clover" else nil
	elseif parcel < -0.08 then
		if drift > 0.08 and r < 0.55 then
			return if s < 7100 and r < 0.14 then "gentian" elseif Noise.fbm(x / 70, z / 70, 15.2, 1) > 0 then "buttercup" else "clover"
		end
		return if r < 0.72 then "hay" elseif r < 0.84 then "straw" elseif r < 0.96 then "meadow" else nil
	end
	-- Cattle leave the coarse tufts and what grows round their old droppings.
	return if r < 0.34 then "meadow" elseif r < 0.56 then "tussock" elseif r < 0.66 then "hay" elseif r < 0.7 then "stone2" elseif drift > 0.16 and r < 0.8 then "buttercup" else nil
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
	-- How much lower a mountain plant stands on a slope, so that its lower side still meets the ground.
	local function deep(kind: string, slope: number): number
		local m = MESHES[kind]
		return if m.wild and not m.lies then KINDS[kind][2].X * 0.4 * math.min(slope, 1) else 0
	end
	-- What lies on the ground here, whichever way a kind is shown.
	local function lay(kind: string, x: number, h: number, z: number, turn: number, up: Vector3)
		local m = MESHES[kind]
		local tilt = CFrame.Angles(0, turn, 0)
		if m.lies then
			tilt = CFrame.fromMatrix(Vector3.zero, up:Cross(Vector3.zAxis).Unit, up) * tilt
		end
		if originals[kind] ~= simple[kind] then
			grow(kind, Vector3.new(x, h - deep(kind, math.sqrt(math.max(1 - up.Y * up.Y, 0)) / up.Y), z), tilt)
		else
			put(kind, CFrame.new(x, h, z) * tilt * CFrame.new(0, KINDS[kind][5], 0))
		end
	end
	for _, tree in feet[n] or {} do
		local at, h = tree.at, (ground(tree.at.X, tree.at.Z))
		local up = Vector3.new(h - (ground(at.X + 2, at.Z)), 2, h - (ground(at.X, at.Z + 2))).Unit
		lay(tree.kind, at.X, h, at.Z, rng:NextNumber(0, 6.28), up)
		for k = 1, if Gfx.q.plants < 10 then 0 else 3 do
			local a, far, r = rng:NextNumber(0, 6.28), rng:NextNumber(1.8, 5.5), rng:NextNumber()
			local x, z = at.X + math.cos(a) * far, at.Z + math.sin(a) * far
			local y, edge = ground(x, z)
			local snowy = paint(x, y, z, 0, edge) == M.Snow
			-- Where the snow melted back from the trunk, the first green shows; higher up only what fell on it.
			local kind = if snowy then (if r < 0.2 then "cones" elseif r < 0.32 then "bough" elseif r < 0.42 then "branch" elseif r < 0.62 and n * STRETCH > 2230 then "blueberry" else nil)
				elseif r < 0.26 then "cones" elseif r < 0.48 then "fern" elseif r < 0.66 then "moss" elseif r < 0.8 then "blueberry" elseif r < 0.88 then "branch" else nil
			if kind and edge > 7 and math.abs(y - h) < 3 then
				lay(kind, x, y, z, a * 5, up)
			end
		end
	end
	for _, yard in yards[n] or {} do
		local by, cf = yard.by, yard.at
		for _ = 1, math.ceil(by.many * math.min(Gfx.q.plants / 20, 1)) do
			-- A place round its rim, more often along the longer sides
			local w, d, past = by.box.X, by.box.Z, rng:NextNumber() ^ 1.5 * by.past
			local t, side, r = rng:NextNumber(-1, 1), if rng:NextNumber() < 0.5 then -1 else 1, rng:NextNumber()
			local spot = if by.front then V(t * w, 0, -d - past) elseif rng:NextNumber() < w / (w + d) then V(t * w, 0, side * (d + past)) else V(side * (w + past), 0, t * d)
			local p = cf * spot
			local h, edge = ground(p.X, p.Z)
			if edge > 7 and math.abs(h - cf.Y) < 4 and paint(p.X, h, p.Z, 0, edge) ~= M.Snow then
				for _, kind in ipairs(by) do
					if r < kind[2] then
						lay(kind[1], p.X, h, p.Z, rng:NextNumber(0, 6.28), Vector3.new(h - (ground(p.X + 2, p.Z)), 2, h - (ground(p.X, p.Z + 2))).Unit)
						break
					end
				end
			end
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
			-- Along the villages of the mountain the first twelve studs are paved.
			local bare = if alpine and (s < 420 or s > 8440) then 12.5 else 7
			if edge < bare or h < road.Y - 30 or rng:NextNumber() > 0.7 + Noise.fbm(x / 38, z / 38, 52.3, 2) then
				continue
			end
			local dx, dz = (ground(x + 2, z)) - h, (ground(x, z + 2)) - h
			local slope = math.max(math.abs(dx), math.abs(dz)) / 2
			local on = paint(x, h, z, slope, edge)
			local kind = if alpine then chooseWild(on, s, edge - 4, x, z, r, slope, -(dx * 0.94 + dz * 0.34) / 2) else choose(on, x, z, r)
			if kind == "windrow" then
				-- Snow drifts on snow, where it can lie: with all of its rim on it, and along the wind.
				turn = 0.6 + turn * 0.08
				for k = 0, 3 do
					local ax, az = x + math.cos(turn + k * 1.571) * 7, z - math.sin(turn + k * 1.571) * 7
					local y, e = ground(ax, az)
					if slope > 0.45 or e < 5 or math.abs(y - h) > 3.5 or paint(ax, y, az, 0, e) ~= M.Snow then
						kind = nil
						break
					end
				end
			end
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
					grow(kind, Vector3.new(x, h + (if m.sunk then k[5] else 0) - deep(kind, slope), z), tilt)
					if m.among and originals[m.among] ~= simple[m.among] then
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

local noted: { [string]: boolean } = {} -- by place: one that streamed out and in again is the same one

-- Notes a tree, or something of BY, with the stretch of road it stands beside.
local function root(model: Instance)
	local kind, by, cf = UNDER[model.Name], BY[model.Name], model:GetAttribute("At")
	if not alpine or not (kind or by) or typeof(cf) ~= "CFrame" or (model:GetAttribute("Scale") or 1) < 0.6 then
		return
	end
	local id = `{model.Name} {cf.Position}`
	if noted[id] then
		return
	end
	noted[id] = true
	local main = course.main
	local function note(into: { [number]: { any } }, p: Vector3, what: any)
		local best, i = 110, nil
		for step, around in { 12, 1 } do
			local from, to = main.i0, main.i1
			if step == 2 then
				from, to = math.max(i - 12, from), math.min(i + 12, to)
			end
			for k = from, to, around do
				local d = (main.P[k] - p).Magnitude
				if d < best then
					best, i = d, k
				end
			end
			if not i then
				return
			end
		end
		if best < (if kind then 75 else 95) then
			local n = (i - main.i0) * Track.DS // STRETCH
			into[n] = into[n] or {}
			table.insert(into[n], what)
		end
	end
	if kind then
		note(feet, cf.Position, { at = cf.Position, kind = kind })
	elseif by == BY.Brook then -- a line of pools laid end to end
		for _, reach in model:GetChildren() do
			if reach:IsA("BasePart") and reach.Size.Z > 6 then
				for along = 4 - reach.Size.Z / 2, reach.Size.Z / 2, 8 do
					local at = reach.CFrame * CFrame.new(0, 0, along)
					note(yards, at.Position, { at = at, by = by })
				end
			end
		end
	else
		note(yards, cf.Position, { at = cf, by = by })
	end
end

function Scatter.load(id: string)
	Scatter.unload()
	course = Courses.get(id)
	alpine = course.def.theme == "Alpine"
	at, nextLook = course.startS, 0
	local style = Land.Styles[course.def.theme]
	if style then
		ground = Land.forCourse(course, style)
		paint = Land.painter(course.def.theme, course.top, course.bottom)
	end
	if alpine then
		for material, colours in LAND do
			workspace.Terrain:SetMaterialColor(material, colours[1])
		end
		for _, model in CollectionService:GetTagged("Grown") do
			root(model)
		end
		for kind, m in MESHES do
			if m.wild and not meshes[kind] and Gfx.q.meshes then
				task.spawn(restock) -- some may be there, from a visit cut short
				break
			end
		end
	end
end

function Scatter.unload()
	pullAll()
	if alpine then
		for material, colours in LAND do
			workspace.Terrain:SetMaterialColor(material, colours[2])
		end
	end
	course, ground, paint, alpine = nil, nil, nil, false
	table.clear(feet)
	table.clear(yards)
	table.clear(noted)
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
	CollectionService:GetInstanceAddedSignal("Grown"):Connect(root)
	State.on("Graphics", restock)
	State.on("Repainted", function(name)
		local function each(kind: string, list: { BasePart })
			if MESHES[kind] and MESHES[kind].skin == name then
				for _, p in list do
					if p:FindFirstChildWhichIsA("SurfaceAppearance") then
						Paint.dress(p, name)
					end
				end
			end
		end
		for kind, m in meshes do
			each(kind, { m.part })
			each(kind, free[kind])
		end
		for _, set in live do
			for _, pair in set do
				each(pair[1], { pair[2] })
			end
		end
	end)
	RunService.PreRender:Connect(step)
end

return Scatter

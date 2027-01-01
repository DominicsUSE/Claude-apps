--!nonstrict
-- The plain parts that stand in for the models of houses, trees and what lies about: they carry
-- the collisions, and are what Low graphics shows. The Alpine course and the summit share them.

local Kit = require(script.Parent.Parent.Kit)

local V, rgb = Vector3.new, Color3.fromRGB
local M = Enum.Material
local part = Kit.part
local hex = Color3.fromHex

local StandIns = {}

local LIME, RUBBLE, SLATE, SHINGLE, SNOW = hex("D3CDBF"), hex("9A958B"), hex("5B5F63"), hex("6F675E"), hex("EEF2F6")
local WOOD, STONE, IRON, GLASS = hex("7D6E5C"), hex("8E8A82"), hex("4A4D4C"), hex("4A565F")

-- Window boxes: geraniums below, fir twigs up where it is winter.
local GERANIUM, TWIGS = hex("9E3B3E"), hex("4B5746")
StandIns.TWIGS = TWIGS
local DEEP = 15 -- how far walls reach below the door
StandIns.DEEP = DEEP
local RIME, BARK, PALE = rgb(230, 236, 242), rgb(106, 93, 82), rgb(214, 208, 196)
StandIns.BARK = BARK

-- Timber and shutters. A house keeps its shape and takes its colours from here.
StandIns.TIMBER = { burnt = hex("624838"), dark = hex("735443"), brown = hex("7C5840"), warm = hex("8A6446"), grey = hex("7D6E5E"), pale = hex("8A7762") }
StandIns.PAINT = { green = hex("55684F"), moss = hex("5B6B58"), red = hex("7E3F38"), blue = hex("5F7480"), ochre = hex("8F7440"), brown = hex("6B5A48"), grey = hex("7A8184") }

-- The shape of each building, as houses.py draws it: half its width across the ridge, where its
-- walls start and end along the ridge, the heights of ground floor and eaves, and how the roof
-- lies. `along`: its ridge runs beside the road, not toward it. `plain`: rendered all the way up.
StandIns.HOUSES = {
	Walser = {
		{ w = 14, from = -16, to = 16, base = 8.6, eave = 24.4, pitch = 0.52, over = 4.2, below = RUBBLE },
		{ w = 12, from = -14, to = 13, base = 8.6, eave = 16.4, pitch = 0.52, over = 4.2, below = RUBBLE },
	},
	Tyrol = { { w = 20, from = -20, to = 28, base = 9.6, eave = 18.4, pitch = 0.37, over = 5.4, balcony = 9.8 } },
	Dwelling = { { w = 16.5, from = -15, to = 17, base = 9.6, eave = 18.4, pitch = 0.37, over = 5.4, balcony = 9.8, below = hex("D2C6AE") } },
	Engadine = {
		{ w = 16.5, from = -17, to = 19, base = 10.6, eave = 20.5, pitch = 0.44, over = 2, plain = hex("D6C7AA") },
		{ w = 14.5, from = -15, to = 17, base = 10.6, eave = 20.5, pitch = 0.44, over = 2, plain = hex("C6B297") },
	},
	Inn = { { w = 22, from = -17, to = 19, base = 19.6, eave = 28.4, pitch = 0.42, over = 5.6, balcony = 10.8 } },
	Shop = {
		{ w = 11.5, from = -12, to = 13, base = 9.8, eave = 18.2, pitch = 0.62, over = 3.4, awning = hex("A3A694") },
		{ w = 11, from = -14, to = 14, base = 9.8, eave = 18.2, pitch = 0.55, over = 3.4, along = true, plain = hex("CDBE9E"), awning = hex("A88B7E") },
		{ w = 13, from = -11, to = 15, base = 9.8, eave = 18.2, pitch = 0.46, over = 3.4, below = hex("D0C5AF"), awning = hex("8F845F") },
	},
	Stable = { { w = 13, from = -14, to = 14, base = 8.2, eave = 18.2, pitch = 0.5, over = 3.8, below = RUBBLE, bare = true } },
	Stadel = { { w = 8, from = -8.5, to = 8.5, base = 4.4, eave = 16.6, pitch = 0.5, over = 3, below = hex("5A4538"), bare = true } },
	Church = { { w = 12, from = -15, to = 28, base = 8, eave = 17.5, pitch = 1.02, over = 1.3, plain = hex("DAD4C5"), bare = true, tower = { x = -15.4, z = -10.8, w = 11.2, eave = 47, spire = 48 } } },
	Chapel = { { w = 6.2, from = -7.5, to = 8, base = 5, eave = 10.4, pitch = 0.95, over = 1.7, plain = LIME, bare = true } },
	Depot = { { w = 15, from = -20, to = 20, base = 11.4, eave = 15.6, pitch = 0.3, over = 3.6, along = true, gates = { -13, -1.6, 9.8 } } },
	Firehouse = { { w = 13, from = -12, to = 14, base = 11.8, eave = 15.4, pitch = 0.5, over = 3, plain = LIME, gates = { -6.1, 6.1 } } },
	Liftstation = { { w = 12, from = -15, to = 15, base = 5, eave = 17, pitch = 0.42, over = 3, below = hex("A5A6A2"), gates = { 0 } } },
	Clubhut = { { w = 12.5, from = -11, to = 12, base = 8.8, eave = 16.4, pitch = 0.78, over = 2.4, below = RUBBLE } },
	Keeper = { { w = 12, from = -14, to = 14, base = 10, eave = 19, pitch = 0.55, over = 2.2, along = true, plain = hex("965A4C") } },
	Forester = { { w = 9, from = -9, to = 9, base = 1.4, eave = 10.2, pitch = 0.62, over = 2.8, below = RUBBLE } },
}

-- What stands in for everything smaller: boxes of size, centre, colour and material.
StandIns.THINGS = {
	Drystone = { { V(16.2, 7, 1.8), V(0, -0.5, 0), STONE, M.Cobblestone } },
	Terracewall = { { V(16.2, 12, 1.8), V(0, 0, 0.9), STONE, M.Cobblestone } },
	Stairs = { { V(6.4, 6, 5), V(0, 0, -8), STONE, M.Slate }, { V(8.4, 9, 5.4), V(0, 1.5, -2.7), STONE, M.Cobblestone } },
	Farmfence = { { V(16, 0.4, 0.3), V(0, 3.2, 0), WOOD, M.Wood }, { V(16, 0.4, 0.3), V(0, 1.6, 0), WOOD, M.Wood } },
	Villagewell = { { V(9.6, 4, 9.6), V(0, 1.4, 0), STONE, M.Slate }, { V(1.8, 9, 1.8), V(0, 6, 0), STONE, M.Slate }, { V(1.9, 0.6, 1.9), V(0, 9, 0), GERANIUM, M.Wood, "Petal" } },
	Trough = { { V(9, 1.6, 2.4), V(0, 1.6, 0), WOOD, M.Wood } },
	Streetlamp = { { V(0.4, 13, 0.4), V(0, 6, 0), IRON, M.Metal }, { V(0.3, 0.3, 3), V(0, 12.4, -1.5), IRON, M.Metal } },
	Logbench = { { V(6.4, 0.4, 1.6), V(0, 1.6, 0), WOOD, M.Wood }, { V(6.4, 1.2, 0.2), V(0, 2.9, 1), WOOD, M.Wood } },
	Busstop = { { V(15.4, 8, 0.6), V(0, 4, 3.2), WOOD, M.Wood, "Timber" }, { V(17, 0.6, 8), V(0, 9, 0), SHINGLE, M.Wood }, { V(0.6, 8, 0.6), V(-7.2, 4, -3.2), WOOD, M.Wood }, { V(0.6, 8, 0.6), V(7.2, 4, -3.2), WOOD, M.Wood } },
	Noticeboard = { { V(6, 4, 0.4), V(0, 4.6, 0), WOOD, M.Wood, "Timber" }, { V(0.5, 6, 0.5), V(0, 2, 0.2), WOOD, M.Wood } },
	Garden = { { V(15, 1, 10), V(0, 0, 0), hex("5C4C3B"), M.Ground }, { V(16, 2.4, 0.2), V(0, 1.6, -5.4), WOOD, M.Wood } },
	Woodpile = { { V(11, 5, 2.8), V(0, 2.4, -0.3), WOOD, M.Wood } },
	Trunks = { { V(6.4, 4.6, 18), V(0, 2, 0), WOOD, M.Wood } },
	Haycart = { { V(5, 3.4, 11), V(0, 4.6, 0), hex("9A8A55"), M.Grass }, { V(4.6, 1, 11), V(0, 2, 0), WOOD, M.Wood } },
	Churns = { { V(6.4, 0.5, 2.8), V(0, 3, 0), WOOD, M.Wood }, { V(5, 2, 1), V(0, 4.2, 0), hex("969CA0"), M.Metal } },
	Sled = { { V(4, 2, 8), V(0, 1.6, 0), WOOD, M.Wood } },
	Skirack = { { V(8.6, 5, 0.6), V(0, 2.8, 0), hex("6F6458"), M.Wood } },
	Laundry = { { V(13, 0.2, 0.2), V(0, 7.2, 0), WOOD, M.Wood }, { V(8, 3.6, 0.2), V(-1, 5.2, -1), hex("CFCCC2"), M.Fabric } },
	Appletree = { { V(1.2, 6, 1.2), V(0, 2, 0), hex("655A4E"), M.Wood }, { V(9.6, 6.6, 9.6), V(0, 7.6, 0), hex("6B7850"), M.Grass } },
	Haystack = { { V(3.8, 6, 3.6), V(-4, 2.6, 0.6), hex("9A8A55"), M.Grass }, { V(3.8, 6, 3.6), V(4.2, 2.6, 1), hex("9A8A55"), M.Grass } },
	Beehouse = { { V(16.4, 6, 4.6), V(0, 3.6, 0.5), WOOD, M.Wood, "Timber" }, { V(18.4, 0.6, 7), V(0, 6.8, 0.2), SHINGLE, M.Wood } },
	Wayside = { { V(0.7, 10, 0.6), V(0, 5, 0), hex("6B5745"), M.Wood, "Timber" }, { V(4.4, 0.6, 0.5), V(0, 6.9, 0), hex("6B5745"), M.Wood } },
	Innterrace = { { V(34, 7, 15), V(0, -1.9, 0), STONE, M.Cobblestone }, { V(33, 3, 0.4), V(0, 3.1, -7), hex("7D6853"), M.Wood, "Timber" }, { V(33, 0.6, 0.6), V(0, 4.4, -7), GERANIUM, M.Wood, "Petal" } },
	Tractor = { { V(2, 2.4, 6), V(0, 3.2, -2.4), StandIns.PAINT.red, M.SmoothPlastic, "Accent" }, { V(6, 4, 4.4), V(0, 2.2, 2.4), hex("3A3C3F"), M.SmoothPlastic } },
	Liftmast = { { V(1.4, 32, 1.4), V(0, 10, 0), hex("7F8587"), M.Metal }, { V(11, 0.8, 0.8), V(0, 26, 0), hex("7F8587"), M.Metal } },
	Liftchair = { { V(5, 2.6, 0.4), V(0, -8, 0.6), WOOD, M.Wood } },
}

-- What each variant of a model measures, for its stand-in and the room it needs:
-- { height, foot of its crown, reach of its boughs, thickness of its trunk }
local TREES: { [string]: any } = {
	Spruce = { look = "tiers", color = rgb(58, 80, 60), { 72, 27, 9, 1.15 }, { 62, 7, 10, 1.2 }, { 55, 4, 7.7, 0.95 }, { 27, 1.5, 6, 0.5 }, { 69, 21, 11, 1.75 } },
	SpruceLoaded = { look = "tiers", color = rgb(58, 80, 60), { 72, 9.5, 12, 1.15 }, { 62, 2.5, 13.5, 1.2 }, { 55, 1.4, 10.3, 0.95 }, { 27, 1.5, 8, 0.5 }, { 69, 7.4, 14.7, 1.75 } }, -- free-standing, among the houses
	Fir = { look = "tiers", color = rgb(52, 74, 60), { 68, 22, 10, 1.35 }, { 56, 8, 10, 1.2 }, { 34, 2, 8, 0.7 } },
	Larch = { look = "tiers", color = rgb(116, 133, 80), bare = rgb(128, 117, 106), { 64, 20, 10, 1.25 }, { 52, 8, 10, 1.1 }, { 28, 3, 6.5, 0.5 }, { 50, 14, 12, 1.9 } },
	StonePine = { look = "tiers", color = rgb(56, 78, 62), { 41, 5, 9, 1.35 }, { 31, 1.5, 7, 0.95 }, { 48, 23, 9.5, 1, look = "balls" }, { 36, 13, 9.5, 1, look = "balls" } },
	WindSpruce = { look = "tiers", color = rgb(58, 80, 60), { 22, 1, 7.5, 0.7 }, { 16.5, 1, 7, 0.62 }, { 9, 0.5, 6.2, 0.45 } },
	MountainPine = { look = "bush", color = rgb(60, 84, 60), { 4, 0, 6.5, 0 }, { 4.7, 0, 9, 0 }, { 2.9, 0, 5, 0 } },
	Maple = { look = "balls", color = rgb(98, 118, 68), { 48, 11, 20, 1.75 }, { 38, 9, 14, 1.1 } },
	Beech = { look = "balls", color = rgb(104, 128, 70), { 57, 19, 14, 1.3 }, { 47, 8, 13, 1.1 }, { 26, 4, 7.5, 0.55 } },
	Birch = { look = "balls", color = rgb(116, 136, 78), { 46, 12, 9.5, 0.56 }, { 35, 7, 8, 0.42 } },
	Rowan = { look = "balls", color = rgb(90, 112, 66), { 22, 6, 7.5, 0.34 }, { 14, 1.5, 7, 0.22 } },
}
TREES.LarchDusted, TREES.StonePineLoaded, TREES.MountainPineLoaded = TREES.Larch, TREES.StonePine, TREES.MountainPine

StandIns.TREES = TREES

-- Where the seven trees of a stand are, two ways, as printed by `art/alps/trees.py layouts`: x, z, scale.
-- Each way is made for five steepnesses of ground, rising toward +Z.
StandIns.LAYOUTS = {
	{ { -2.7, -1.7, 0.99 }, { 3.4, 13.8, 0.88 }, { 16.9, -0.6, 0.85 }, { 8.9, -11.8, 0.97 }, { -7.4, -13.3, 0.96 }, { -18.6, 1.1, 0.82 }, { -6.8, 12.9, 0.88 } },
	{ { 2.4, -1.4, 0.93 }, { 7.4, 16.9, 1.01 }, { 12.4, 1.5, 0.88 }, { 6.2, -10.2, 1.05 }, { -7.2, -13, 0.82 }, { -16.8, -0.1, 1.06 }, { -6.9, 15, 0.96 } },
}
StandIns.SLOPES = { 0, 0.35, 0.7, 1.05, 1.4 }

-- The parts of a building: ground floor, upper floor, gables, roof, and enough of a face.
function StandIns.house(m: Model, cf: CFrame, plan: any, timber: Color3, accent: Color3, snow: number)
	local at = if plan.along then cf * CFrame.Angles(0, math.pi / 2, 0) else cf
	local w, long, mid = plan.w, plan.to - plan.from, (plan.from + plan.to) / 2
	local rise = w * plan.pitch
	local below = plan.plain or plan.below or LIME
	part(m, V(2 * w - 0.6, plan.base + DEEP, long - 0.6), at * CFrame.new(0, (plan.base - DEEP) / 2, mid), below, if below == RUBBLE then M.Cobblestone else M.Plaster, { collide = true, name = "Base" })
	local color, material, name = timber, M.Wood, "Timber"
	if plan.plain then
		color, material, name = plan.plain, M.Plaster, "Upper"
		-- Shows nothing: the model takes the colour of its beams and doors from it.
		part(m, V(0.2, 0.2, 0.2), at * CFrame.new(0, plan.eave, mid), timber, M.Wood, { name = "Timber", shadow = false })
	end
	part(m, V(2 * w - 0.5, plan.eave - plan.base, long - 0.5), at * CFrame.new(0, (plan.eave + plan.base) / 2, mid), color, material, { name = name, collide = true })
	local span = (w + plan.over) / math.cos(math.atan(plan.pitch))
	for _, side in { -1, 1 } do
		part(m, V(long - 0.5, rise, w), at * CFrame.new(side * w / 2, plan.eave + rise / 2, mid) * CFrame.Angles(0, -side * math.pi / 2, 0), color, material, { shape = "Wedge" })
		local slab = at * CFrame.new(side * (w + plan.over) / 2, plan.eave + rise - plan.pitch * (w + plan.over) / 2 + 0.6, mid) * CFrame.Angles(0, 0, -side * math.atan(plan.pitch))
		part(m, V(span, 0.8, long + 8), slab, SLATE, M.Slate)
		if snow > 0 then
			part(m, V(span + 0.4, 1.4, long + 8.4), slab * CFrame.new(0, 1, 0), SNOW, M.Snow, { shadow = false })
		end
	end
	local front = if plan.along then -w else plan.from
	local half = if plan.along then long / 2 else w
	if plan.gates then
		for _, x in plan.gates do
			part(m, V(9, 9.4, 0.4), cf * CFrame.new(x, 4.8, front - 0.1), accent, M.Wood, { name = "Accent", shadow = false })
		end
		return
	end
	part(m, V(4, 6.8, 0.4), cf * CFrame.new(0, 3.4, front - 0.1), timber:Lerp(Kit.Ink, 0.3), M.Wood, { shadow = false })
	if plan.balcony then
		part(m, V(2 * half - 3, 3.4, 4), cf * CFrame.new(0, plan.balcony + 1.6, front - 2), timber:Lerp(Kit.Ink, 0.12), M.Wood)
	end
	if plan.awning then
		part(m, V(2 * half - 3, 0.4, 4.6), cf * CFrame.new(0, 7.6, front - 2.2) * CFrame.Angles(math.rad(-20), 0, 0), plan.awning, M.Fabric)
	end
	if plan.tower then
		local tower = plan.tower
		local foot = cf * CFrame.new(tower.x, 0, tower.z)
		part(m, V(tower.w, tower.eave + DEEP, tower.w), foot * CFrame.new(0, (tower.eave - DEEP) / 2, 0), plan.plain, M.Plaster, { collide = true })
		Kit.pyramid(m, tower.w + 2, tower.spire, foot * CFrame.new(0, tower.eave, 0), SHINGLE, M.Wood)
	end
	if plan.bare then
		return
	end
	part(m, V(0.2, 0.2, 0.2), at * CFrame.new(0, plan.eave, mid), if snow > 0 then TWIGS else GERANIUM, M.Wood, { name = "Petal", shadow = false })
	local function pane(at: CFrame)
		part(m, V(5.4, 4, 0.3), at, accent, M.Wood, { name = "Accent", shadow = false })
		part(m, V(2.8, 4.1, 0.4), at, GLASS, M.Glass, { shadow = false })
	end
	for _, x in { -0.55, 0.55 } do
		pane(cf * CFrame.new(x * half, plan.eave - 4, front - 0.1))
	end
	for _, side in { -1, 1 } do
		if not (plan.along and side == 1) then -- there the long side is the front
			pane(at * CFrame.new(side * (w - 0.1), plan.eave - 4, mid + long * 0.16) * CFrame.Angles(0, math.pi / 2, 0))
		end
	end
	part(m, V(2.6, 6, 2.6), at * CFrame.new(-w * 0.35, plan.eave + rise * 0.65 + 2, mid + long * 0.14), below, M.Plaster)
end

-- The boxes of a smaller thing.
function StandIns.thing(m: Model, at: CFrame, boxes: { any }, snow: number, paint: string?)
	for _, b in boxes do
		local color = b[3]
		if b[5] == "Accent" and paint then
			color = StandIns.PAINT[paint]
		elseif b[5] == "Petal" and snow > 0 then
			color = TWIGS
		end
		part(m, b[1], at * CFrame.new(b[2]), color, b[4], { name = b[5], collide = b[1].Magnitude > 9 })
	end
end

-- One of the things above, model and stand-in together. `like` names other boxes for a variant that
-- is built differently.
function StandIns.put(parent: Instance, kind: string, cf: CFrame, snow: number, variant: number?, scale: number?, like: string?): Model
	local size = scale or 1
	local m = Kit.model_of(parent, kind, cf, size, snow, variant)
	local boxes = {}
	for _, b in StandIns.THINGS[like or kind] do
		table.insert(boxes, { b[1] * size, b[2] * size, b[3], b[4], b[5] })
	end
	StandIns.thing(m, cf, boxes, snow)
	return m
end

-- A simple version of a tree from a few parts: a spire, or clouds of leaves on a trunk. A `fine`
-- spire wears three skirts, for the few that people walk past.
function StandIns.tree(m: Model, cf: CFrame, kind: string, variant: number, scale: number, snow: number, far: boolean?, fine: boolean?)
	local tree = StandIns.TREES[kind]
	local tall, crown, wide, girth = tree[variant][1] * scale, tree[variant][2] * scale, tree[variant][3] * scale, tree[variant][4] * scale
	local leaf = if tree.bare and snow > 0.35 then tree.bare else tree.color
	local white = leaf:Lerp(RIME, math.clamp(snow - 0.2, 0, 0.8))
	if tree.look == "bush" then
		part(m, V(wide * 1.4, tall * 0.7, wide * 1.1), cf * CFrame.Angles(0.1, 0, 0.12) * CFrame.new(0, tall * 0.2, 0), white, M.LeafyGrass)
		return
	end
	local spire = (tree[variant].look or tree.look) == "tiers"
	if spire and far then
		crown = -1 -- one that others hide is drawn green to the ground and needs no trunk
	else
		local stem = 5 + crown + (tall - crown) * (if spire then 0.2 else 0.6)
		part(m, V(girth * 1.7, stem, girth * 1.7), cf * CFrame.new(0, stem / 2 - 5, 0), if kind == "Birch" then PALE else BARK, M.Wood)
	end
	local high = tall - crown
	if spire and fine then
		for k = 0, 5 do
			local tier = k // 2
			local w, h = wide * (1.25 - 0.32 * tier), high * (0.5 - 0.03 * tier)
			local cone = cf * CFrame.new(0, crown + high * (0.27 * tier - 0.02) + h / 2, 0) * CFrame.Angles(0, tier * 0.7 + k % 2 * math.pi, 0)
			part(m, V(w, h, w), cone * CFrame.new(-w / 2, 0, w / 2), leaf:Lerp(white, 0.35 + 0.25 * tier), M.LeafyGrass, { shape = "Corner" })
		end
	elseif spire then
		-- Quarters of a pyramid with their points at the trunk. Two that face apart make a ragged
		-- spire from every side.
		for k = 0, 1 do
			local w, h = wide * (if leaf == tree.bare then 0.8 else 1.1) * (1 - 0.2 * k), high * (0.9 - 0.06 * k)
			part(m, V(w, h, w), cf * CFrame.Angles(0, k * 2.9, 0) * CFrame.new(-w / 2, crown + h / 2 + high * 0.16 * k, w / 2), if k == 1 then white else leaf:Lerp(white, 0.35), M.LeafyGrass, { shape = "Corner" })
		end
	else
		local r = math.min(wide * 1.45, high * 0.8)
		part(m, V(r, r, r), cf * CFrame.new(wide * 0.3, crown + high * 0.42, 0), leaf, M.LeafyGrass, { shape = "Ball" })
		if far then
			return
		end
		part(m, V(r, r, r) * 0.8, cf * CFrame.new(-wide * 0.4, crown + high * 0.68, wide * 0.2), leaf:Lerp(white, 0.5), M.LeafyGrass, { shape = "Ball" })
	end
end

return StandIns

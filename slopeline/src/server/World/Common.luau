--!nonstrict
-- What every part of a course is built with: where things stand, and what each theme looks like.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)

local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new

type Look = { [string]: any }

-- Whether a distance down the main road is in a zone of this kind.
local function inside(course: any, s: number, kind: string, margin: number?): boolean
	local m = margin or 0
	for _, z in course.zones do
		if z.kind == kind and s > z.s0 - m and s < z.s1 + m then
			return true
		end
	end
	return false
end

local function roofed(course: any, s: number, margin: number?): boolean
	return inside(course, s, "tunnel", margin) or inside(course, s, "gallery", margin)
end

-- The stands, hoardings and flags round the finish line reach this far.
local function finishing(course: any, s: number): boolean
	return s > course.finishS - 170 and s < course.finishS + 130
end

-- A point beside the road, facing along it and standing upright whatever the banking.
local function plumb(course: any, s: number, lat: number?): CFrame
	local at = Track.point(course.main, s, lat or 0, 0)
	return CFrame.lookAt(at.Position, at.Position + V(at.LookVector.X, 0, at.LookVector.Z).Unit)
end

-- The same, turned to look at the road.
local function facing(course: any, s: number, lat: number): CFrame
	return plumb(course, s, lat) * CFrame.Angles(0, if lat > 0 then math.pi / 2 else -math.pi / 2, 0)
end

-- How far a spot is from the edge of the nearest road.
local function clearance(course: any, at: Vector3): number
	local best = math.huge
	for _, path in course.paths do
		for i = path.i0, path.i1, 6 do
			local p = path.P[i]
			best = math.min(best, math.sqrt((p.X - at.X) ^ 2 + (p.Z - at.Z) ^ 2) - path.half[i])
		end
	end
	return best
end

-- Colours and materials of each theme.
local Looks: { [string]: Look } = {
	Alpine = {
		road = rgb(74, 78, 86), line = rgb(243, 241, 234), rail = rgb(168, 176, 186), post = rgb(96, 74, 54), postMaterial = M.Wood,
		stone = rgb(142, 146, 152), stoneMaterial = M.Rock, roofs = { rgb(120, 58, 44), rgb(70, 62, 60) }, walls = { rgb(196, 160, 118), rgb(232, 224, 208), rgb(160, 116, 80) }, wallMaterial = M.WoodPlanks,
		light = rgb(255, 214, 140), accent = rgb(92, 200, 242),
	},
	Coastal = {
		road = rgb(92, 90, 92), line = rgb(250, 244, 226), rail = rgb(246, 240, 228), post = rgb(246, 240, 228), postMaterial = M.Concrete,
		stone = rgb(214, 190, 150), stoneMaterial = M.Sandstone, roofs = { rgb(204, 98, 66), rgb(186, 84, 60) }, walls = { rgb(250, 244, 230), rgb(246, 214, 176), rgb(176, 214, 214) }, wallMaterial = M.Plaster,
		light = rgb(255, 228, 170), accent = rgb(255, 107, 74),
	},
	Neon = {
		road = rgb(58, 60, 76), line = rgb(120, 230, 255), rail = rgb(70, 74, 92), post = rgb(58, 60, 76), postMaterial = M.Metal,
		stone = rgb(70, 72, 88), stoneMaterial = M.Concrete, roofs = { rgb(48, 48, 62) }, walls = { rgb(56, 58, 78), rgb(72, 62, 92), rgb(44, 56, 76) }, wallMaterial = M.Concrete,
		light = rgb(255, 196, 120), accent = rgb(255, 72, 170),
	},
}

-- How people build here, for Kit.chalet.
local HOMES: { [string]: { any } } = {
	Alpine = {
		{ base = rgb(150, 147, 139), wall = rgb(112, 88, 70), trim = rgb(74, 58, 47), shutter = rgb(84, 99, 82) },
		{ base = rgb(208, 203, 191), wall = rgb(96, 72, 56), trim = rgb(66, 52, 43), shutter = rgb(118, 66, 58) },
		{ base = rgb(160, 154, 143), wall = rgb(128, 106, 84), trim = rgb(84, 68, 55), shutter = rgb(86, 104, 116) },
		{ base = rgb(200, 193, 177), wall = rgb(86, 66, 54), trim = rgb(122, 100, 78), shutter = rgb(136, 114, 72) },
	},
	Coastal = {
		{ base = rgb(236, 226, 206), wall = rgb(246, 238, 222), trim = rgb(128, 92, 62), shutter = rgb(46, 112, 128) },
		{ base = rgb(212, 186, 150), wall = rgb(238, 200, 160), trim = rgb(112, 80, 56), shutter = rgb(72, 118, 84) },
		{ base = rgb(228, 214, 196), wall = rgb(216, 146, 112), trim = rgb(236, 226, 206), shutter = rgb(54, 86, 122) },
	},
}
local SHOPS = { "Ski Hire", "Bakery", "Hotel Adler", "Wax Room", "Cocoa Bar", "Post", "Cheese Cellar", "Outfitter", "Clock Shop", "Tea Room" }
local QUAY = { "Gelato", "Surf Hire", "Fish Market", "Cafe Sol", "Bakery", "Net Loft", "Hotel Marina", "Bookshop" }

local function home(theme: string, rng: Random, shop: boolean?, plain: boolean?): any
	local o = table.clone(HOMES[theme][rng:NextInteger(1, #HOMES[theme])])
	local alpine = theme == "Alpine"
	o.baseMaterial = if alpine then M.Cobblestone else M.Plaster
	o.wallMaterial = if alpine then M.WoodPlanks else M.Plaster
	o.roof = if alpine then rgb(74, 62, 56) else rgb(188, 92, 62):Lerp(rgb(160, 74, 52), rng:NextNumber())
	o.roofMaterial = if alpine then M.RoofShingles else M.ClayRoofTiles
	o.light = Looks[theme].light
	o.pitch = if alpine then rng:NextNumber(0.55, 0.75) else rng:NextNumber(0.34, 0.44)
	o.snow = alpine
	o.plain = plain
	if shop then
		local names = if alpine then SHOPS else QUAY
		o.shop = names[rng:NextInteger(1, #names)]
	end
	return o
end

local SURFACES: { [string]: { any } } = {
	Asphalt = { nil, M.Asphalt },
	Wood = { rgb(166, 124, 82), M.WoodPlanks },
	Ice = { rgb(176, 220, 244), M.Ice },
	Metal = { rgb(92, 98, 116), M.DiamondPlate },
	Dirt = { rgb(128, 98, 70), M.Ground },
}

local function between(a: Vector3, b: Vector3, up: Vector3): CFrame
	return CFrame.lookAt((a + b) / 2, b, up)
end

return { Looks = Looks, SURFACES = SURFACES, between = between, clearance = clearance, facing = facing, finishing = finishing, home = home, inside = inside, plumb = plumb, roofed = roofed }

--!nonstrict
-- Turns course data into a place: road, barriers, gates, structures, scenery.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Kit)
local Noise = require(Shared.Noise)
local Terrain = require(script.Parent.Terrain)
local Land = require(Shared.Land)
local Road = require(Shared.Road)

local CourseWorld = {}

local part, sign = Kit.part, Kit.sign
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new
local DS = Track.DS
local onOtherPath, spans = Road.covered, Road.spans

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
		{ base = rgb(146, 142, 136), wall = rgb(142, 98, 62), trim = rgb(84, 56, 38), shutter = rgb(62, 98, 78) },
		{ base = rgb(224, 218, 204), wall = rgb(112, 76, 50), trim = rgb(66, 46, 34), shutter = rgb(156, 52, 44) },
		{ base = rgb(158, 150, 138), wall = rgb(176, 132, 88), trim = rgb(96, 66, 44), shutter = rgb(46, 78, 120) },
		{ base = rgb(210, 200, 180), wall = rgb(92, 66, 48), trim = rgb(168, 124, 78), shutter = rgb(186, 140, 58) },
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

CourseWorld.home = home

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

-- What stops you at the edge depends on where you are: boards at the finish, padded concrete
-- on the outside of a cliff bend, a kerb in a tunnel, a guardrail anywhere else.
local function barrier(bucket: Instance, course: any, look: Look, path: any, i: number, n: number, side: number, edge: CFrame, el: number)
	local theme = course.def.theme
	local s = (i - 1) * DS
	local main = path == course.main
	if main and finishing(course, s) and s > course.startS + 200 then
		local color = ({ Kit.Hi, Kit.Ink, look.accent, Kit.Chalk })[n % 4 + 1]
		local board = part(bucket, V(0.5, 3.8, el), edge * CFrame.new(side * 0.5, 1.9, 0), color, M.SmoothPlastic)
		if el > 9 then
			Kit.text(board, if side > 0 then Enum.NormalId.Left else Enum.NormalId.Right, Kit.Brands[n % #Kit.Brands + 1], if color == Kit.Ink then Kit.Hi else Kit.Ink, 0.62)
		end
		part(bucket, V(0.9, 0.4, el), edge * CFrame.new(side * 0.5, 4, 0), Kit.Chalk, M.SmoothPlastic, { shadow = false })
		return
	elseif main and inside(course, s, "tunnel") and theme ~= "Neon" then
		part(bucket, V(2.8, 1.4, el), edge * CFrame.new(side * 1.5, 0.1, 0), rgb(150, 150, 148), M.Concrete, { tag = "Wall" })
		part(bucket, V(0.3, 0.5, 1.4), edge * CFrame.new(side * 0.1, 0.5, 0), if side > 0 then Kit.Hi else rgb(255, 120, 60), M.Neon, { shadow = false })
		return
	elseif main and theme ~= "Neon" and inside(course, s, "switchback") and course.curvature[i] * side < -1 / 1000 then
		part(bucket, V(1.9, 1.3, el), edge * CFrame.new(side * 1, 0.55, 0), rgb(176, 178, 180), M.Concrete, { tag = "Wall" })
		part(bucket, V(1, 2.8, el), edge * CFrame.new(side * 1, 2.4, 0), rgb(186, 188, 190), M.Concrete, { tag = "Wall" })
		-- Air fence, red and white by turns.
		part(bucket, V(0.7, 2.3, el - 0.3), edge * CFrame.new(side * 0.25, 2.1, 0), if n % 2 == 0 then rgb(196, 44, 44) else Kit.Chalk, M.Fabric, { shadow = false })
		part(bucket, V(0.4, 0.5, 0.9), edge * CFrame.new(side * 0.9, 4, 0), Kit.Hi, M.Neon, { shadow = false })
		return
	end
	if theme == "Coastal" then
		part(bucket, V(1.2, 2.6, el), edge * CFrame.new(side * 0.5, 1.2, 0), look.rail, M.Concrete, { tag = "Wall" })
		part(bucket, V(1.7, 0.4, el), edge * CFrame.new(side * 0.5, 2.6, 0), look.accent, M.SmoothPlastic, { shadow = false })
	elseif theme == "Neon" then
		part(bucket, V(1, 2.2, el), edge * CFrame.new(side * 0.4, 1, 0), look.rail, M.Metal, { tag = "Wall" })
		part(bucket, V(0.4, 0.3, el), edge * CFrame.new(side * 0.4, 2.3, 0), if side == 1 then look.accent else look.line, M.Neon, { shadow = false })
	else
		-- A W-beam: two ribs with a groove between them.
		part(bucket, V(0.35, 1.2, el), edge * CFrame.new(side * 0.45, 2.3, 0), look.rail, M.Metal, { tag = "Wall" })
		part(bucket, V(0.2, 0.32, el), edge * CFrame.new(side * 0.2, 2.6, 0), look.rail:Lerp(Kit.Chalk, 0.2), M.Metal, { shadow = false })
		part(bucket, V(0.2, 0.32, el), edge * CFrame.new(side * 0.2, 2, 0), look.rail:Lerp(Kit.Ink, 0.15), M.Metal, { shadow = false })
		part(bucket, V(0.9, 4.4, 0.9), edge * CFrame.new(side * 1.1, 1, 0), look.post, look.postMaterial, { shadow = false })
		part(bucket, V(0.3, 0.4, 0.5), edge * CFrame.new(side * 0.15, 3.1, 0), Kit.Hi, M.Neon, { shadow = false })
		if math.noise(s / 60, side * 3.1, 2.2) > 0.05 and Land.snowy(course, edge.Y) then
			part(bucket, V(0.8, 0.4, el - 0.5), edge * CFrame.new(side * 0.55, 3, 0), Kit.Snow, M.Snow, { shadow = false })
		end
	end
end

-- The strip between tarmac and hillside, so the road sits on land instead of in a trench.
local function shoulder(bucket: Instance, course: any, path: any, i: number, side: number, edge: CFrame, el: number, bend: number)
	local s = (i - 1) * DS
	if course.def.theme == "Neon" or path ~= course.main or roofed(course, s) or inside(course, s, "bridge") or inside(course, s, "boardwalk") then
		return
	end
	local town = inside(course, s, "town")
	local alpine = Land.snowy(course, edge.Y)
	local wide = if town then 11 else 6
	local color = if town then rgb(150, 148, 146) elseif alpine then Kit.Snow elseif course.def.theme == "Alpine" then rgb(112, 104, 88) else rgb(166, 142, 106)
	part(bucket, V(wide, 5, el + bend * wide), edge * CFrame.new(side * (1 + wide / 2), if town then -2.4 else -3, 0), color, if town then M.Cobblestone elseif alpine then M.Snow else M.Ground, { shadow = false })
	if town then -- kerbstone
		part(bucket, V(0.7, 0.5, el), edge * CFrame.new(side * 2.4, 0.2, 0), rgb(120, 120, 122), M.Concrete, { shadow = false })
	end
end

local function buildRoad(course: any, look: Look, parent: Instance)
	local bucket: Model = nil :: any
	for _, path in course.paths do
		for n, span in spans(course, path) do
			-- Models of a few hundred studs stream in and out as units.
			if (n - 1) % 24 == 0 then
				bucket = Kit.model(parent, "Road")
			end
			local i, j = span[1], span[2]
			local a, b = path.P[i], path.P[j]
			local u = path.U[i]:Lerp(path.U[j], 0.5).Unit
			local mid = between(a, b, u)
			local len = (b - a).Magnitude
			local half = (path.half[i] + path.half[j]) / 2
			local bend = math.acos(math.clamp(path.T[i]:Dot(path.T[j]), -1, 1))
			local over = half * bend + 0.15
			local surf = SURFACES[course.surface[i]]
			-- The client swaps asphalt for a smooth, worn mesh close up, and hides these.
			local key = Road.key(course, path, n)
			local function swappable(p: BasePart)
				if course.surface[i] == "Asphalt" then
					p:SetAttribute("Span", key)
					p:AddTag("Road")
				end
			end
			if not Track.isGap(path, (i - 0.5) * DS) then
				-- The two paths overlap where they fork; sink the branch a hair so they never flicker.
				local sink = if path ~= course.main then 0.06 else 0
				swappable(part(bucket, V(half * 2, 4, len + over), mid * CFrame.new(0, -2 - sink, 0), surf[1] or look.road, surf[2], { collide = true, shadow = false }))
				if n % 2 == 0 and path == course.main then
					swappable(part(bucket, V(0.7, 0.1, math.min(len * 0.7, 14)), mid * CFrame.new(0, 0.03, 0), look.line, M.SmoothPlastic, { shadow = false }))
				end
			end
			for _, side in { -1, 1 } do
				local ea, eb = a + path.R[i] * (side * path.half[i]), b + path.R[j] * (side * path.half[j])
				if not (onOtherPath(course, path, i, ea, 0.5) or onOtherPath(course, path, j, eb, 0.5)) and not Track.isGap(path, (i - 0.5) * DS) then
					local edge = between(ea, eb, u)
					local el = (eb - ea).Magnitude + 0.2
					swappable(part(bucket, V(0.6, 0.1, el), edge * CFrame.new(-side * 1.6, 0.04, 0), look.line, M.SmoothPlastic, { shadow = false }))
					barrier(bucket, course, look, path, i, n, side, edge, el)
					shoulder(bucket, course, path, i, side, edge, el, bend)
				end
			end
		end
	end
end

local function buildRamps(course: any, look: Look, parent: Instance)
	for _, r in course.ramps do
		local model = Kit.model(parent, "Ramp")
		local steps = if r.kind == "roller" then 12 else 8
		for k = 0, steps - 1 do
			local s0, s1 = r.s0 + r.len * k / steps, r.s0 + r.len * (k + 1) / steps
			local function top(s: number): Vector3
				local u = math.clamp((s - r.s0) / r.len, 0, 1)
				local h = if r.kind == "roller" then r.height * math.sin(math.pi * u) ^ 2 else r.height * u ^ 1.5
				return Track.point(r.path, s, r.lat, h).Position
			end
			local a, b = top(s0), top(s1)
			local u = Track.point(r.path, (s0 + s1) / 2).UpVector
			local cf = between(a, b, u)
			local len = (b - a).Magnitude + 0.15
			local w = r.half * 2 - 1.5
			local deck = if r.kind == "roller" then (SURFACES[course.surface[Track.split(r.path, r.s0)]][1] or look.road) else rgb(186, 140, 92)
			part(model, V(w, 1.2, len), cf * CFrame.new(0, -0.58, 0), deck, if r.kind == "roller" then M.Asphalt else M.WoodPlanks, { collide = true })
			if r.kind ~= "roller" then
				local tall = math.max(r.height * ((k + 0.5) / steps) ^ 1.5, 0.3)
				for _, side in { -1, 1 } do
					part(model, V(0.5, tall, len), Track.point(r.path, (s0 + s1) / 2, r.lat + side * (w / 2 - 0.3), tall / 2 - 0.4), rgb(120, 84, 54), M.Wood)
				end
				if k % 2 == 1 then
					part(model, V(w * 0.5, 0.08, 1.4), cf * CFrame.new(0, 0.05, 0), Kit.Hi, M.SmoothPlastic, { shadow = false })
				end
			else
				if k == 2 or k == 9 then
					part(model, V(w, 0.08, 1.2), cf * CFrame.new(0, 0.06, 0), Kit.Hi, M.SmoothPlastic, { shadow = false })
				end
			end
		end
		if r.kind ~= "roller" then
			part(model, V(r.half * 2 - 1.5, 0.3, 0.7), Track.point(r.path, r.s0 + r.len, r.lat, r.height + 0.05), rgb(255, 107, 74), M.Neon, { shadow = false })
			for _, side in { -1, 1 } do
				local at = r.lat + side * (r.half + 1)
				if math.abs(at) < Track.halfAt(r.path, r.s0) - 0.5 then
					part(model, V(0.3, 7, 0.3), Track.point(r.path, r.s0 + r.len, at, 3.5), Kit.Chalk, M.Metal)
					part(model, V(2.6, 1.6, 0.1), Track.point(r.path, r.s0 + r.len, at + side * 1.4, 6.2), Kit.Hi, M.Fabric)
				end
			end
		end
	end
end

local function arch(course: any, look: Look, parent: Instance, s: number, text: string, color: Color3, ink: Color3, tall: number)
	local model = Kit.model(parent, "Gate")
	local half = Track.halfAt(course.main, s) + 3
	local base = Track.point(course.main, s)
	-- Gates stand plumb even where the road is banked.
	local flat = V(base.LookVector.X, 0, base.LookVector.Z).Unit
	local cf = CFrame.lookAt(base.Position, base.Position + flat)
	for _, side in { -1, 1 } do
		part(model, V(2.4, tall + 14, 2.4), cf * CFrame.new(side * half, tall / 2 - 7, 0), Kit.Ink, M.Metal)
		part(model, V(2.6, 1.6, 2.6), cf * CFrame.new(side * half, tall * 0.35, 0), color, M.Neon, { shadow = false })
	end
	part(model, V(half * 2 + 2.4, 5.6, 2), cf * CFrame.new(0, tall, 0), Kit.Ink, M.Metal)
	local plate = part(model, V(half * 1.5, 4.6, 0.2), cf * CFrame.new(0, tall, 1.1), color, M.SmoothPlastic, { shadow = false })
	Kit.text(plate, Enum.NormalId.Back, text, ink)
	return model, cf, half
end

local function checker(parent: Instance, course: any, s: number)
	local half = Track.halfAt(course.main, s)
	local cells = math.floor(half * 2 / 4)
	for a = 0, cells - 1 do
		for b = 0, 1 do
			local light = (a + b) % 2 == 0
			part(parent, V(half * 2 / cells, 0.1, 3), Track.point(course.main, s + b * 3, (a + 0.5) * half * 2 / cells - half, 0.05), if light then Kit.Chalk else Kit.Ink, M.SmoothPlastic, { shadow = false })
		end
	end
end

---------------------------------------------------------------- paint on the road

-- Block letters as strokes in a box 3 wide and 5 long: { left, bottom, width, length }.
local L, T, R2, C, B = { 0, 0, 0.7, 5 }, { 0, 4.3, 3, 0.7 }, { 2.3, 0, 0.7, 5 }, { 0, 2.15, 3, 0.7 }, { 0, 0, 3, 0.7 }
local LETTERS: { [string]: { { number } } } = {
	A = { L, T, R2, C }, F = { L, T, C }, H = { L, R2, C }, I = { { 1.15, 0, 0.7, 5 } }, L = { L, B },
	N = { L, R2, T }, O = { L, T, R2, B }, R = { L, T, C, { 2.3, 2.5, 0.7, 2.5 }, { 1.9, 0, 0.7, 2.2 } },
	S = { T, C, B, { 0, 2.5, 0.7, 2.2 }, { 2.3, 0.3, 0.7, 2.2 } }, T = { T, { 1.15, 0, 0.7, 5 } }, W = { L, R2, B, { 1.15, 0, 0.7, 3 } },
}

-- Is this stretch plain, open tarmac that can take paint?
local function paintable(course: any, s0: number, s1: number): boolean
	for s = s0, s1, DS do
		if course.surface[Track.split(course.main, s)] ~= "Asphalt" or Track.isGap(course.main, s) then
			return false
		end
	end
	for _, r in course.ramps do
		if r.path == course.main and s1 > r.s0 - 4 and s0 < r.s0 + r.len + 4 then
			return false
		end
	end
	return true
end

local function buildPaint(course: any, look: Look, parent: Instance)
	local model: Model = nil :: any
	local count = 0
	local white = look.line
	-- Flat on the road at (s, lat), turned by `turn`.
	local function strip(s: number, lat: number, w: number, len: number, color: Color3, turn: number?)
		if count % 90 == 0 then
			model = Kit.model(parent, "Paint")
		end
		count += 1
		part(model, V(w, 0.1, len), Track.point(course.main, s, lat, 0.05) * CFrame.Angles(0, turn or 0, 0), color, M.SmoothPlastic, { shadow = false })
	end
	local function word(text: string, s: number, lat: number, wide: number, long: number, color: Color3)
		local step = 3.9 * wide
		for k = 1, #text do
			local x0 = lat + (k - (#text + 1) / 2) * step - 1.5 * wide
			for _, b in LETTERS[string.sub(text, k, k)] do
				strip(s + (b[2] + b[4] / 2) * long, x0 + (b[1] + b[3] / 2) * wide, b[3] * wide, b[4] * long, color)
			end
		end
	end
	-- An arrow 13 studs long. `bend` leans its head left (-1) or right (1).
	local function arrow(s: number, lat: number, bend: number, color: Color3)
		strip(s, lat, 0.9, 8, color)
		if bend == 0 then
			for _, side in { -1, 1 } do
				strip(s + 4.4, lat + side * 1, 0.9, 3.8, color, side * 0.62)
			end
		else
			strip(s + 5, lat + bend * 1.3, 0.9, 3.8, color, -bend * 0.85)
			for _, way in { -1, 1 } do
				local a = 0.85 + way * 0.7
				strip(s + 6.25 - 1.3 * math.cos(a), lat + bend * (2.73 - 1.3 * math.sin(a)), 0.8, 3, color, -bend * a)
			end
		end
	end
	local main = course.main
	-- Bends: painted warnings on the way in, red and white kerbs on the inside.
	local s, calm = course.startS + 120, true
	while s < course.finishS - 60 do
		local k = course.curvature[Track.split(main, s)]
		local sharp = math.abs(k) > 1 / 640
		if sharp and calm then
			local way = if k > 0 then 1 else -1
			for _, back in { 130, 80 } do
				if paintable(course, s - back - 6, s - back + 10) then
					local half = Track.halfAt(main, s - back)
					arrow(s - back, -half * 0.45, way, white)
					arrow(s - back, half * 0.45, way, white)
				end
			end
			local tight = 0
			for ahead = 0, 200, 20 do
				tight = math.max(tight, math.abs(course.curvature[Track.split(main, math.min(s + ahead, course.length - 8))]))
			end
			if tight > 1 / 520 and paintable(course, s - 215, s - 185) then
				word("SLOW", s - 212, 0, 1.25, 4, white)
			end
		end
		if math.abs(k) > 1 / 560 and course.def.theme ~= "Neon" and paintable(course, s, s + 8) then
			local side = if k > 0 then 1 else -1
			strip(s + 4, side * (Track.halfAt(main, s + 4) - 0.6), 1.2, 8, if (s // 8) % 2 == 0 then rgb(196, 52, 46) else Kit.Chalk)
		end
		calm = not sharp
		s += 8
	end
	-- Straights: an arrow each way now and then, so there is always something to read speed from.
	for at = course.startS + 180, course.finishS - 200, 220 do
		if math.abs(course.curvature[Track.split(main, at)]) < 1 / 1400 and paintable(course, at - 6, at + 10) then
			local half = Track.halfAt(main, at)
			arrow(at, -half * 0.45, 0, white)
			arrow(at, half * 0.45, 0, white)
		end
	end
	-- Hazard chevrons in front of every ramp.
	for _, r in course.ramps do
		if r.path == main then
			for k = 1, 3 do
				local back = r.s0 - 8 - k * 9
				if paintable(course, back - 2, back + 4) then
					for _, side in { -1, 1 } do
						strip(back, r.lat + side * r.half * 0.38, 1.1, r.half * 0.95, Kit.Hi, side * 0.95)
					end
				end
			end
		end
	end
	-- Tar repairs, square-cut and darker.
	local rng = Random.new(#course.id * 13 + 1)
	local tiles = spans(course, main)
	local at = 140
	while at < course.finishS - 120 do
		local long, w = rng:NextNumber(5, 13), rng:NextNumber(2.4, 5)
		if course.def.theme ~= "Neon" and paintable(course, at - long, at + long) then
			local half = Track.halfAt(main, at)
			strip(at, rng:NextNumber(-0.7, 0.7) * half, w, long, look.road:Lerp(rgb(112, 112, 114), rng:NextNumber(0.1, 0.6)))
			local patch = model:GetChildren()[#model:GetChildren()] :: BasePart
			patch.Material = M.Asphalt
			-- The client's own road surface has its repairs drawn in, so these go when it comes.
			for n, span in tiles do
				if at >= (span[1] - 1) * DS and at < (span[2] - 1) * DS then
					patch:SetAttribute("Span", Road.key(course, main, n))
					patch:SetAttribute("Patch", true)
					patch:AddTag("Road")
				end
			end
		end
		at += rng:NextNumber(60, 190)
	end
	-- Start: the word, and four boxes behind the line. Finish: the word on the way in.
	word("START", course.startS + 22, 0, 1.3, 2.6, Kit.Chalk)
	for box = 0, 3 do
		local lat = (box - 1.5) * Track.halfAt(main, course.startS) * 0.42
		strip(course.startS + 3, lat, 5, 0.6, Kit.Chalk)
		for _, x in { -2.3, 2.3 } do
			strip(course.startS - 2, lat + x, 0.5, 9, Kit.Chalk)
		end
	end
	word("FINISH", course.finishS - 40, 0, 1.4, 4.4, Kit.Chalk)
	for _, side in { -1, 1 } do
		for k = 0, 7 do
			strip(course.finishS - 74 + k * 8, side * (Track.halfAt(main, course.finishS) - 1), 1.8, 8, if k % 2 == 0 then rgb(196, 52, 46) else Kit.Chalk)
		end
	end
	for _, c in course.checkpoints do
		if c ~= course.finishS then
			local half = Track.halfAt(main, c)
			strip(c - 3, 0, half * 2 - 3, 0.6, Kit.Chalk)
			strip(c + 3, 0, half * 2 - 3, 0.6, Kit.Chalk)
			for _, side in { -1, 1 } do -- teeth pointing the way
				for k = 0, 2 do
					strip(c - 9 - k * 5, side * (half - 3 - k * 0.2), 0.8, 4, look.accent, side * 0.6)
				end
			end
		end
	end
end

local function buildGates(course: any, look: Look, parent: Instance)
	local start = arch(course, look, parent, course.startS + 14, course.def.name, Kit.Hi, Kit.Ink, 22)
	checker(start, course, course.startS + 8)
	for k, s in course.checkpoints do
		if s == course.finishS then
			local gate = arch(course, look, parent, s, "Finish", Kit.Chalk, Kit.Ink, 24)
			checker(gate, course, s - 6)
			checker(gate, course, s)
		else
			local gate = arch(course, look, parent, s, `Checkpoint {k}`, look.accent, Kit.Ink, 19)
			local half = Track.halfAt(course.main, s)
			part(gate, V(half * 2, 0.1, 1.6), Track.point(course.main, s, 0, 0.05), look.accent, M.SmoothPlastic, { shadow = false })
		end
	end
end

-- Chevrons on the outside of corners, warnings before them, distances, names of side roads.
local function buildSigns(course: any, look: Look, parent: Instance)
	local model: Model = nil :: any
	local steel = rgb(120, 126, 134)
	-- A place for a sign beside the road, looking back at whoever is coming. Nil if taken.
	local function spot(s: number, side: number, out: number, up: number): CFrame?
		if roofed(course, s, 20) or finishing(course, s) then
			return nil
		end
		local at = Track.point(course.main, s, side * (Track.halfAt(course.main, s) + out), up).Position
		if onOtherPath(course, course.main, (Track.split(course.main, s)), at - V(0, up, 0), 9) then
			return nil
		end
		local back = Track.point(course.main, math.max(s - 50, 1)).Position
		return CFrame.lookAt(at, V(back.X, at.Y, back.Z))
	end
	-- A yellow diamond with an arrow, or a word, on it.
	local function warning(s: number, side: number, way: number?, text: string?)
		local cf = spot(s, side, 6.5, 8.6)
		if not cf then
			return
		end
		local tilt = CFrame.Angles(0, 0, math.pi / 4)
		part(model, V(5.4, 5.4, 0.3), cf * tilt, Kit.Ink, M.SmoothPlastic)
		local face = part(model, V(4.9, 4.9, 0.1), cf * CFrame.new(0, 0, -0.2) * tilt, rgb(248, 196, 36), M.SmoothPlastic, { shadow = false })
		part(model, V(0.5, 14, 0.5), cf * CFrame.new(0, -7, 0.4), steel, M.Metal)
		if way then -- the sign faces the rider, so left and right swap
			part(model, V(0.6, 2.4, 0.1), cf * CFrame.new(way * 0.7, -0.9, -0.3), Kit.Ink, M.SmoothPlastic, { shadow = false })
			part(model, V(0.6, 2.2, 0.1), cf * CFrame.new(-way * 0.05, 0.9, -0.3) * CFrame.Angles(0, 0, way * 0.75), Kit.Ink, M.SmoothPlastic, { shadow = false })
			part(model, V(1.5, 0.6, 0.1), cf * CFrame.new(-way * 0.5, 1.75, -0.31), Kit.Ink, M.SmoothPlastic, { shadow = false })
			part(model, V(0.6, 1.5, 0.1), cf * CFrame.new(-way * 0.95, 1.3, -0.31), Kit.Ink, M.SmoothPlastic, { shadow = false })
		else
			local plate = part(model, V(4.6, 1.8, 0.1), cf * CFrame.new(0, 0, -0.26), rgb(248, 196, 36), M.SmoothPlastic, { shadow = false })
			Kit.text(plate, Enum.NormalId.Front, text or "", Kit.Ink, 0.9)
		end
		if course.def.theme == "Alpine" then
			part(model, V(2.4, 0.5, 0.7), cf * CFrame.new(0, 3.7, 0), Kit.Snow, M.Snow, { shadow = false })
		end
		return face
	end
	local s, straight = 200, true
	local n = 0
	while s < course.finishS - 80 do
		if n % 12 == 0 then
			model = Kit.model(parent, "Signs")
		end
		n += 1
		local k = course.curvature[(Track.split(course.main, s))]
		if math.abs(k) > 1 / 620 then
			local side = if k > 0 then -1 else 1 -- outside of the bend
			if straight then
				warning(s - 120, side, if k > 0 then 1 else -1)
			end
			straight = false
			local cf = spot(s, side, 4.4, 5.6)
			if cf then
				local wide = if inside(course, s, "switchback") then 2 else 1
				for c = 1, wide do
					local at = cf * CFrame.new((c - (wide + 1) / 2) * 5.2, 0, 0)
					part(model, V(5, 5, 0.3), at, Kit.Ink, M.SmoothPlastic)
					part(model, V(4.7, 4.7, 0.1), at * CFrame.new(0, 0, -0.17), Kit.Hi, M.SmoothPlastic, { shadow = false })
					local dir = if k > 0 then -1 else 1 -- sign faces the rider, so mirror
					for _, half in { -1, 1 } do
						part(model, V(3.1, 1, 0.12), at * CFrame.new(dir * 0.2, half * 0.95, -0.26) * CFrame.Angles(0, 0, dir * half * math.rad(-42)), Kit.Ink, M.SmoothPlastic, { shadow = false })
					end
					part(model, V(0.6, 12, 0.6), at * CFrame.new(0, -8, 0.4), steel, M.Metal)
				end
			end
			s += if inside(course, s, "switchback") then 48 else 64
		else
			straight = true
			s += 24
		end
	end
	model = Kit.model(parent, "Signs")
	for _, branch in course.branches do
		local bs = (branch.i0 - 1) * DS
		local side = if branch.P[branch.i0 + 40] and (branch.P[branch.i0 + 40] - course.main.P[branch.i0 + 40]):Dot(course.main.R[branch.i0 + 40]) > 0 then 1 else -1
		local at = Track.point(course.main, bs - 40, side * (Track.halfAt(course.main, bs - 40) + 7), 8)
		local back = Track.point(course.main, bs - 200).Position
		local cf = CFrame.lookAt(at.Position, V(back.X, at.Position.Y, back.Z))
		sign(model, cf, 13, 5, branch.name, rgb(255, 107, 74), Kit.Ink, 14)
		for k = -1, 1 do -- chevrons under the name, pointing down the side road
			for _, half in { -1, 1 } do
				part(model, V(2, 0.6, 0.12), cf * CFrame.new(k * 2.4, -3.8 + half * 0.6, -0.1) * CFrame.Angles(0, 0, -side * half * math.rad(-42)), Kit.Hi, M.Neon, { shadow = false })
			end
		end
	end
	for m = 1, math.floor(course.finishS / 1000) do
		local cf = spot(m * 1000, -1, 5, 4)
		if cf then
			sign(model, cf, 5, 3, `{m} km`, Kit.Chalk, Kit.Ink, 8)
		end
	end
	for _, left in { 1000, 500, 250 } do
		for _, side in { -1, 1 } do
			local cf = spot(course.finishS - left, side, 5.4, 6)
			if cf then
				sign(model, cf, 7, 3.4, `Finish {left} m`, Kit.Ink, Kit.Hi, 10)
			end
		end
	end
	-- What is coming: ice, a tunnel, a long view, steep ground.
	local was = "Asphalt"
	for i = 40, course.n - 20 do
		local now = course.surface[i]
		if now ~= was and now == "Ice" then
			warning(i * DS - 90, 1, nil, "ICE")
		end
		was = now
	end
	for _, z in course.zones do
		if (z.kind == "tunnel" or z.kind == "gallery") and z.s0 > 260 then
			local cf = spot(z.s0 - 100, 1, 8, 8)
			if cf then
				sign(model, cf, 11, 4.6, `{if z.kind == "tunnel" then "Tunnel" else "Gallery"} {math.floor((z.s1 - z.s0) / 10) * 10} m`, rgb(34, 82, 148), Kit.Chalk, 12)
			end
		elseif z.kind == "vista" then
			local cf = spot(z.s0 + 40, -1, 7, 6)
			if cf then
				sign(model, cf, 9, 3.4, "Viewpoint", rgb(110, 74, 44), Kit.Chalk, 10)
			end
		elseif z.kind == "switchback" then
			warning(z.s0 - 60, -1, nil, "STEEP")
		end
	end
end

-- Cut stone round the mouth of a tunnel, and the wall that holds the hill back.
local function portal(model: Instance, course: any, look: Look, s: number, way: number, zone: any)
	local neon = course.def.theme == "Neon"
	local cf = plumb(course, s) * CFrame.Angles(0, if way > 0 then 0 else math.pi, 0) -- -Z goes in
	local half = Track.halfAt(course.main, s) + 2.6
	local stone = if neon then rgb(44, 46, 62) else rgb(168, 164, 158)
	local material = if neon then M.Metal else M.Concrete
	local wide = if neon then 14 else 40
	for _, side in { -1, 1 } do
		-- Wings step down away from the mouth.
		for k = 0, if neon then 0 else 2 do
			local w = wide / (if neon then 1 else 3)
			local tall = 50 - k * 9
			part(model, V(w + 0.2, tall + 14, 5 - k * 0.6), cf * CFrame.new(side * (half + 2.6 + w * (k + 0.5)), tall / 2 - 7, 1.4), stone:Lerp(Kit.Ink, k * 0.05), material, { query = true, tag = "Wall" })
			if not neon then
				part(model, V(w + 1, 1.2, 6), cf * CFrame.new(side * (half + 2.6 + w * (k + 0.5)), tall + 0.6, 1.4), if course.def.theme == "Alpine" then Kit.Snow else stone, if course.def.theme == "Alpine" then M.Snow else M.Concrete, { shadow = false })
			end
		end
		part(model, V(3, 28, 7), cf * CFrame.new(side * (half + 1.6), 12, 1.8), stone:Lerp(Kit.Chalk, 0.2), material)
		-- Striped posts either side of the opening.
		for k = 0, 5 do
			part(model, V(0.6, 2, 0.3), cf * CFrame.new(side * (half + 0.9), 1.6 + k * 2, 5.4), if k % 2 == 0 then rgb(248, 196, 36) else Kit.Ink, M.SmoothPlastic, { shadow = false })
		end
		part(model, V(1.2, 0.5, 2.4), cf * CFrame.new(side * (half - 2), 26.6, 5.6), look.light, M.Neon, { shadow = false, tag = "Lamp" })
	end
	part(model, V(half * 2 + 5.4, 25, 5), cf * CFrame.new(0, 38, 1.4), stone, material, { query = true, tag = "Wall" })
	-- Ring of cut stones across the top.
	for k = -4, 4 do
		part(model, V((half * 2 + 6) / 9 - 0.3, 4.4 + (4 - math.abs(k)) * 0.45, 7), cf * CFrame.new(k * (half * 2 + 6) / 9, 28.2 + (4 - math.abs(k)) * 0.22, 1.9), stone:Lerp(Kit.Chalk, if k % 2 == 0 then 0.28 else 0.12), material, { shadow = false })
	end
	if not neon then
		part(model, V(half * 2 + 6, 1.4, 6.4), cf * CFrame.new(0, 51, 1.4), if course.def.theme == "Alpine" then Kit.Snow else stone, if course.def.theme == "Alpine" then M.Snow else M.Concrete, { shadow = false })
	end
	local plate = part(model, V(26, 4.4, 0.4), cf * CFrame.new(0, 36, 4.4), if neon then Kit.Ink else rgb(34, 82, 148), M.SmoothPlastic, { shadow = false })
	Kit.text(plate, Enum.NormalId.Back, zone.name or (if course.def.theme == "Alpine" then "Kettle Tunnel" elseif neon then "Undercity" else "Lantern Rock"), Kit.Chalk, 0.8)
end

local function tunnel(course: any, look: Look, parent: Instance, zone: any)
	local neon = course.def.theme == "Neon"
	local model: Model = nil :: any
	local count = math.max(math.round((zone.s1 - zone.s0) / 24), 1)
	local step = (zone.s1 - zone.s0) / count
	local lining = if neon then look.stone else rgb(142, 140, 136)
	for k = 0, count - 1 do
		if k % 8 == 0 then
			model = Kit.model(parent, "Gallery")
		end
		local s = zone.s0 + (k + 0.5) * step
		local half = Track.halfAt(course.main, s) + 2.6
		local cf = Track.point(course.main, s)
		local i = Track.split(course.main, s)
		if onOtherPath(course, course.main, i, (cf * CFrame.new(half, 0, 0)).Position, 4) or onOtherPath(course, course.main, i, (cf * CFrame.new(-half, 0, 0)).Position, 4) then
			continue
		end
		local long = step + math.abs(course.curvature[i]) * step * half + 0.4
		part(model, V(half * 2 + 6, 2.4, long), cf * CFrame.new(0, 27, 0), lining:Lerp(Kit.Ink, 0.25), M.Concrete, { query = true, tag = "Wall" })
		for _, side in { -1, 1 } do
			part(model, V(2.4, 32, long), cf * CFrame.new(side * (half + 1.4), 11, 0), lining, M.Concrete, { query = true, tag = "Wall" })
			-- The corner between wall and roof is cut off, as bored tunnels have it.
			part(model, V(1.2, 8.6, long), cf * CFrame.new(side * (half - 2.4), 23.2, 0) * CFrame.Angles(0, 0, side * math.rad(48)), lining:Lerp(Kit.Ink, 0.12), M.Concrete, { shadow = false })
			-- Pale tiles to the height of a door, so the lights have something to shine on.
			part(model, V(0.3, 7, long), cf * CFrame.new(side * (half + 0.1), 4.6, 0), if neon then rgb(60, 66, 92) else rgb(206, 204, 194), if neon then M.Metal else M.CeramicTiles, { shadow = false })
			part(model, V(0.35, 0.7, long), cf * CFrame.new(side * (half + 0.05), 8.4, 0), if neon then (if side < 0 then look.line else look.accent) else rgb(214, 126, 40), if neon then M.Neon else M.SmoothPlastic, { shadow = false })
			part(model, V(1.4, 0.5, step * 0.6), cf * CFrame.new(side * (half - 5.6), 25.5, 0), if neon then (if side < 0 then look.line else look.accent) else rgb(255, 224, 170), M.Neon, { shadow = false, tag = "Lamp" })
			-- Cable tray
			part(model, V(1.2, 0.5, long), cf * CFrame.new(side * (half - 0.7), 17.5, 0), rgb(86, 90, 96), M.Metal, { shadow = false })
		end
		part(model, V(0.8, 32, 0.6), cf * CFrame.new(-half + 0.1, 11, -step / 2), lining:Lerp(Kit.Ink, 0.4), M.Concrete, { shadow = false })
		part(model, V(0.8, 32, 0.6), cf * CFrame.new(half - 0.1, 11, -step / 2), lining:Lerp(Kit.Ink, 0.4), M.Concrete, { shadow = false })
		if k % 5 == 2 then
			-- A pair of fans under the roof.
			for _, x in { -4, 4 } do
				part(model, V(9, 4, 4), cf * CFrame.new(x, 22.6, 0) * CFrame.Angles(0, math.pi / 2, 0), rgb(150, 156, 162), M.Metal, { shape = "Cylinder" })
				part(model, V(9.2, 3.2, 3.2), cf * CFrame.new(x, 22.6, 0) * CFrame.Angles(0, math.pi / 2, 0), Kit.Ink, M.Metal, { shape = "Cylinder", shadow = false })
			end
		elseif k % 5 == 4 then
			local side = if k % 2 == 0 then 1 else -1
			local at = cf * CFrame.new(side * (half - 0.2), 0, 0) * CFrame.Angles(0, side * math.pi / 2, 0)
			part(model, V(6, 9, 0.6), at * CFrame.new(0, 4.4, 0), rgb(36, 120, 78), M.Metal, { shadow = false })
			local plate = part(model, V(5, 2, 0.4), at * CFrame.new(0, 10.8, 0.3), rgb(40, 168, 96), M.Neon, { shadow = false })
			Kit.text(plate, Enum.NormalId.Back, "EXIT", Kit.Chalk, 0.8)
		end
	end
	model = Kit.model(parent, "Gallery")
	portal(model, course, look, zone.s0, 1, zone)
	portal(model, course, look, zone.s1, -1, zone)
end

local function buildZones(course: any, look: Look, parent: Instance)
	for _, zone in course.zones do
		local kind = zone.kind
		if kind == "tunnel" then
			tunnel(course, look, parent, zone)
		elseif kind == "gallery" then
			local model = Kit.model(parent, "Gallery")
			local s = zone.s0 + 40
			local step = 24
			while s < zone.s1 - 40 do
				local half = Track.halfAt(course.main, s) + 2.6
				local cf = Track.point(course.main, s)
				local i = Track.split(course.main, s)
				if not (onOtherPath(course, course.main, i, (cf * CFrame.new(half, 0, 0)).Position, 4) or onOtherPath(course, course.main, i, (cf * CFrame.new(-half, 0, 0)).Position, 4)) then
					local bend = math.abs(course.curvature[i]) * step * half + 0.4
					local wall = -zone.side
					part(model, V(half * 2 + 6, 2.4, step + bend), cf * CFrame.new(0, 27, 0), look.stone, M.Concrete, { query = true, tag = "Wall" })
					part(model, V(2.4, 32, step + bend), cf * CFrame.new(wall * (half + 1.4), 11, 0), look.stone, M.Concrete, { query = true, tag = "Wall" })
					part(model, V(3, 44, 3), cf * CFrame.new(-wall * (half + 1.4), 5, 0), look.stone, M.Concrete)
					part(model, V(1.4, 0.4, 8), cf * CFrame.new(0, 25.6, 0), look.light, M.Neon, { shadow = false, tag = "Lamp" })
					if course.def.theme == "Alpine" then -- what slid off the mountain lies on the roof
						part(model, V(half * 2 + 5, 2.2, step + bend), cf * CFrame.new(wall * 0.6, 29, 0) * CFrame.Angles(0, 0, wall * 0.05), Kit.Snow, M.Snow, { shadow = false })
					end
				end
				s += step
			end
		elseif kind == "bridge" then
			local model = Kit.model(parent, "Bridge")
			local count = math.max(math.floor((zone.s1 - zone.s0) / 240), 2)
			local tops: { { Vector3 } } = {}
			for k = 0, count - 1 do
				local s = zone.s0 + (zone.s1 - zone.s0) * (k + 0.5) / count
				local half = Track.halfAt(course.main, s) + 4
				local base = Track.point(course.main, s)
				local flat = V(base.LookVector.X, 0, base.LookVector.Z).Unit
				local cf = CFrame.lookAt(base.Position, base.Position + flat)
				local pair = {}
				for _, side in { -1, 1 } do
					part(model, V(5, 250, 5), cf * CFrame.new(side * half, -65, 0), look.stone, M.Concrete)
					part(model, V(5.6, 1.4, 5.6), cf * CFrame.new(side * half, 60, 0), look.accent, M.Neon, { shadow = false })
					table.insert(pair, (cf * CFrame.new(side * half, 56, 0)).Position)
				end
				part(model, V(half * 2, 4, 4), cf * CFrame.new(0, 42, 0), look.stone, M.Concrete)
				part(model, V(half * 2 + 4, 4, 6), cf * CFrame.new(0, -6.4, 0), look.stone, M.Concrete)
				tops[k] = pair
				-- Fan of stays from each tower to the deck.
				for _, side in { -1, 1 } do
					for c = 1, 3 do
						for _, way in { -1, 1 } do
							local ds = s + way * c * 36
							local deck = Track.point(course.main, ds, side * (Track.halfAt(course.main, ds) + 1.4), 1).Position
							local top = pair[if side == -1 then 1 else 2] - V(0, c * 5, 0)
							part(model, V(0.35, 0.35, (deck - top).Magnitude), between(top, deck, Vector3.yAxis), look.rail, M.Metal, { shadow = false })
						end
					end
				end
			end
		elseif kind == "boardwalk" then
			local model = Kit.model(parent, "Boardwalk")
			local s = zone.s0 + 20
			local n = 0
			while s < zone.s1 - 20 do
				n += 1
				local half = Track.halfAt(course.main, s)
				for _, side in { -1, 1 } do
					local post = Track.point(course.main, s, side * (half + 1.6), 0)
					part(model, V(1.4, 46, 1.4), post * CFrame.new(0, -14, 0), rgb(140, 104, 72), M.Wood)
					part(model, V(1.2, 1.2, 1.2), post * CFrame.new(0, 9.4, 0), look.light, M.Neon, { shape = "Ball", shadow = false })
				end
				if n % 3 == 0 then
					-- Bunting across the road.
					local a, b = Track.point(course.main, s, -(half + 1.6), 17).Position, Track.point(course.main, s, half + 1.6, 17).Position
					for _, side in { -1, 1 } do
						part(model, V(0.7, 12, 0.7), Track.point(course.main, s, side * (half + 1.6), 12), rgb(140, 104, 72), M.Wood)
					end
					for f = 1, 9 do
						local p = a:Lerp(b, f / 10) - V(0, 2.4 * math.sin(math.pi * f / 10), 0)
						part(model, V(2.4, 2.2, 0.1), between(p, p + (b - a), Vector3.yAxis) * CFrame.Angles(0, math.pi / 2, 0), ({ Kit.Hi, look.accent, Kit.Chalk })[f % 3 + 1], M.Fabric, { shadow = false })
					end
				end
				s += 40
			end
		end
	end
end

local function buildSupports(course: any, look: Look, parent: Instance, ground: any)
	-- Anything that hangs in the air gets a leg, so nothing floats.
	local model = Kit.model(parent, "Supports")
	for _, path in course.paths do
		for i = path.i0 + 6, path.i1 - 6, 12 do
			local p = path.P[i]
			local floor = if ground then ground(p.X, p.Z) else p.Y - 220
			local clear = p.Y - 4 - floor
			if clear > 9 and not Track.isGap(path, (i - 1) * DS) then
				local u = path.U[i]
				local cf = CFrame.lookAt(p, p + V(path.T[i].X, 0, path.T[i].Z))
				part(model, V(path.half[i] * 1.5, 2.6, 4), between(p - u * 5, p - u * 5 + path.T[i], u), look.stone, M.Concrete)
				part(model, V(math.min(path.half[i] * 0.5, 9), clear + 8, 4.4), cf * CFrame.new(0, -6 - (clear + 8) / 2 + 2, 0), look.stone, M.Concrete)
			end
		end
	end
end

local function terrace(course: any, model: Instance, s0: number, s1: number, side: number, wide: number)
	for s = s0, s1, 20 do
		part(model, V(wide, 3, 21), plumb(course, s, side * (Track.halfAt(course.main, s) + 1.4 + wide / 2)) * CFrame.new(0, -1.4, 0), rgb(150, 150, 150), M.Pavement, { shadow = false })
	end
end

-- People on their feet behind the boards, a row or two deep.
local function spectators(course: any, parent: Instance, s0: number, s1: number, count: number, rng: Random)
	local model = Kit.model(parent, "Crowd")
	for k = 1, count do
		local side = if k % 2 == 0 then -1 else 1
		local s = s0 + (s1 - s0) * (k + rng:NextNumber(-0.4, 0.4)) / count
		local back = if rng:NextNumber() < 0.65 then rng:NextNumber(3.4, 4.6) else rng:NextNumber(6, 7.6)
		local lat = side * (Track.halfAt(course.main, s) + back)
		Kit.fan(model, facing(course, s, lat) * CFrame.new(0, 0.1, 0), rng)
	end
	for _, side in { -1, 1 } do
		terrace(course, model, s0 - 10, s1 + 10, side, 16)
	end
end

-- Little flags on a string from a to b.
local function bunting(model: Instance, a: Vector3, b: Vector3, colors: { Color3 })
	local n = math.floor((b - a).Magnitude / 4)
	Kit.wire(model, a, b, 2.6, 6, 0.16, Kit.Ink)
	local way = V(b.X - a.X, 0, b.Z - a.Z).Unit
	for f = 1, n - 1 do
		local t = f / n
		local p = a:Lerp(b, t) - V(0, 2.6 * 4 * t * (1 - t) + 1.1, 0)
		part(model, V(1.9, 2, 0.1), CFrame.lookAt(p, p + way:Cross(Vector3.yAxis)) * CFrame.Angles(0, 0, math.pi / 4), colors[f % #colors + 1], M.Fabric, { shadow = false })
	end
end

local function feather(model: Instance, cf: CFrame, color: Color3)
	part(model, V(0.25, 15, 0.25), cf * CFrame.new(0, 7, 0), Kit.Chalk, M.Metal, { shadow = false })
	part(model, V(0.12, 10.5, 3.2), cf * CFrame.new(0, 9, 1.7) * CFrame.Angles(math.rad(-6), 0, 0), color, M.Fabric)
	part(model, V(0.14, 1.6, 3.2), cf * CFrame.new(0, 6, 1.4) * CFrame.Angles(math.rad(-6), 0, 0), Kit.Chalk, M.Fabric, { shadow = false })
end

-- A lattice beam or leg from a to b.
local function truss(model: Instance, a: Vector3, b: Vector3, up: Vector3, wide: number, color: Color3)
	local cf = between(a, b, up)
	local long = (b - a).Magnitude
	for _, x in { -1, 1 } do
		for _, y in { -1, 1 } do
			part(model, V(0.45, 0.45, long), cf * CFrame.new(x * wide / 2, y * wide / 2, 0), color, M.Metal, { shadow = x == y })
		end
	end
	local n = math.max(math.floor(long / (wide * 1.6)), 1)
	local bay = long / n
	for k = 0, n - 1 do
		local tilt = math.atan2(wide, bay) * (if k % 2 == 0 then 1 else -1)
		for _, x in { -1, 1 } do
			part(model, V(0.2, 0.2, bay / math.cos(tilt)), cf * CFrame.new(x * wide / 2, 0, -long / 2 + (k + 0.5) * bay) * CFrame.Angles(tilt, 0, 0), color, M.Metal, { shadow = false })
		end
	end
end
CourseWorld.truss = truss

local function arena(course: any, look: Look, parent: Instance, rng: Random)
	local theme = course.def.theme
	local f = course.finishS
	local snow = theme == "Alpine"
	local model = Kit.model(parent, "Finish")
	local colors = { Kit.Hi, look.accent, Kit.Chalk }
	-- The big arch, over the plain gate.
	local cf = plumb(course, f + 5)
	local reach = Track.halfAt(course.main, f) + 6.5
	local steel = rgb(206, 210, 216)
	local corners = {}
	for _, side in { -1, 1 } do
		local foot, knee = (cf * CFrame.new(side * reach, -8, 0)).Position, (cf * CFrame.new(side * reach, 30, 0)).Position
		truss(model, foot, knee, cf.LookVector, 3.4, steel)
		local shoulder = (cf * CFrame.new(side * (reach - 9), 40, 0)).Position
		truss(model, knee, shoulder, cf.LookVector, 3.4, steel)
		table.insert(corners, shoulder)
		part(model, V(6.4, 2.4, 6.4), cf * CFrame.new(side * reach, 0.6, 0), Kit.Ink, M.Concrete)
		part(model, V(0.3, 26, 3), cf * CFrame.new(side * (reach + 2), 16, 0), if side < 0 then look.accent else Kit.Hi, M.Fabric, { shadow = false })
		for k = 0, 3 do
			part(model, V(1.4, 1, 1.4), cf * CFrame.new(side * (reach - 2.4 * k - 0.6), 32.4 + k * 2.6, 2.6), look.light, M.Neon, { shadow = false, tag = if k % 2 == 0 then "Lamp" else nil })
		end
	end
	truss(model, corners[1], corners[2], Vector3.yAxis, 3.4, steel)
	part(model, V(reach * 1.36, 8.4, 1.2), cf * CFrame.new(0, 36, 2.6), Kit.Ink, M.Metal)
	local board = part(model, V(reach * 1.32, 7.6, 0.2), cf * CFrame.new(0, 36, 3.3), Kit.Ink, M.SmoothPlastic, { shadow = false })
	Kit.text(board, Enum.NormalId.Back, "FINISH", Kit.Hi, 0.86)
	for _, y in { 31.4, 40.6 } do
		part(model, V(reach * 1.4, 0.5, 0.5), cf * CFrame.new(0, y, 3.4), if y > 36 then look.accent else Kit.Hi, M.Neon, { shadow = false })
	end
	for k = -3, 3 do
		feather(model, cf * CFrame.new(k * reach / 5, 42, 0) * CFrame.Angles(0, math.pi / 2, 0), colors[(k + 3) % 3 + 1])
	end
	-- Stands down both sides, standing room in front of them.
	for _, side in { -1, 1 } do
		terrace(course, model, f - 150, f + 110, side, 13)
		for k, at in { -46, 20 } do
			local stand = Kit.model(parent, "Stand")
			local s = f + at
			local front = facing(course, s, side * (Track.halfAt(course.main, s) + 12.5))
			Kit.stand(stand, front, 60, 5, if (k + side) % 2 == 0 then look.accent else rgb(48, 74, 122), rng, snow)
			if theme == "Neon" then -- nothing under it but air
				for _, x in { -22, 22 } do
					part(stand, V(5, 200, 5), front * CFrame.new(x, -112, 10), look.stone, M.Concrete, { shadow = false })
				end
			end
		end
		for k = 0, 11 do
			local s = f - 156 + k * 22
			feather(model, plumb(course, s, side * (Track.halfAt(course.main, s) + 9.4)), colors[k % 3 + 1])
		end
		for _, at in { -84, 60 } do
			Kit.floodlight(model, facing(course, f + at, side * (Track.halfAt(course.main, f + at) + 16)), 40, rgb(255, 246, 226))
		end
	end
	for k, at in { -132, -104, 78 } do
		local s = f + at
		local half = Track.halfAt(course.main, s) + 2
		for _, side in { -1, 1 } do
			part(model, V(0.6, 32, 0.6), plumb(course, s, side * half) * CFrame.new(0, 10, 0), Kit.Chalk, M.Metal, { shadow = false })
		end
		bunting(model, (plumb(course, s, -half) * CFrame.new(0, 25.4, 0)).Position, (plumb(course, s, half) * CFrame.new(0, 25.4, 0)).Position, if k == 2 then { rgb(196, 52, 46), Kit.Chalk } else colors)
	end
	-- Past the line: the podium in front of its wall of names, and a big screen across from it.
	local s = f + 98
	local p = facing(course, s, Track.halfAt(course.main, s) + 8)
	for k, b in { { 0, 3.4 }, { -5, 2.4 }, { 5, 1.7 } } do
		part(model, V(4.8, b[2], 4.4), p * CFrame.new(b[1], b[2] / 2, 0), Kit.Chalk, M.SmoothPlastic)
		local face = part(model, V(3.6, math.min(b[2], 2) * 0.8, 0.1), p * CFrame.new(b[1], b[2] * 0.5, -2.24), Kit.Chalk, M.SmoothPlastic, { shadow = false })
		Kit.text(face, Enum.NormalId.Front, tostring(k), Kit.Ink, 0.95)
	end
	part(model, V(24, 13, 0.8), p * CFrame.new(0, 6.5, 4.6), Kit.Ink, M.SmoothPlastic)
	for row = 0, 2 do
		for c = -1, 1 do
			local plate = part(model, V(6.8, 2.6, 0.1), p * CFrame.new(c * 7.4, 4.6 + row * 3, 4.14), if (row + c) % 2 == 0 then rgb(36, 40, 46) else Kit.Hi, M.SmoothPlastic, { shadow = false })
			Kit.text(plate, Enum.NormalId.Front, Kit.Brands[(row * 3 + c + 1) % #Kit.Brands + 1], if (row + c) % 2 == 0 then Kit.Chalk else Kit.Ink, 0.62)
		end
	end
	local v = facing(course, s, -(Track.halfAt(course.main, s) + 10))
	for _, x in { -11, 11 } do
		part(model, V(1.2, 30, 1.2), v * CFrame.new(x, 6, 0.8), steel, M.Metal)
	end
	part(model, V(27, 15, 1), v * CFrame.new(0, 14, 0), Kit.Ink, M.Metal)
	local screen = part(model, V(25.6, 13.6, 0.2), v * CFrame.new(0, 14, -0.6), rgb(18, 30, 44), M.SmoothPlastic, { shadow = false })
	Kit.text(screen, Enum.NormalId.Front, course.def.name, Kit.Hi, 0.5)
	for k = 0, 4 do
		part(model, V(4.4, 0.5, 0.2), v * CFrame.new((k - 2) * 5, 8.6, -0.7), colors[k % 3 + 1], M.Neon, { shadow = false })
	end
end

-- Where everybody waits: a timber shelter each side, flags, and a clock over the ramp.
local function startArea(course: any, look: Look, parent: Instance, rng: Random)
	local model = Kit.model(parent, "Start")
	local s = course.startS
	for k = 0, 6 do
		for _, side in { -1, 1 } do
			local at = s - 24 + k * 16
			feather(model, plumb(course, at, side * (Track.halfAt(course.main, at) + 8.6)), ({ Kit.Hi, look.accent, Kit.Chalk })[k % 3 + 1])
		end
	end
	local half = Track.halfAt(course.main, s + 40) + 2
	bunting(model, (plumb(course, s + 40, -half) * CFrame.new(0, 21, 0)).Position, (plumb(course, s + 40, half) * CFrame.new(0, 21, 0)).Position, { Kit.Hi, look.accent, Kit.Chalk })
	for _, side in { -1, 1 } do
		part(model, V(0.6, 30, 0.6), plumb(course, s + 40, side * half) * CFrame.new(0, 7, 0), Kit.Chalk, M.Metal, { shadow = false })
		local hut = facing(course, s - 2, side * (Track.halfAt(course.main, s) + 7))
		local wood = if course.def.theme == "Alpine" then rgb(142, 98, 62) elseif course.def.theme == "Neon" then rgb(58, 62, 80) else rgb(236, 226, 206)
		part(model, V(16, 0.6, 9), hut * CFrame.new(0, 0.2, 1), wood, M.WoodPlanks, { shadow = false })
		part(model, V(16, 9, 0.6), hut * CFrame.new(0, 4.6, 5), wood, M.WoodPlanks)
		for _, x in { -7.4, 7.4 } do
			part(model, V(0.8, 9.6, 0.8), hut * CFrame.new(x, 4.8, -2.8), wood:Lerp(Kit.Ink, 0.3), M.Wood)
		end
		part(model, V(18, 0.8, 11), hut * CFrame.new(0, 9.8, 0.8) * CFrame.Angles(math.rad(-8), 0, 0), wood:Lerp(Kit.Ink, 0.45), M.WoodPlanks)
		if course.def.theme == "Alpine" then
			part(model, V(17.6, 1.2, 10.6), hut * CFrame.new(0, 10.7, 0.8) * CFrame.Angles(math.rad(-8), 0, 0), Kit.Snow, M.Snow, { shadow = false })
		end
		part(model, V(12, 0.5, 1.2), hut * CFrame.new(0, 8.6, 1), look.light, M.Neon, { shadow = false, tag = "Lamp" })
		Kit.bench(model, hut * CFrame.new(0, 0.5, 3), wood:Lerp(Kit.Ink, 0.2))
		terrace(course, model, s - 40, s + 80, side, 13)
	end
	spectators(course, parent, s + 24, s + 100, 16, rng)
end

local function backdrop(course: any, look: Look, parent: Instance, rng: Random)
	-- Big, far, cheap: always loaded so the horizon is never empty.
	local model = Kit.model(parent, "Backdrop", true)
	local theme = course.def.theme
	local mid = course.main.P[math.floor(course.n / 2)]
	local seed = #course.id * 31
	local function place(at: Vector3, size: Vector3, kind: string)
		seed += 1
		local turn = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
		local rock = if kind == "Coast" then rgb(150, 148, 112) else rgb(96, 108, 126):Lerp(rgb(128, 138, 152), rng:NextNumber())
		Kit.massif(model, turn, V(math.min(size.X, 2040), size.Y, math.min(size.Z, 2040)), kind, seed, rock, if kind == "Coast" then nil else rgb(238, 243, 248))
	end
	if theme == "Alpine" then
		-- Three ranges, one behind another, each higher and paler than the last.
		for _, range in { { 11, 760, 1000, 620, 900, 0.32, 250, "Foothill" }, { 12, 1450, 1900, 1100, 1500, 0.56, 420, "Alp" }, { 9, 2500, 3100, 1700, 2040, 0.68, 560, "Alp" } } do
			for k = 1, range[1] do
				local s = (k - rng:NextNumber(0.2, 0.8)) / range[1] * course.length
				local p = course.main.P[math.clamp(math.floor(s / DS), 1, course.n)]
				local size = rng:NextNumber(range[4], range[5])
				for _, side in { -1, 1 } do
					local at = V(p.X + side * rng:NextNumber(range[2], range[3]), p.Y - range[7], p.Z + rng:NextNumber(-150, 150))
					-- Ground may cross the road's line further down, so keep the foot off it.
					if clearance(course, at) > size * 0.52 then
						place(at, V(size, size * range[6] * rng:NextNumber(0.85, 1.2), size * rng:NextNumber(0.8, 1.15)), range[8])
					end
				end
			end
		end
		-- Where the road opens out there is always something to look at: a great wall of peaks
		-- across the valley on both sides, and one standing where the road points.
		local function grand(at: Vector3, way: Vector3, from: number, w: number, h: number)
			for out = from, from + 1500, 150 do
				local foot = V(at.X + way.X * out, at.Y - 480, at.Z + way.Z * out)
				if clearance(course, foot) > w * 0.56 then
					place(foot, V(w, h, w * 0.92), "Alp")
					return
				end
			end
		end
		for _, zone in course.zones do
			if zone.kind == "vista" then
				for s = zone.s0 + 100, zone.s1, 620 do
					local here, i = Track.point(course.main, s, 0), math.clamp(math.floor(s / DS), 1, course.n)
					local ahead, right = course.main.T[i], course.main.R[i]
					for _, side in { -1, 1 } do
						local way = V(ahead.X, 0, ahead.Z) * 0.55 + V(right.X, 0, right.Z) * side
						grand(here.Position, way.Unit, rng:NextNumber(1150, 1500), rng:NextNumber(1150, 1500), rng:NextNumber(1150, 1500))
					end
				end
				local s = zone.s0 + 200
				local ahead = course.main.T[math.clamp(math.floor(s / DS), 1, course.n)]
				grand(Track.point(course.main, s, 0).Position, V(ahead.X, 0, ahead.Z).Unit, 1900, 1900, 1500)
			end
		end
		-- The valley floor under it all, tipped the way the whole mountain falls.
		for k = 0, 8 do
			local p = course.main.P[math.clamp(math.floor((k + 0.5) / 9 * course.n), 1, course.n)]
			local q, o = course.main.P[math.min(math.floor((k + 1) / 9 * course.n), course.n)], course.main.P[math.max(math.floor(k / 9 * course.n), 1)]
			for _, side in { -1, 1 } do
				local at = V(p.X + side * 760, p.Y - 400, p.Z)
				seed += 1
				Kit.massif(model, CFrame.lookAt(at, at + (q - o).Unit), V(1500, 210, 1650), "Valley", seed, rgb(150, 164, 170), Kit.Snow)
			end
		end
		-- And one at each end, square across the view.
		local first, last = course.main.P[1], course.main.P[course.n]
		place(last + course.main.T[course.n] * 1500 - V(0, 460, 0), V(2000, 1250, 1300), "Alp")
		place(first - course.main.T[1] * 1300 - V(0, 200, 0), V(1800, 1100, 1300), "Alp")
	elseif theme == "Coastal" then
		-- Real water is poured near the course (Terrain.flood). This carries on to the horizon,
		-- and near in it is the sea bed.
		local sea = Land.seaLevel(course) - 7
		for a = -3, 3 do
			for b = -4, 4 do
				part(model, V(2040, 4, 2040), CFrame.new(mid.X + a * 2040, sea, mid.Z + b * 2040), rgb(24, 84, 104), M.SmoothPlastic, { shadow = false })
			end
		end
		for k = 1, 14 do
			local p = course.main.P[math.clamp(math.floor(k / 14 * course.n), 1, course.n)]
			local w = rng:NextNumber(520, 1500)
			local at = V(p.X + (if k % 2 == 0 then 1 else -1) * rng:NextNumber(1300, 2600), sea - 14, p.Z + rng:NextNumber(-300, 300))
			if clearance(course, at) > w * 0.55 then
				place(at, V(w, w * rng:NextNumber(0.24, 0.42), w * rng:NextNumber(0.6, 1)), "Coast")
			end
		end
	else
		part(model, V(2040, 4, 2040), CFrame.new(mid.X, course.bottom - 320, mid.Z), rgb(20, 20, 32), M.Concrete, { shadow = false })
		for k = 1, 60 do
			local p = course.main.P[math.clamp(math.floor(k / 60 * course.n), 1, course.n)]
			local side = if k % 2 == 0 then 1 else -1
			local w, h = rng:NextNumber(110, 200), rng:NextNumber(500, 900)
			local at = V(p.X + side * rng:NextNumber(560, 980), p.Y - 330 + h / 2, p.Z + rng:NextNumber(-80, 80))
			part(model, V(w, h, w), CFrame.new(at), rgb(34, 34, 54):Lerp(rgb(52, 40, 72), rng:NextNumber()), M.SmoothPlastic, { shadow = false })
			for r = 1, 5 do
				part(model, V(w + 2, 3, w + 2), CFrame.new(at + V(0, h * (0.5 - r * 0.09), 0)), ({ rgb(255, 196, 120), rgb(120, 200, 255), rgb(255, 120, 190) })[rng:NextInteger(1, 3)], M.Neon, { shadow = false, alpha = 0.25 })
			end
		end
	end
end

local NEON_WORDS = { "Ramen", "Hotel", "24 hr", "Vinyl", "Arcade", "Noodle", "Taxi", "Laundry", "Records", "Kebab" }

local function building(parent: Instance, cf: CFrame, w: number, h: number, d: number, look: Look, rng: Random, roadY: number)
	local wall = look.walls[rng:NextInteger(1, #look.walls)]
	local top = cf.Position.Y + h / 2
	part(parent, V(w, h, d), cf, wall, look.wallMaterial, { query = true, tag = "Wall" })
	part(parent, V(w + 1.4, 1.6, d + 1.4), cf * CFrame.new(0, h / 2, 0), wall:Lerp(Color3.new(), 0.4), M.Concrete, { shadow = false })
	local tint = ({ rgb(255, 206, 134), rgb(255, 206, 134), rgb(150, 214, 255), rgb(255, 150, 200) })[rng:NextInteger(1, 4)]
	-- Lit window bands around road level, where riders can see them.
	local y = math.max(roadY - 30, top - h + 6)
	while y < math.min(top - 6, roadY + 74) do
		local frac = rng:NextNumber(0.45, 0.94)
		if rng:NextNumber() < 0.8 then
			part(parent, V(w * frac, 3, d + 0.4), CFrame.new(cf.Position.X, y, cf.Position.Z) * cf.Rotation * CFrame.new(w * (0.94 - frac) / 2 * (if rng:NextNumber() < 0.5 then 1 else -1), 0, 0), tint, M.Neon, { shadow = false, alpha = 0.12 })
			part(parent, V(w + 0.4, 3, d * frac), CFrame.new(cf.Position.X, y, cf.Position.Z) * cf.Rotation, tint, M.Neon, { shadow = false, alpha = 0.12 })
		end
		y += 9
	end
end

-- One stretch of one side of a mountain or coast road.
local function roadside(course: any, look: Look, bucket: Instance, ground: any, rng: Random, s: number, side: number, n: number)
	local theme = course.def.theme
	local alpine = theme == "Alpine"
	local half = Track.halfAt(course.main, s)
	local forest, town = inside(course, s, "forest"), inside(course, s, "town", 10)
	local vista, cliff = inside(course, s, "vista"), inside(course, s, "switchback")
	local ends = finishing(course, s)
	local function spot(lat: number, along: number?): (Vector3, number)
		local p = Track.point(course.main, math.clamp(s + (along or 0), 1, course.length - 1), side * (half + lat), 0).Position
		local h, edge = ground(p.X, p.Z)
		return V(p.X, h, p.Z), edge
	end
	local function dry(at: Vector3): boolean
		return at.Y > -1e6 and not (theme == "Coastal" and at.Y < course.bottom - 18)
	end
	local function snowAt(y: number): number
		return if alpine then math.clamp(((y - course.bottom) / (course.top - course.bottom) - 0.12) * 1.7, 0.2, 0.92) else 0
	end

	-- Trees: deep woods in the forest, a few in town, kept low and far back where there is a view.
	local crowd = if ends then 0 elseif town then 1 elseif forest then 5 elseif vista then 1 else rng:NextInteger(1, 3)
	for _ = 1, crowd do
		local near, far = if vista or town then 46 elseif forest then 9 else 12, if forest then 95 else 150
		local at, edge = spot(near + rng:NextNumber() ^ 1.6 * far, rng:NextNumber(-20, 20))
		-- Two spots drawn, the one with more forest noise kept: woods and clearings, not an even sprinkle.
		local other, otherEdge = spot(near + rng:NextNumber() ^ 1.6 * far, rng:NextNumber(-20, 20))
		local wood = Noise.fbm(at.X / 90, at.Z / 90, 61.7, 2)
		local wood2 = Noise.fbm(other.X / 90, other.Z / 90, 61.7, 2)
		if wood2 > wood then
			at, edge, wood = other, otherEdge, wood2
		end
		if edge > (if forest then 8 else 12) and dry(at) and not (forest and wood < -0.42) then
			local lean = math.max(math.abs(ground(at.X + 5, at.Z) - at.Y), math.abs(ground(at.X, at.Z + 5) - at.Y))
			local steep = lean > 7
			if lean > 14 then
				continue -- bare face: nothing would stay on it
			elseif steep or rng:NextNumber() < (if cliff then 0.3 else 0.1) then
				local big = rng:NextNumber(0.6, if cliff then 2.6 else 1.9)
				Kit.rock(bucket, if steep then at - V(0, big * 2, 0) else at, big, rng, look.stone, look.stoneMaterial, snowAt(at.Y))
			elseif alpine then
				-- Old spruce, half-grown ones, and saplings that come up in the gaps.
				local grown = rng:NextNumber()
				Kit.pine(bucket, at, if grown < 0.2 then rng:NextNumber(0.4, 0.7) elseif grown < 0.8 then rng:NextNumber(0.95, 1.6) else rng:NextNumber(1.7, 2.3), rng, snowAt(at.Y))
			else
				Kit.palm(bucket, at, rng:NextNumber(0.7, 1.35), rng)
			end
		end
	end
	if ends then
		return
	end

	-- What the wind, the river of ice and the foresters left behind.
	local pick = rng:NextNumber()
	if not town and not inside(course, s, "tunnel", 20) and not inside(course, s, "boardwalk") then
		local at, edge = spot(rng:NextNumber(11, 24), rng:NextNumber(-10, 10))
		local tilt = math.abs(ground(at.X + 6, at.Z) - at.Y) + math.abs(ground(at.X, at.Z + 6) - at.Y)
		local turn = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
		if edge > 10 and dry(at) and tilt < 6 then
			if forest and alpine and pick < 0.2 then
				Kit.fallen(bucket, turn, rng:NextNumber(0.7, 1.2), rng, true)
			elseif forest and alpine and pick < 0.27 then
				Kit.logs(bucket, CFrame.new(at) * facing(course, s, side * half).Rotation, rng, true)
			elseif pick < (if cliff then 0.6 else 0.36) then
				for k = 1, rng:NextInteger(2, 4) do -- a fall of boulders, one big and the rest small
					local b = spot((at - spot(0)).Magnitude + rng:NextNumber(-5, 7), rng:NextNumber(-9, 9))
					if select(2, ground(b.X, b.Z)) > 8 and math.abs(ground(b.X + 4, b.Z) - b.Y) + math.abs(ground(b.X, b.Z + 4) - b.Y) < 5 then
						Kit.rock(bucket, b, if k == 1 then rng:NextNumber(1, 1.6) else rng:NextNumber(0.3, 0.7), rng, look.stone, look.stoneMaterial, snowAt(b.Y))
					end
				end
			elseif not forest and alpine and pick < 0.62 then
				for k = -1, 1 do
					local b, e = spot(24, k * 15.4)
					if e > 14 and math.abs(b.Y - at.Y) < 9 then
						Kit.fence(bucket, CFrame.new(b) * plumb(course, s, side * half).Rotation * CFrame.Angles(0, math.pi / 2, 0), rgb(128, 92, 62), rng)
					end
				end
			end
		end
	end

	-- Houses: shoulder to shoulder in town, one on its own now and then elsewhere.
	if (town and (s > course.startS + 90 or s < course.startS - 45) and rng:NextNumber() < 0.9) or (not forest and not vista and not cliff and not roofed(course, s, 60) and not inside(course, s, "bridge", 60) and not inside(course, s, "boardwalk", 20) and rng:NextNumber() < 0.07) then
		local w, d = rng:NextNumber(23, 30), rng:NextNumber(19, 26)
		local lat = side * (half + (if town then 14.5 else 24) + d / 2 + rng:NextNumber(0, if town then 3 else 10))
		local cf = facing(course, s, lat)
		local h, edge = ground(cf.X, cf.Z)
		local y = Track.point(course.main, s, side * half, 0).Position.Y - (if town then 0.4 else 1)
		-- Not where the hillside would swallow it.
		if edge > d / 2 + 6 and h < y + 9 then
			cf = CFrame.new(cf.X, y, cf.Z) * cf.Rotation
			Kit.chalet(bucket, cf, w, d, rng:NextInteger(if town then 2 else 1, if town then 3 else 2), home(theme, rng, town and rng:NextNumber() < 0.62), rng)
			-- Footing, so a house on a slope sits on something.
			part(bucket, V(w + 6, 18, d + 8), cf * CFrame.new(0, -9.1, 0), look.stone, M.Cobblestone, { shadow = false })
		end
	end
	if town then
		if n % 2 == 0 then
			Kit.lantern(bucket, facing(course, s + 17, side * (half + 3.6)), look.light, alpine)
		else
			local at = facing(course, s + 17, side * (half + 9.6))
			if n % 4 == 1 then
				Kit.bench(bucket, at * CFrame.new(0, 0.1, 0), rgb(150, 106, 68))
			else
				part(bucket, V(5, 1.8, 2.2), at * CFrame.new(0, 0.9, 0), look.stone, M.Cobblestone, { shadow = false })
				part(bucket, V(4.4, 1.4, 1.7), at * CFrame.new(0, 2.2, 0), if alpine then rgb(48, 84, 62) else rgb(196, 84, 104), M.Grass, { shadow = false })
			end
		end
	end
end

local function scenery(course: any, look: Look, parent: Instance, ground: any, rng: Random)
	local theme = course.def.theme
	local bucket: Model = nil :: any
	local s, n = 30, 0
	while s < course.length - 30 do
		if n % 8 == 0 then
			bucket = Kit.model(parent, "Scenery")
		end
		n += 1
		local tunnelled = inside(course, s, "tunnel", 10)
		for _, side in { -1, 1 } do
			local half = Track.halfAt(course.main, s)
			if theme == "Neon" then
				if not tunnelled then
					local gap = rng:NextNumber(16, 34)
					local w, d = rng:NextNumber(36, 62), rng:NextNumber(36, 60)
					local base = Track.point(course.main, s)
					local at = Track.point(course.main, s, side * (half + gap + w / 2), 0).Position
					local clear = true
					for _, path in course.paths do
						local i = Track.split(path, s)
						if s > path.i0 * DS - 60 and s < path.i1 * DS + 60 then
							for k = -24, 24, 6 do
								local q = path.P[math.clamp(i + k, path.i0, path.i1)]
								if (V(q.X, 0, q.Z) - V(at.X, 0, at.Z)).Magnitude < math.max(w, d) * 0.72 + path.half[math.clamp(i + k, path.i0, path.i1)] + 6 then
									clear = false
								end
							end
						end
					end
					if clear then
						local flat = V(base.LookVector.X, 0, base.LookVector.Z).Unit
						local rise = rng:NextNumber(-34, 120)
						local h = 250 + rise
						local cf = CFrame.lookAt(V(at.X, base.Position.Y - 250 + h / 2, at.Z), V(at.X, base.Position.Y - 250 + h / 2, at.Z) + flat)
						building(bucket, cf, w, h, d, look, rng, base.Position.Y)
						if rise > 24 and rng:NextNumber() < 0.55 then
							local color = ({ rgb(255, 72, 170), rgb(70, 230, 255), rgb(214, 242, 30), rgb(255, 158, 61) })[rng:NextInteger(1, 4)]
							local plate = part(bucket, V(18, 7, 1), CFrame.lookAt(V(at.X, base.Position.Y + rng:NextNumber(14, 24), at.Z), V(at.X, base.Position.Y + 18, at.Z) - flat) * CFrame.new(side * (w / 2 + 6), 0, -d / 2 + 4), rgb(18, 18, 30), M.Metal)
							Kit.text(plate, Enum.NormalId.Front, NEON_WORDS[rng:NextInteger(1, #NEON_WORDS)], color)
							part(bucket, V(18.6, 0.5, 1.2), plate.CFrame * CFrame.new(0, -3.8, 0), color, M.Neon, { shadow = false })
						end
					end
				end
				if n % 2 == 0 and not tunnelled then
					local lamp = Track.point(course.main, s + 20, side * (half + 1.6), 0)
					if not onOtherPath(course, course.main, (Track.split(course.main, s + 20)), lamp.Position, 3) then
						part(bucket, V(0.6, 20, 0.6), lamp * CFrame.new(0, 10, 0), look.rail, M.Metal)
						part(bucket, V(7, 0.5, 1), lamp * CFrame.new(-side * 3, 20, 0), look.rail, M.Metal, { shadow = false })
						part(bucket, V(4, 0.3, 0.8), lamp * CFrame.new(-side * 4.4, 19.6, 0), look.light, M.Neon, { shadow = false, tag = "Lamp" })
					end
				end
			else
				roadside(course, look, bucket, ground, rng, s, side, n)
			end
		end
		s += if theme == "Neon" then 62 else 34
	end
end

-- A line the client runs something along: gondolas on cables, or a train on rails.
local function cableway(parent: Instance, points: { Vector3 }, apart: number, sag: number, kind: string)
	local line = Instance.new("Model")
	line.Name = "Line"
	line.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	for k, p in points do
		line:SetAttribute("P" .. k, p)
	end
	line:SetAttribute("Apart", apart)
	line:SetAttribute("Sag", sag)
	line:SetAttribute("Kind", kind)
	if kind == "Cabin" then
		for k = 1, #points - 1 do
			local out = (points[k + 1] - points[k]):Cross(Vector3.yAxis).Unit
			for _, side in { -1, 1 } do
				Kit.wire(line, points[k] + out * (side * apart), points[k + 1] + out * (side * apart), sag, 5, 0.4, rgb(48, 50, 56))
			end
		end
	end
	line:AddTag("Line")
	line.Parent = parent
end
CourseWorld.cableway = cableway

-- A platform out over the drop, with something to sit on and something to look through.
local function lookout(course: any, look: Look, parent: Instance, ground: any, s: number, side: number, rng: Random)
	local model = Kit.model(parent, "Lookout")
	local cf = facing(course, s, side * (Track.halfAt(course.main, s) + 11.5))
	if clearance(course, cf.Position) < 8 then
		return
	end
	local wood = rgb(142, 104, 70)
	part(model, V(34, 1.2, 18), cf * CFrame.new(0, -0.5, 0), wood, M.WoodPlanks)
	local floor = math.max(ground(cf.X, cf.Z), cf.Y - 60)
	for _, x in { -14, 14 } do
		part(model, V(1.6, cf.Y - floor + 10, 1.6), cf * CFrame.new(x, -(cf.Y - floor + 10) / 2, 6), wood:Lerp(Kit.Ink, 0.4), M.Wood)
		part(model, V(1, 1, 17), cf * CFrame.new(x, -6, 0) * CFrame.Angles(math.rad(-38), 0, 0), wood:Lerp(Kit.Ink, 0.4), M.Wood, { shadow = false })
	end
	for x = -17, 17, 5.6 do
		part(model, V(0.5, 4.4, 0.5), cf * CFrame.new(x, 2.2, 8.6), wood, M.Wood, { shadow = false })
	end
	for _, y in { 1.4, 2.8, 4.2 } do
		part(model, V(34, 0.4, 0.4), cf * CFrame.new(0, y, 8.6), wood, M.Wood, { shadow = y > 4 })
	end
	Kit.bench(model, cf * CFrame.new(-8, 0.1, 3) * CFrame.Angles(0, math.pi, 0), wood)
	part(model, V(0.6, 4, 0.6), cf * CFrame.new(4, 2, 6.6), Kit.Ink, M.Metal)
	part(model, V(3.4, 1.4, 1.4), cf * CFrame.new(4, 4.6, 6.6) * CFrame.Angles(0, math.pi / 2, 0) * CFrame.Angles(0, 0, 0.12), look.accent, M.Metal, { shape = "Cylinder" })
	for _, x in { 9, 12 } do
		Kit.fan(model, cf * CFrame.new(x, 0.1, 5) * CFrame.Angles(0, math.pi + rng:NextNumber(-0.4, 0.4), 0), rng)
	end
end

-- Down in the valley beside a bridge: a stone railway viaduct with a train on it, and a village
-- round its clock tower.
local function valley(course: any, look: Look, parent: Instance, ground: any, zone: any, rng: Random)
	local theme = course.def.theme
	local middle = (zone.s0 + zone.s1) / 2
	local function low(side: number): number
		local p = Track.point(course.main, middle, side * 200, 0).Position
		return (ground(p.X, p.Z))
	end
	local side = if low(1) < low(-1) then 1 else -1
	local a, b = Track.point(course.main, zone.s0 + 40, side * 118, 0).Position, Track.point(course.main, zone.s1 - 40, side * 150, 0).Position
	local deck = b.Y - 34
	a, b = V(a.X, deck, a.Z), V(b.X, deck, b.Z)
	local way = (b - a).Unit
	local bay = 46
	local n = math.floor((b - a).Magnitude / bay)
	-- Carry on either way until the hillside takes the line in, or the road is too near.
	local first, last = 0, n
	local function open(k: number): boolean
		local p = a + way * (k * bay)
		local h, edge = ground(p.X, p.Z)
		return h < deck - 5 and edge < 220 and clearance(course, p) > 34
	end
	while first > -7 and open(first - 1) do
		first -= 1
	end
	while last < n + 7 and open(last + 1) do
		last += 1
	end
	local model = Kit.model(parent, "Viaduct", true)
	local stone = rgb(150, 142, 130)
	for k = first, last do
		local p = a + way * (k * bay)
		local cf = CFrame.lookAt(p, p + way)
		local h = math.max(ground(p.X, p.Z), deck - 190)
		if open(k) then
			part(model, V(8, deck - h + 8, 9), cf * CFrame.new(0, -(deck - h + 8) / 2 - 2, 0), stone, M.Brick)
			part(model, V(10, 3, 11), cf * CFrame.new(0, -21, 0), stone:Lerp(Kit.Chalk, 0.15), M.Cobblestone, { shadow = false })
		end
		if k < last then
			part(model, V(10, 5, bay + 0.2), cf * CFrame.new(0, -2.5, -bay / 2), stone, M.Brick)
			for _, x in { -5, 5 } do
				part(model, V(0.8, 2, bay + 0.2), cf * CFrame.new(x, 0.8, -bay / 2), stone:Lerp(Kit.Chalk, 0.2), M.Cobblestone, { shadow = false })
			end
			if theme == "Alpine" then
				part(model, V(8.6, 0.5, bay), cf * CFrame.new(0, 0.1, -bay / 2), Kit.Snow, M.Snow, { shadow = false })
			end
			-- Each arch is stepped wedges: steep by the pier, flatter by the crown.
			for _, w in { { 4.5, 6, 14, 5 }, { 10.5, 7, 6.5, 5 }, { 16.5, 6, 2.4, 5 } } do
				for _, from in { 1, -1 } do
					local z = if from == 1 then -w[1] - w[2] / 2 + 3 else -bay + w[1] + w[2] / 2 - 3
					part(model, V(8, w[3], w[2] + 0.1), cf * CFrame.new(0, -w[4] - w[3] / 2, z) * CFrame.Angles(math.pi, if from == 1 then math.pi else 0, 0), stone:Lerp(Kit.Ink, 0.08), M.Brick, { shape = "Wedge", shadow = false })
				end
			end
		end
	end
	for _, k in { first, last } do -- where the line goes into the hill
		local p = a + way * (k * bay)
		part(model, V(24, 30, 6), CFrame.lookAt(p, p + way) * CFrame.new(0, 4, 0), stone, M.Cobblestone)
	end
	cableway(model, { a + way * (first * bay), a + way * (last * bay) }, 0, 0, "Train")

	local homes: { Vector3 } = {}
	local village = Kit.model(parent, "Village", true)
	local heart: Vector3? = nil
	for _ = 1, 260 do
		if #homes >= 24 then
			break
		end
		local s = middle + rng:NextNumber(-0.42, 0.42) * (zone.s1 - zone.s0)
		local which = if rng:NextNumber() < 0.75 then side else -side
		local p = Track.point(course.main, s, which * rng:NextNumber(75, 225), 0).Position
		local h, edge = ground(p.X, p.Z)
		local at = V(p.X, h, p.Z)
		local fits = h > -1e6 and edge > 52 and edge < 208 and math.abs(ground(p.X + 14, p.Z) - h) < 9 and math.abs(ground(p.X, p.Z + 14) - h) < 9
		local to = p - a
		fits = fits and (V(to.X, 0, to.Z) - way * to:Dot(way)).Magnitude > 28 -- not under the trains
		for _, q in homes do
			fits = fits and (q - at).Magnitude > 34
		end
		if fits then
			table.insert(homes, at)
			-- Everything looks down the slope.
			local fall = V(h - ground(p.X + 8, p.Z), 0, h - ground(p.X, p.Z + 8))
			local cf = CFrame.lookAt(at, at + (if fall.Magnitude > 0.5 then fall.Unit else way))
			if not heart and #homes > 5 then
				heart = at
				Kit.tower(village, cf, 46, home(theme, rng))
			else
				Kit.chalet(village, cf, rng:NextNumber(18, 26), rng:NextNumber(18, 26), rng:NextInteger(1, 2), home(theme, rng, false, true), rng)
			end
			local by = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 6), 0) * CFrame.new(20, 0, 0)
			Kit.pine(village, V(by.X, (ground(by.X, by.Z)), by.Z), rng:NextNumber(0.8, 1.4), rng, 0.6)
		end
	end
end

-- Poles and wires down one side of the road, where nothing else is in the way.
local function utilities(course: any, look: Look, parent: Instance, ground: any)
	local model: Model = nil :: any
	local last: { Vector3 }? = nil
	local n = 0
	for s = 470, course.finishS - 220, 92 do
		local i = Track.split(course.main, s)
		local cf = plumb(course, s, Track.halfAt(course.main, s) + 13)
		local h = ground(cf.X, cf.Z)
		local taken = roofed(course, s, 60) or inside(course, s, "bridge", 20) or inside(course, s, "boardwalk", 20) or inside(course, s, "town", 20) or inside(course, s, "switchback", 20) or onOtherPath(course, course.main, i, cf.Position, 12)
		if taken or math.abs(h - cf.Y) > 26 or clearance(course, cf.Position) < 8 then
			last = nil
			continue
		end
		if n % 8 == 0 or not last then
			model = Kit.model(parent, "Poles")
		end
		n += 1
		local ends = Kit.pole(model, CFrame.new(cf.X, h, cf.Z) * cf.Rotation, 25, course.def.theme == "Alpine")
		if last then
			for k = 1, 2 do
				Kit.wire(model, last[k], ends[k], 2.6, 4, 0.16, Kit.Ink)
			end
		end
		last = ends
	end
end

local function landmarks(course: any, look: Look, parent: Instance, ground: any)
	local theme = course.def.theme
	if theme == "Alpine" then
		-- A cable car line that shadows the whole descent.
		local model = Kit.model(parent, "CableCar", true)
		local red = rgb(168, 48, 44)
		local tops: { Vector3 } = {}
		for s = 200, course.finishS + 200, 470 do
			local cf = plumb(course, s, -(Track.halfAt(course.main, s) + 78))
			local base = V(cf.X, math.max(ground(cf.X, cf.Z), cf.Y - 90), cf.Z)
			local top = base + V(0, 66, 0)
			truss(model, base - V(0, 14, 0), top, cf.LookVector, 5, red)
			local arm = cf.Rotation + top
			part(model, V(22, 1.6, 2.4), arm, red, M.Metal)
			for _, x in { -9.5, 9.5 } do -- wheels under each end of the arm
				part(model, V(1, 1.3, 6), arm * CFrame.new(x, 1.2, 0), rgb(70, 74, 80), M.Metal, { shadow = false })
			end
			table.insert(tops, top + V(0, 2.2, 0))
		end
		cableway(model, tops, 9.5, 11, "Cabin")
		elseif theme == "Coastal" then
		local model = Kit.model(parent, "Lighthouse", true)
		for _, spot in { { 2350, 1, 120 }, { 7000, -1, 130 } } do
			local p = Track.point(course.main, spot[1], spot[2] * spot[3], 0).Position
			local base = V(p.X, ground(p.X, p.Z) - 6, p.Z)
			for k = 0, 5 do
				local r = 26 - k * 2
				part(model, V(17, r, r), CFrame.new(base + V(0, 8 + k * 17, 0)) * CFrame.Angles(0, 0, math.pi / 2), if k % 2 == 0 then Kit.Chalk else rgb(224, 74, 58), M.Plaster, { shape = "Cylinder" })
			end
			part(model, V(3, 24, 24), CFrame.new(base + V(0, 103, 0)) * CFrame.Angles(0, 0, math.pi / 2), Kit.Ink, M.Metal, { shape = "Cylinder" })
			part(model, V(10, 10, 10), CFrame.new(base + V(0, 109, 0)), rgb(255, 232, 170), M.Neon, { shape = "Ball", shadow = false })
			Kit.pyramid(model, 18, 9, CFrame.new(base + V(0, 114, 0)), rgb(224, 74, 58), M.Metal)
		end
		-- Sails out on the water, wherever the land lets go of it.
		local fleet = Kit.model(parent, "Fleet", true)
		local tide, drift = Land.seaLevel(course), Random.new(9)
		local boats = 0
		for _ = 1, 260 do
			local ds = drift:NextNumber(200, course.length - 60)
			local p = Track.point(course.main, ds, (if drift:NextNumber() < 0.5 then 1 else -1) * drift:NextNumber(180, 700), 0).Position
			local h = ground(p.X, p.Z)
			if boats < 16 and (h < tide - 9) and clearance(course, p) > 120 then
				boats += 1
				local cf = CFrame.new(p.X, tide, p.Z) * CFrame.Angles(0, drift:NextNumber(0, 6.28), drift:NextNumber(-0.08, 0.08))
				part(fleet, V(6, 3, 14), cf * CFrame.new(0, 0.7, 0), Kit.Chalk, M.SmoothPlastic, { shadow = false })
				part(fleet, V(6, 3, 6), cf * CFrame.new(0, 0.7, -10) * CFrame.Angles(math.pi, 0, 0) * CFrame.Angles(0, math.pi, 0), Kit.Chalk, M.SmoothPlastic, { shape = "Wedge", shadow = false })
				part(fleet, V(6.2, 0.5, 14), cf * CFrame.new(0, 2.2, 0), rgb(160, 112, 72), M.WoodPlanks, { shadow = false })
				part(fleet, V(0.5, 26, 0.5), cf * CFrame.new(0, 14, -2), rgb(160, 112, 72), M.Wood)
				part(fleet, V(0.2, 21, 10), cf * CFrame.new(0, 15, 3.4) * CFrame.Angles(0, math.pi, 0), ({ Kit.Chalk, look.accent, rgb(92, 160, 200) })[boats % 3 + 1], M.Fabric, { shape = "Wedge" })
				part(fleet, V(0.2, 15, 7), cf * CFrame.new(0, 11, -5.8), Kit.Chalk, M.Fabric, { shape = "Wedge" })
			end
		end
		local beach = Kit.model(parent, "Beach")
		local rng = Random.new(4)
		for _ = 1, 26 do
			local ds = course.finishS + rng:NextNumber(20, 380)
			local p = Track.point(course.main, ds, (if rng:NextNumber() < 0.5 then 1 else -1) * (Track.halfAt(course.main, ds) + rng:NextNumber(30, 90)), 0).Position
			local at = V(p.X, ground(p.X, p.Z), p.Z)
			local color = ({ Kit.Hi, look.accent, Kit.Chalk, rgb(92, 200, 242) })[rng:NextInteger(1, 4)]
			part(beach, V(0.4, 10, 0.4), CFrame.new(at + V(0, 4, 0)), Kit.Chalk, M.Wood, { shadow = false })
			Kit.pyramid(beach, 10, 2.6, CFrame.new(at + V(0, 8, 0)), color, M.Fabric)
		end
	else
		-- Holo rings to ride through on the long straights.
		local model = Kit.model(parent, "Rings")
		for _, pad in course.pads do
			if pad.path == course.main then
				for k = 0, 11 do
					local a = k / 12 * math.pi * 2
					local r = Track.halfAt(course.main, pad.s0) + 3
					local cf = Track.point(course.main, pad.s0 + 60, 0, 6) * CFrame.Angles(0, 0, a) * CFrame.new(0, r, 0)
					if cf.Position.Y > Track.point(course.main, pad.s0 + 60).Position.Y + 1 then
						part(model, V(r * 0.53, 1, 1), cf, if k % 2 == 0 then look.accent else look.line, M.Neon, { shadow = false })
					end
				end
			end
		end
	end
end

function CourseWorld.build(course: any, parent: Instance)
	local look = Looks[course.def.theme]
	local folder = Instance.new("Folder")
	folder.Name = course.id
	folder.Parent = parent
	local rng = Random.new(#course.id * 101 + 7)

	local ground: any = nil
	local style = Land.Styles[course.def.theme]
	if style then
		local chunks
		ground, chunks = Land.forCourse(course, style)
		local sea = if style.sea then Land.seaLevel(course) else nil
		if sea then
			Terrain.flood(course.main.P, sea)
		end
		Terrain.fill(chunks, ground, Land.painter(course.def.theme, course.top, course.bottom), style.reach, sea)
	end
	for _, job in {
		function() buildRoad(course, look, folder) end,
		function() buildRamps(course, look, folder) end,
		function() buildGates(course, look, folder) end,
		function() buildSigns(course, look, folder) end,
		function() buildZones(course, look, folder) end,
		function() buildSupports(course, look, folder, ground) end,
		function() scenery(course, look, folder, ground, rng) end,
		function() landmarks(course, look, folder, ground) end,
		function() backdrop(course, look, folder, rng) end,
		function() buildPaint(course, look, folder) end,
		function() startArea(course, look, folder, rng) end,
		function() arena(course, look, folder, rng) end,
		function() spectators(course, folder, course.finishS - 74, course.finishS + 56, 48, rng) end,
		function()
			if not ground then
				return
			end
			utilities(course, look, folder, ground)
			for _, zone in course.zones do
				if zone.kind == "vista" then
					for s = zone.s0 + 170, zone.s1 - 60, 620 do
						local l, r = Track.point(course.main, s, -70, 0).Position, Track.point(course.main, s, 70, 0).Position
						if not inside(course, s, "bridge", 30) and not inside(course, s, "boardwalk", 30) then
							lookout(course, look, folder, ground, s, if ground(l.X, l.Z) < ground(r.X, r.Z) then -1 else 1, rng)
						end
					end
				elseif zone.kind == "bridge" and course.def.theme == "Alpine" then
					valley(course, look, folder, ground, zone, rng)
				end
			end
		end,
	} do
		job()
		task.wait()
	end
	return folder, ground
end

return CourseWorld

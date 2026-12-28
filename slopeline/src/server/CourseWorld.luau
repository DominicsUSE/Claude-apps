--!nonstrict
-- Turns course data into a place: road, barriers, gates, structures, scenery.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Kit)
local Noise = require(script.Parent.Noise)
local Terrain = require(script.Parent.Terrain)

local CourseWorld = {}

local part, sign = Kit.part, Kit.sign
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new
local DS = Track.DS

type Look = { [string]: any }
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

-- Is this point on (or right beside) some other piece of road at the same height?
local function onOtherPath(course: any, path: any, i: number, pos: Vector3, margin: number): boolean
	for _, other in course.paths do
		if other ~= path and i >= other.i0 and i < other.i1 then
			local k, _, lat, h, ok = Track.locate(other, pos, i)
			if ok and math.abs(lat) < other.half[k] + margin and math.abs(h) < 5 then
				return true
			end
		end
	end
	return false
end

-- Splits a path into straight-enough spans so long straights cost few parts.
local function spans(course: any, path: any): { { number } }
	local out = {}
	local i = path.i0
	while i < path.i1 do
		local j = i + 1
		while j < path.i1 and j - i < 10 do
			local bend = math.acos(math.clamp(path.T[i]:Dot(path.T[j + 1]), -1, 1))
			local twist = math.acos(math.clamp(path.U[i]:Dot(path.U[j + 1]), -1, 1))
			if bend > 0.035 or twist > 0.03 or course.surface[j] ~= course.surface[i] or math.abs(path.half[j + 1] - path.half[i]) > 0.5 then
				break
			end
			if Track.isGap(path, (j - 1) * DS) ~= Track.isGap(path, (i - 1) * DS) then
				break
			end
			j += 1
		end
		table.insert(out, { i, j })
		i = j
	end
	return out
end

local function buildRoad(course: any, look: Look, parent: Instance)
	local dash = 0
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
			if not Track.isGap(path, (i - 0.5) * DS) then
				-- The two paths overlap where they fork; sink the branch a hair so they never flicker.
				local sink = if path ~= course.main then 0.06 else 0
				part(bucket, V(half * 2, 4, len + over), mid * CFrame.new(0, -2 - sink, 0), surf[1] or look.road, surf[2], { collide = true, shadow = false })
				dash += 1
				if dash % 2 == 0 and path == course.main then
					part(bucket, V(0.7, 0.1, math.min(len * 0.7, 14)), mid * CFrame.new(0, 0.03, 0), look.line, M.SmoothPlastic, { shadow = false })
				end
			end
			for _, side in { -1, 1 } do
				local ea, eb = a + path.R[i] * (side * path.half[i]), b + path.R[j] * (side * path.half[j])
				if not (onOtherPath(course, path, i, ea, 0.5) or onOtherPath(course, path, j, eb, 0.5)) and not Track.isGap(path, (i - 0.5) * DS) then
					local edge = between(ea, eb, u)
					local el = (eb - ea).Magnitude + 0.2
					part(bucket, V(0.6, 0.1, el), edge * CFrame.new(-side * 1.6, 0.04, 0), look.line, M.SmoothPlastic, { shadow = false })
					if course.def.theme == "Coastal" then
						part(bucket, V(1.2, 2.6, el), edge * CFrame.new(side * 0.5, 1.2, 0), look.rail, M.Concrete)
						part(bucket, V(1.7, 0.4, el), edge * CFrame.new(side * 0.5, 2.6, 0), look.accent, M.SmoothPlastic, { shadow = false })
					elseif course.def.theme == "Neon" then
						part(bucket, V(1, 2.2, el), edge * CFrame.new(side * 0.4, 1, 0), look.rail, M.Metal)
						part(bucket, V(0.4, 0.3, el), edge * CFrame.new(side * 0.4, 2.3, 0), if side == 1 then look.accent else look.line, M.Neon, { shadow = false })
					else
						part(bucket, V(0.4, 1.1, el), edge * CFrame.new(side * 0.4, 2.3, 0), look.rail, M.Metal)
						part(bucket, V(0.9, 4.4, 0.9), edge * CFrame.new(side * 1.1, 1, 0), look.post, look.postMaterial, { shadow = false })
						part(bucket, V(0.5, 0.4, 0.3), edge * CFrame.new(side * 0.15, 2.3, 0), Kit.Hi, M.Neon, { shadow = false })
					end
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

local function buildGates(course: any, look: Look, parent: Instance)
	local start = arch(course, look, parent, course.startS + 14, course.def.name, Kit.Hi, Kit.Ink, 22)
	checker(start, course, course.startS + 8)
	for k, s in course.checkpoints do
		if s == course.finishS then
			local gate = arch(course, look, parent, s, "Finish", Kit.Chalk, Kit.Ink, 24)
			checker(gate, course, s - 3)
		else
			local gate = arch(course, look, parent, s, `Checkpoint {k}`, look.accent, Kit.Ink, 19)
			local half = Track.halfAt(course.main, s)
			part(gate, V(half * 2, 0.1, 1.6), Track.point(course.main, s, 0, 0.05), look.accent, M.SmoothPlastic, { shadow = false })
		end
	end
end

-- Chevrons on the outside of corners, plus distance and grade signs.
local function buildSigns(course: any, look: Look, parent: Instance)
	local model = Kit.model(parent, "Signs")
	local s = 200
	while s < course.finishS - 80 do
		local i = Track.split(course.main, s)
		local k = course.curvature[i]
		if math.abs(k) > 1 / 620 then
			local side = if k > 0 then -1 else 1 -- outside of the bend
			local at = Track.point(course.main, s, side * (Track.halfAt(course.main, s) + 3.4), 5)
			local covered = onOtherPath(course, course.main, i, at.Position, 6)
			for _, z in course.zones do
				covered = covered or ((z.kind == "gallery" or z.kind == "tunnel") and s > z.s0 - 20 and s < z.s1 + 20)
			end
			if not covered then
				local back = Track.point(course.main, s - 50).Position
				local cf = CFrame.lookAt(at.Position, V(back.X, at.Position.Y, back.Z))
				part(model, V(5, 5, 0.4), cf, Kit.Hi, M.SmoothPlastic)
				local dir = if k > 0 then -1 else 1 -- sign faces the rider, so mirror
				for _, half in { -1, 1 } do
					part(model, V(3.1, 1, 0.12), cf * CFrame.new(dir * 0.2, half * 0.95, -0.24) * CFrame.Angles(0, 0, dir * half * math.rad(-42)), Kit.Ink, M.SmoothPlastic, { shadow = false })
				end
				part(model, V(0.6, 12, 0.6), cf * CFrame.new(0, -8, 0.4), rgb(120, 126, 134), M.Metal)
			end
			s += 64
		else
			s += 24
		end
	end
	for _, branch in course.branches do
		local bs = (branch.i0 - 1) * DS
		local side = if branch.P[branch.i0 + 40] and (branch.P[branch.i0 + 40] - course.main.P[branch.i0 + 40]):Dot(course.main.R[branch.i0 + 40]) > 0 then 1 else -1
		local at = Track.point(course.main, bs - 40, side * (Track.halfAt(course.main, bs - 40) + 7), 8)
		local back = Track.point(course.main, bs - 200).Position
		sign(model, CFrame.lookAt(at.Position, V(back.X, at.Position.Y, back.Z)), 13, 5, branch.name, rgb(255, 107, 74), Kit.Ink, 14)
	end
	for m = 1, math.floor(course.finishS / 1000) do
		local at = Track.point(course.main, m * 1000, -(Track.halfAt(course.main, m * 1000) + 4), 4)
		if not onOtherPath(course, course.main, (Track.split(course.main, m * 1000)), at.Position, 6) then
			local back = Track.point(course.main, m * 1000 - 60).Position
			sign(model, CFrame.lookAt(at.Position, V(back.X, at.Position.Y, back.Z)), 5, 3, `{m} km`, Kit.Chalk, Kit.Ink, 8)
		end
	end
end

local function buildZones(course: any, look: Look, parent: Instance)
	for _, zone in course.zones do
		local kind = zone.kind
		if kind == "gallery" or kind == "tunnel" then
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
					part(model, V(half * 2 + 6, 2.4, step + bend), cf * CFrame.new(0, 27, 0), look.stone, M.Concrete, { query = true })
					part(model, V(2.4, 32, step + bend), cf * CFrame.new(wall * (half + 1.4), 11, 0), look.stone, M.Concrete, { query = true })
					if kind == "tunnel" then
						part(model, V(2.4, 32, step + bend), cf * CFrame.new(-wall * (half + 1.4), 11, 0), look.stone, M.Concrete, { query = true })
						part(model, V(1, 0.5, step * 0.7), cf * CFrame.new(-half + 2, 25.5, 0), look.line, M.Neon, { shadow = false })
						part(model, V(1, 0.5, step * 0.7), cf * CFrame.new(half - 2, 25.5, 0), look.accent, M.Neon, { shadow = false })
					else
						part(model, V(3, 44, 3), cf * CFrame.new(-wall * (half + 1.4), 5, 0), look.stone, M.Concrete)
						part(model, V(1.4, 0.4, 8), cf * CFrame.new(0, 25.6, 0), look.light, M.Neon, { shadow = false })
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

local function spectators(course: any, parent: Instance, s: number, count: number, rng: Random)
	local model = Kit.model(parent, "Crowd")
	for _ = 1, count do
		local side = if rng:NextNumber() < 0.5 then -1 else 1
		local ds = s + rng:NextNumber(-60, 120)
		local lat = side * (Track.halfAt(course.main, ds) + rng:NextNumber(5, 13))
		local at = Track.point(course.main, ds, lat, 0).Position
		local look = Track.point(course.main, ds, 0, 0).Position
		Kit.fan(model, CFrame.lookAt(at, V(look.X, at.Y, look.Z)), rng)
	end
	-- A flat terrace for them to stand on.
	for _, side in { -1, 1 } do
		for k = -3, 6 do
			local ds = s + k * 20
			part(model, V(16, 3, 21), Track.point(course.main, ds, side * (Track.halfAt(course.main, ds) + 9.4), -1.4), rgb(150, 150, 150), M.Pavement, { shadow = false })
		end
	end
end

local function backdrop(course: any, look: Look, parent: Instance, rng: Random)
	-- Big, far, cheap: always loaded so the horizon is never empty.
	local model = Kit.model(parent, "Backdrop", true)
	local theme = course.def.theme
	local mid = course.main.P[math.floor(course.n / 2)]
	if theme == "Alpine" then
		for k = 1, 26 do
			local s = (k - 1) / 25 * course.length
			local p = course.main.P[math.clamp(math.floor(s / DS), 1, course.n)]
			local side = if k % 2 == 0 then 1 else -1
			local w = rng:NextNumber(700, 1250)
			local h = w * rng:NextNumber(0.62, 0.9)
			local at = V(p.X + side * rng:NextNumber(900, 1500), p.Y - rng:NextNumber(320, 480), p.Z)
			local cf = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 1.5), 0)
			Kit.pyramid(model, w, h, cf, rgb(96, 108, 126):Lerp(rgb(128, 138, 152), rng:NextNumber()), M.Rock, { shadow = false })
			-- Snow cap: the same pyramid, smaller, lifted to share the peak.
			Kit.pyramid(model, w * 0.46, h * 0.46, cf * CFrame.new(0, h * 0.548, 0), rgb(238, 243, 248), M.Snow, { shadow = false })
		end
	elseif theme == "Coastal" then
		local sea = course.bottom - 26
		for a = -3, 3 do
			for b = -4, 4 do
				part(model, V(2040, 4, 2040), CFrame.new(mid.X + a * 2040, sea, mid.Z + b * 2040), rgb(34, 132, 158), M.Glass, { shadow = false, reflect = 0.12 })
			end
		end
		for k = 1, 14 do
			local p = course.main.P[math.clamp(math.floor(k / 14 * course.n), 1, course.n)]
			local w = rng:NextNumber(300, 640)
			local at = V(p.X + (if k % 2 == 0 then 1 else -1) * rng:NextNumber(1000, 1900), sea - 10, p.Z + rng:NextNumber(-300, 300))
			Kit.pyramid(model, w, w * 0.42, CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, 1.5), 0), rgb(128, 148, 112), M.Grass, { shadow = false })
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
	part(parent, V(w, h, d), cf, wall, look.wallMaterial, { query = true })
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

local function scenery(course: any, look: Look, parent: Instance, ground: any, rng: Random)
	local theme = course.def.theme
	local bucket: Model = nil :: any
	local function zoneAt(s: number): string?
		for _, z in course.zones do
			if s > z.s0 - 10 and s < z.s1 + 10 then
				return z.kind
			end
		end
		return nil
	end
	local s, n = 30, 0
	while s < course.length - 30 do
		if n % 8 == 0 then
			bucket = Kit.model(parent, "Scenery")
		end
		n += 1
		local zone = zoneAt(s)
		for _, side in { -1, 1 } do
			local half = Track.halfAt(course.main, s)
			if theme == "Neon" then
				if zone ~= "tunnel" then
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
				if n % 2 == 0 and zone ~= "tunnel" then
					local lamp = Track.point(course.main, s + 20, side * (half + 1.6), 0)
					if not onOtherPath(course, course.main, (Track.split(course.main, s + 20)), lamp.Position, 3) then
						part(bucket, V(0.6, 20, 0.6), lamp * CFrame.new(0, 10, 0), look.rail, M.Metal)
						part(bucket, V(7, 0.5, 1), lamp * CFrame.new(-side * 3, 20, 0), look.rail, M.Metal, { shadow = false })
						part(bucket, V(4, 0.3, 0.8), lamp * CFrame.new(-side * 4.4, 19.6, 0), look.light, M.Neon, { shadow = false })
					end
				end
			else
				local crowd = if zone == "town" then 1 else rng:NextInteger(1, 3)
				for _ = 1, crowd do
					local lat = side * (half + 12 + rng:NextNumber() ^ 1.6 * 150)
					local p = Track.point(course.main, s + rng:NextNumber(-20, 20), lat, 0).Position
					-- Two spots drawn, the one with more forest noise kept: woods and clearings, not an even sprinkle.
					local other = Track.point(course.main, s + rng:NextNumber(-20, 20), side * (half + 12 + rng:NextNumber() ^ 1.6 * 150), 0).Position
					if Noise.fbm(other.X / 90, other.Z / 90, 61.7, 2) > Noise.fbm(p.X / 90, p.Z / 90, 61.7, 2) then
						p = other
					end
					local h, edge = ground(p.X, p.Z)
					if edge > 14 and h > -1e6 and not (theme == "Coastal" and h < course.bottom - 18) then
						local at = V(p.X, h, p.Z)
						local steep = math.abs(ground(p.X + 5, p.Z) - h) > 7
						if steep or rng:NextNumber() < 0.12 then
							Kit.rock(bucket, at, rng:NextNumber(0.6, 1.9), rng, look.stone, look.stoneMaterial)
						elseif theme == "Alpine" then
							local high = (h - course.bottom) / (course.top - course.bottom)
							Kit.pine(bucket, at, rng:NextNumber(0.85, 1.7), rng, math.clamp((high - 0.25) * 1.6, 0, 0.92))
						else
							Kit.palm(bucket, at, rng:NextNumber(0.8, 1.25), rng)
						end
					end
				end
				if (zone == "town" and n % 2 == 0) or (zone == nil and rng:NextNumber() < 0.07) then
					local w, d = rng:NextNumber(24, 38), rng:NextNumber(18, 24)
					local lat = side * (half + 20 + d / 2 + rng:NextNumber(0, 10))
					local c = Track.point(course.main, s, lat, 0).Position
					local face = Track.point(course.main, s, 0, 0).Position
					local h, edge = ground(c.X, c.Z)
					local y = Track.point(course.main, s, side * half, 0).Position.Y - 1
					-- Not where the hillside would swallow it.
					if edge > d / 2 + 6 and h < y + 9 then
						Kit.house(bucket, CFrame.lookAt(V(c.X, y, c.Z), V(face.X, y, face.Z)), w, rng:NextInteger(1, 3) * 9 + 4, d, look.walls[rng:NextInteger(1, #look.walls)], look.wallMaterial, look.roofs[rng:NextInteger(1, #look.roofs)], M.ClayRoofTiles, look.light)
						-- Footing, so a house on a slope sits on something.
						part(bucket, V(w + 6, 16, d + 8), CFrame.lookAt(V(c.X, y - 8.2, c.Z), V(face.X, y - 8.2, face.Z)), look.stone, M.Cobblestone, { shadow = false })
					end
				end
			end
		end
		s += if theme == "Neon" then 62 else 34
	end
end

local function landmarks(course: any, look: Look, parent: Instance, ground: any)
	local theme = course.def.theme
	if theme == "Alpine" then
		-- A cable car line that shadows the whole descent.
		local model = Kit.model(parent, "CableCar", true)
		local previous: Vector3?
		for s = 200, course.finishS, 520 do
			local p = Track.point(course.main, s, -(Track.halfAt(course.main, s) + 74), 0).Position
			local h = ground(p.X, p.Z)
			local base = V(p.X, math.max(h, p.Y - 60), p.Z)
			local top = base + V(0, 62, 0)
			part(model, V(4, 74, 4), CFrame.new(base + V(0, 26, 0)), rgb(196, 60, 52), M.Metal)
			part(model, V(26, 2, 3), CFrame.lookAt(top, top + V(course.main.T[Track.split(course.main, s)].X, 0, course.main.T[Track.split(course.main, s)].Z)), rgb(196, 60, 52), M.Metal)
			if previous then
				local a, b = previous, top
				part(model, V(0.5, 0.5, (b - a).Magnitude), between(a, b, Vector3.yAxis), rgb(40, 42, 48), M.Metal, { shadow = false })
				local cabin = a:Lerp(b, 0.42) - V(0, 9, 0)
				local cf = CFrame.lookAt(cabin, cabin + V(b.X - a.X, 0, b.Z - a.Z))
				part(model, V(0.6, 8, 0.6), cf * CFrame.new(0, 5, 0), rgb(40, 42, 48), M.Metal, { shadow = false })
				part(model, V(7, 7, 10), cf, Kit.Hi, M.SmoothPlastic)
				part(model, V(7.3, 3, 8.4), cf * CFrame.new(0, 0.8, 0), rgb(40, 56, 72), M.Glass, { shadow = false })
			end
			previous = top
		end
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
	local style = Terrain.Styles[course.def.theme]
	if style then
		if course.def.theme == "Coastal" then
			style = table.clone(style)
			style.floor = course.bottom - 24
		end
		local chunks
		ground, chunks = Terrain.forCourse(course, style)
		Terrain.fill(chunks, ground, Terrain.painter(course.def.theme, course.top, course.bottom), style.reach)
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
		function() spectators(course, folder, course.finishS + 10, 46, rng) end,
		function() spectators(course, folder, course.startS + 60, 14, rng) end,
	} do
		job()
		task.wait()
	end
	return folder, ground
end

return CourseWorld

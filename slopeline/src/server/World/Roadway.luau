--!nonstrict
-- The road itself: slabs, shoulders, barriers, ramps, gates, signs and the paint on it.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Land = require(Shared.Land)
local Road = require(Shared.Road)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local part = Kit.part
local sign = Kit.sign
local rgb = Color3.fromRGB
local M = Enum.Material
local V = Vector3.new
local DS = Track.DS
local onOtherPath = Road.covered
local spans = Road.spans
local SURFACES, between, finishing, inside, roofed = Common.SURFACES, Common.between, Common.finishing, Common.inside, Common.roofed

type Look = { [string]: any }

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

return { buildGates = buildGates, buildPaint = buildPaint, buildRamps = buildRamps, buildRoad = buildRoad, buildSigns = buildSigns, shoulder = shoulder }

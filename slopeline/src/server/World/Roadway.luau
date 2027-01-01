--!nonstrict
-- The road itself: slabs, shoulders, barriers, ramps, gates, signs and the paint on it.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Land = require(Shared.Land)
local Road = require(Shared.Road)
local Config = require(Shared.Config)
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

---------------------------------------------------------------- the edges of the alpine road

-- What stands along each edge of the pass road, by situation:
--   W steel guardrail   T larch rail in the villages   P stone parapet   J concrete barriers
--   A air fence before concrete, at the cornice   S straw bales before a parapet
--   N snow, cut sheer by the plough   R dry stone wall, C cast wall: they hold the hill up, and
--   written small they carry a fence for falling stones
--   B bridge railing   K tunnel step   H boards at the finish
-- { from, to, side, kind, height }. Later lines win; anywhere else is guardrail.
local EDGES: { { any } } = {
	{ 0, 420, -1, "T" }, { 0, 420, 1, "T" },
	{ 440, 610, 1, "N", 4.4 }, { 632, 806, 1, "R", 4.6 }, { 806, 905, 1, "N", 3.6 }, { 905, 1062, -1, "P" }, { 975, 1090, 1, "N", 5.4 },
	{ 1120, 1330, 1, "C", 5.4 }, { 1330, 1448, 1, "N", 4.6 }, { 1500, 1610, 1, "N", 5.8 }, { 1600, 1690, 1, "R", 5.2 }, { 1624, 1690, -1, "P" },
	{ 1690, 2170, -1, "K" }, { 1690, 2170, 1, "K" },
	{ 2170, 2240, -1, "R", 4 }, { 2300, 2452, -1, "N", 4.2 }, { 2560, 2700, -1, "N", 5.2 }, { 2745, 2812, -1, "N", 3.6 }, { 2950, 3090, 1, "J" },
	{ 3224, 3292, 1, "P" }, { 3292, 3575, -1, "A" }, { 3310, 3575, 1, "r", 5.6 }, { 3575, 3650, -1, "P" },
	{ 3612, 3990, -1, "c", 5.6 }, { 3672, 3992, 1, "A" }, { 3992, 4070, 1, "P" },
	{ 4260, 5160, -1, "J" }, { 4260, 5160, 1, "J" }, { 5160, 5500, -1, "P" }, { 5196, 5500, 1, "R", 3.4 },
	{ 5500, 6480, -1, "B" }, { 5500, 6480, 1, "B" }, { 6480, 6530, -1, "P" }, { 6480, 6530, 1, "P" },
	{ 6884, 7010, -1, "P" }, { 7560, 7922, -1, "P" }, { 7650, 7800, -1, "S" }, { 7610, 7905, 1, "r", 5 }, { 7990, 8400, -1, "R", 5 }, { 8030, 8420, 1, "P" }, { 8130, 8290, 1, "S" }, { 7922, 7972, -1, "P" },
	{ 8440, 9720, -1, "T" }, { 8440, 9720, 1, "T" },
}
local HOLDS = { R = true, C = true, r = true, c = true }

export type Verge = { kind: string, drain: number, high: number }
local drawn: { [string]: { [any]: { { [number]: Verge } } } } = {}

-- The whole edge of the road, worked out once: for every span of a path, what stands on its left
-- (-1) and right (1), how it drains (0 not at all, 1 a channel, 2 a channel and a kerb, or 3 where
-- a low painted kerb takes its place), and how high the wall or the banked snow is.
local function verges(course: any): { [any]: { { [number]: Verge } } }
	if drawn[course.id] then
		return drawn[course.id]
	end
	local ground = Land.forCourse(course, Land.Styles.Alpine)
	local out = {}
	for _, path in course.paths do
		local main = path == course.main
		local list = {}
		for n, span in spans(course, path) do
			local s = ((span[1] + span[2]) / 2 - 1) * DS
			local k = (span[1] + span[2]) // 2
			local pair = {}
			for side = -1, 1, 2 do
				local edge = path.P[k] + path.R[k] * (side * path.half[k])
				local function land(x: number): number
					local p = edge + path.R[k] * (side * x)
					return (ground(p.X, p.Z)) - p.Y
				end
				local kind, high = "W", 0
				if main then
					for _, e in EDGES do
						if e[3] == side and s >= e[1] and s < e[2] then
							kind, high = e[4], e[5] or 0
						end
					end
					if finishing(course, s) and s > course.startS + 200 then
						kind = "H"
					end
				else
					kind = "J"
				end
				local hill = land(8.5)
				local grain = math.noise(s / 46, side * 7.3, 1.9)
				if HOLDS[kind] then
					high = math.clamp(high * 0.72 + land(9.5) * 0.24 + grain * 0.8, 2.4, 6.4)
				elseif kind == "N" then
					high *= 1 + grain * 0.3
				elseif main and (kind == "W" or kind == "T") and s < 4010 then
					-- What the plough left behind the rail: less in the village, and melting further down.
					high = (if hill > 0.6 then 3.2 else 2.1) * (1 + grain * 0.7) * math.clamp((3560 - s) / 700, 0, 1)
					high = if s < 420 then math.max(grain * 3.4, 0) elseif s > 3100 then math.max(high, 0.3 + grain * 0.7, 0) else high
					if course.curvature[k] * side > 1 / 1200 then
						high = math.min(high, 1.9) -- you have to see round the inside of a bend
					end
				end
				for _, c in course.checkpoints do
					if main and math.abs(s - c) < 12 and not HOLDS[kind] then
						high = 0
						kind = if kind == "N" then "W" else kind
					end
				end
				-- Water runs off the hill, and is caught on that side.
				local drain = if not main or kind == "B" or kind == "K" or kind == "H" then 0 elseif kind == "T" then 2 elseif course.curvature[k] * side > 1 / 430 then 3 elseif hill > 0.4 or HOLDS[kind] then 1 else 0
				pair[side] = { kind = kind, drain = drain, high = math.clamp(high, 0, 9) }
			end
			list[n] = pair
		end
		out[path] = list
	end
	drawn[course.id] = out
	return out
end

-- The same as text, for the clients to draw from: three letters for each edge of each span.
local function told(list: { { [number]: Verge } }): string
	local out = {}
	for n, pair in list do
		local text = ""
		for side = -1, 1, 2 do
			text ..= pair[side].kind .. pair[side].drain .. string.char(48 + math.floor(pair[side].high * 8 + 0.5))
		end
		out[n] = text
	end
	return table.concat(out)
end

local TARMAC = rgb(86, 87, 88) -- older than the coast's, greyed by salt and sun
local STONE, CAST, GALV, LARCH = rgb(125, 127, 129), rgb(150, 148, 142), rgb(150, 156, 161), rgb(118, 100, 84)

-- Seen from far off, and on machines that cannot draw the real thing: a few plain boxes, hidden by
-- the client where it has drawn the edge itself.
local function edging(bucket: Instance, own: (BasePart) -> (), verge: Verge, snow: boolean, open: boolean, i: number, n: number, side: number, edge: CFrame, el: number, bend: number, fall: number)
	local kind, high = verge.kind, verge.high
	local function box(w: number, h: number, x: number, y: number, color: Color3, material: Enum.Material, long: number?, shadow: boolean?): BasePart
		local p = part(bucket, V(w, h, long or el), edge * CFrame.new(side * x, y, 0), color, material, { shadow = shadow == true })
		own(p)
		return p
	end
	if kind == "H" then -- the printed boards that stand here are Arena's
		box(0.4, 3.6, 0.65, 1.9, rgb(52, 58, 62), M.SmoothPlastic)
		return
	elseif kind == "K" then
		box(3.4, 1.6, 1.7, 0, CAST, M.Concrete)
		return
	elseif kind == "B" then
		box(1.6, 2.4, 0.8, -0.55, CAST, M.Concrete)
		box(0.34, 0.34, 0.62, 3.55, GALV, M.Metal)
		box(0.24, 2.9, 0.62, 2.1, GALV, M.Metal, 0.24)
		return
	elseif kind == "N" then
		-- At its ends the bank runs out down to the road (`fall`: 1 onwards, -1 backwards)
		local p = box(8, high + 3, 4.2, 0, rgb(214, 218, 222), M.Snow, el + bend * 8)
		-- Its face leans back a little, no two lengths alike
		local crest = high * (0.92 + (n * 7 % 5) * 0.04)
		local lean = CFrame.Angles(-fall * math.atan2(crest, el), 0, -side * (0.13 + (n * 3 % 4) * 0.03))
		p.CFrame = edge * CFrame.new(side * (0.5 + crest * 0.12), if fall == 0 then crest else crest / 2, 0) * lean * CFrame.new(side * 4, -(high + 3) / 2, 0)
		box(0.9, 1.1, 0.3, 0, rgb(142, 137, 129), M.Snow)
		return
	elseif HOLDS[kind] then
		box(1.4, high + 1, 1.1 + high * 0.08, (high - 1) / 2, if kind == "R" or kind == "r" then STONE else CAST, if kind == "R" or kind == "r" then M.Slate else M.Concrete, el + bend, true)
		box(7, 2, 5.4, high - 1.1, if snow then Kit.Snow else rgb(104, 106, 82), if snow then M.Snow else M.Ground, el + bend * 8)
		return
	end
	if kind == "W" then
		box(0.35, 1.16, 0.4, 2.3, GALV, M.Metal)
		box(0.34, 4.4, 0.8, 0.5, GALV, M.Metal, 0.48)
	elseif kind == "T" then
		box(0.8, 0.8, 0.62, 2.36, LARCH, M.Wood)
		box(0.34, 4.4, 1.05, 0.5, GALV, M.Metal, 0.48)
	elseif kind == "P" or kind == "S" then
		box(1.5, 3.4, 1, 1.05, STONE, M.Slate, nil, true)
	else
		box(0.9, 3.1, 0.75, 1.1, CAST, M.Concrete, nil, true)
	end
	if kind == "A" then
		box(0.7, 3.6, 0.4, 1.9, if n % 3 == 0 then rgb(150, 62, 54) else rgb(214, 210, 200), M.Fabric)
	elseif kind == "S" then
		box(1.5, 3.1, 0.3, 1.5, rgb(156, 143, 98), M.Fabric)
	end
	if open and kind == "T" then
		-- The pavement of a village is no stand-in: it stays, up to the back of the drawn kerb and a
		-- hair below the squares laid beside it. The lay-by on the pass has paving of its own.
		local s = (i - 1) * DS
		if side == 1 or s < 392 or s >= 416 then
			part(bucket, V(11.6, 5, el + bend * 11.6), edge * CFrame.new(side * 6.2, -2.45, 0), rgb(128, 126, 122), M.Cobblestone, { shadow = false })
		end
	elseif open then
		box(6, 5, 4 + (if kind == "W" then 0.3 else 0), (if high > 0.8 then high * 0.7 else -0.5) - 2.5, if snow then Kit.Snow else rgb(112, 106, 90), if snow then M.Snow else M.Ground, el + bend * 6)
	end
end

-- The other courses: boards at the finish, padded concrete on the outside of a cliff bend, a kerb
-- in a tunnel, a low wall anywhere else.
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
	if theme ~= "Neon" then
		part(bucket, V(1.2, 2.6, el), edge * CFrame.new(side * 0.5, 1.2, 0), look.rail, M.Concrete, { tag = "Wall" })
		part(bucket, V(1.7, 0.4, el), edge * CFrame.new(side * 0.5, 2.6, 0), look.accent, M.SmoothPlastic, { shadow = false })
	else
		part(bucket, V(1, 2.2, el), edge * CFrame.new(side * 0.4, 1, 0), look.rail, M.Metal, { tag = "Wall" })
		part(bucket, V(0.4, 0.3, el), edge * CFrame.new(side * 0.4, 2.3, 0), if side == 1 then look.accent else look.line, M.Neon, { shadow = false })
	end
end

-- The strip between tarmac and hillside, so the road sits on land instead of in a trench.
local function shoulder(bucket: Instance, course: any, path: any, i: number, side: number, edge: CFrame, el: number, bend: number)
	local s = (i - 1) * DS
	if course.def.theme == "Neon" or path ~= course.main or roofed(course, s) or inside(course, s, "bridge") or inside(course, s, "boardwalk") then
		return
	end
	local town = inside(course, s, "town")
	local wide = if town then 11 else 6
	part(bucket, V(wide, 5, el + bend * wide), edge * CFrame.new(side * (1 + wide / 2), if town then -2.4 else -3, 0), if town then rgb(150, 148, 146) else rgb(166, 142, 106), if town then M.Cobblestone else M.Ground, { shadow = false })
	if town then -- kerbstone
		part(bucket, V(0.7, 0.5, el), edge * CFrame.new(side * 2.4, 0.2, 0), rgb(120, 120, 122), M.Concrete, { shadow = false })
	end
end

-- Where a side road parts from the pass road or comes back, riders are held apart a little before
-- there is room for a barrier. A low kerb fills the strip that neither of them can ride on.
local function islands(course: any, parent: Instance)
	local main, own, WIDE = course.main, Config.Ride.RiderHalfWidth, 8.6
	for _, branch in course.branches do
		local mid = (branch.i0 + branch.i1) // 2
		local side = math.sign((branch.P[mid] - main.P[mid]):Dot(main.R[mid]))
		-- How wide it is, measured square to the pass road, which the side road leaves at an angle
		local function strip(i: number): number
			local apart = (branch.P[i] - main.P[i]):Dot(main.R[i]) * side
			return apart - (main.half[i] - own) - (branch.half[i] - own) / branch.T[i]:Dot(main.T[i])
		end
		for way = -1, 1, 2 do
			local function corner(width: number, out: number): Vector3
				local i = mid
				while strip(i + way) > width do
					i += way
				end
				local s = (i - 1 + way * (strip(i) - width) / (strip(i) - strip(i + way))) * DS
				return Track.point(main, s, side * (Track.halfAt(main, s) - own + out), -0.05).Position
			end
			local tip, a, b = corner(0, 0), corner(WIDE, 0), corner(WIDE, WIDE)
			local along = (a - tip).Unit
			local up = (b - a):Cross(along).Unit
			local cf = CFrame.fromMatrix((tip + b) / 2, up, along:Cross(up), along)
			part(Kit.model(parent, "Road"), V(1, WIDE, (a - tip).Magnitude), cf, rgb(214, 210, 200), M.Concrete, { shape = "Wedge", shadow = false })
		end
	end
end

local function buildRoad(course: any, look: Look, parent: Instance)
	local bucket: Model = nil :: any
	local alpine = course.def.theme == "Alpine"
	local plan = if alpine then verges(course) else nil
	local tarmac = if alpine then TARMAC else look.road
	for k, path in course.paths do
		if plan then
			parent:SetAttribute(`Verge{k}`, told(plan[path]))
		end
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
				swappable(part(bucket, V(half * 2, 4, len + over), mid * CFrame.new(0, -2 - sink, 0), surf[1] or tarmac, surf[2], { collide = true, shadow = false }))
				if n % 2 == 0 and path == course.main then
					swappable(part(bucket, V(0.7, 0.1, math.min(len * 0.7, 14)), mid * CFrame.new(0, 0.03, 0), look.line, M.SmoothPlastic, { shadow = false }))
				end
			end
			for _, side in { -1, 1 } do
				local ea, eb = a + path.R[i] * (side * path.half[i]), b + path.R[j] * (side * path.half[j])
				-- Where the pass road and a side road part, one of them always has an edge
				local margin = if alpine and path == course.main then -1.4 else 0.5
				if not (onOtherPath(course, path, i, ea, margin) or onOtherPath(course, path, j, eb, margin)) and not Track.isGap(path, (i - 0.5) * DS) then
					local edge = between(ea, eb, u)
					local el = (eb - ea).Magnitude + 0.2
					swappable(part(bucket, V(0.6, 0.1, el), edge * CFrame.new(-side * 1.6, 0.04, 0), look.line, M.SmoothPlastic, { shadow = false }))
					if plan then
						local list, fall = plan[path], 0
						local verge = list[n][side]
						for way = -1, 1, 2 do
							local other = list[n + way]
							if other and other[side].kind ~= "N" and not HOLDS[other[side].kind] then
								fall = way
							end
						end
						edging(bucket, function(p)
							p:SetAttribute("Edge", true)
							swappable(p)
						end, verge, Land.snowy(course, edge.Y), path == course.main and not roofed(course, (i - 1) * DS), i, n, side, edge, el, bend, fall)
					else
						barrier(bucket, course, look, path, i, n, side, edge, el)
						shoulder(bucket, course, path, i, side, edge, el, bend)
					end
				end
			end
		end
	end
	if alpine then
		islands(course, parent)
	end
end

local function buildRamps(course: any, look: Look, parent: Instance)
	local alpine = course.def.theme == "Alpine"
	local hazard = if alpine then rgb(214, 176, 64) else Kit.Hi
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
			local deck = if r.kind == "roller" then (SURFACES[course.surface[Track.split(r.path, r.s0)]][1] or (if alpine then TARMAC else look.road)) elseif alpine then rgb(150, 134, 112) else rgb(186, 140, 92)
			part(model, V(w, 1.2, len), cf * CFrame.new(0, -0.58, 0), deck, if r.kind == "roller" then M.Asphalt else M.WoodPlanks, { collide = true })
			if r.kind ~= "roller" then
				local tall = math.max(r.height * ((k + 0.5) / steps) ^ 1.5, 0.3)
				for _, side in { -1, 1 } do
					part(model, V(0.5, tall, len), Track.point(r.path, (s0 + s1) / 2, r.lat + side * (w / 2 - 0.3), tall / 2 - 0.4), if alpine then rgb(104, 92, 78) else rgb(120, 84, 54), M.Wood)
				end
				if k % 2 == 1 then
					part(model, V(w * 0.5, 0.08, 1.4), cf * CFrame.new(0, 0.05, 0), hazard, M.SmoothPlastic, { shadow = false })
				end
			else
				if k == 2 or k == 9 then
					part(model, V(w, 0.08, 1.2), cf * CFrame.new(0, 0.06, 0), hazard, M.SmoothPlastic, { shadow = false })
				end
			end
		end
		if r.kind ~= "roller" then
			part(model, V(r.half * 2 - 1.5, 0.3, 0.7), Track.point(r.path, r.s0 + r.len, r.lat, r.height + 0.05), if alpine then rgb(190, 66, 46) else rgb(255, 107, 74), if alpine then M.SmoothPlastic else M.Neon, { shadow = false })
			for _, side in { -1, 1 } do
				local at = r.lat + side * (r.half + 1)
				if math.abs(at) < Track.halfAt(r.path, r.s0) - 0.5 then
					part(model, V(0.3, 7, 0.3), Track.point(r.path, r.s0 + r.len, at, 3.5), Kit.Chalk, M.Metal)
					part(model, V(2.6, 1.6, 0.1), Track.point(r.path, r.s0 + r.len, at + side * 1.4, 6.2), hazard, M.Fabric)
				end
			end
		end
	end
end

-- A gate over the pass road: aluminium truss on weighted feet, and a cloth banner laced to it.
local function gantry(course: any, model: Model, cf: CFrame, s: number, text: string, color: Color3, ink: Color3, tall: number)
	local bridge = inside(course, s, "bridge", 20)
	local half = Track.halfAt(course.main, s) + (if bridge then 2 else 3.7)
	local function truss(at: CFrame, long: number)
		local n = math.max(math.round(long / 19.2), 1)
		local scale = long / n / 19.2
		for k = 0, n - 1 do
			local m = Kit.model_of(model, "Truss", at * CFrame.new(k * long / n, 0, 0), scale, 0, 2)
			part(m, V(long / n, 1.1, 1.1), at * CFrame.new((k + 0.5) * long / n, 0, 0), GALV, M.Metal)
		end
	end
	for _, side in { -1, 1 } do
		local foot = cf * CFrame.new(side * half, 0, 0)
		if bridge then
			part(model, V(3.4, 0.5, 2.6), foot * CFrame.new(-side * 0.6, -0.5, 0), GALV, M.Metal)
		else
			local m = Kit.model_of(model, "GateFoot", foot * CFrame.new(0, -0.35, 0), 0.8, 0)
			part(m, V(4, 1.6, 4), foot * CFrame.new(0, 0.4, 0), CAST, M.Concrete)
		end
		truss(foot * CFrame.new(0, -0.3, 0) * CFrame.Angles(0, 0, math.pi / 2), tall + 1.3)
	end
	truss(cf * CFrame.new(-half - 1, tall, 0), half * 2 + 2)
	local wide = half * 1.44
	local banner = part(model, V(wide, 4.2, 0.12), cf * CFrame.new(0, tall - 0.2, 1.2), color, M.Fabric, { shadow = false })
	Kit.text(banner, Enum.NormalId.Back, text, ink, 0.62)
	for _, y in { -2.2, 1.8 } do -- the hems it is laced by
		part(model, V(wide + 0.5, 0.16, 0.18), cf * CFrame.new(0, tall + y, 1.2), rgb(190, 192, 190), M.Fabric, { shadow = false })
	end
	-- The same on the way out, plain, so the gate is not a bare frame from below
	part(model, V(wide, 4.2, 0.12), cf * CFrame.new(0, tall - 0.2, -1.2), color:Lerp(rgb(20, 22, 24), 0.25), M.Fabric, { shadow = false })
end

local function arch(course: any, look: Look, parent: Instance, s: number, text: string, color: Color3, ink: Color3, tall: number)
	local model = Kit.model(parent, "Gate")
	local half = Track.halfAt(course.main, s) + 3
	local base = Track.point(course.main, s)
	-- Gates stand plumb even where the road is banked.
	local flat = V(base.LookVector.X, 0, base.LookVector.Z).Unit
	local cf = CFrame.lookAt(base.Position, base.Position + flat)
	if course.def.theme == "Alpine" then
		gantry(course, model, cf, s, text, color, ink, tall)
		return model, cf, half
	end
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
	local alpine = course.def.theme == "Alpine"
	local white = look.line
	local tiles = spans(course, course.main)
	local function spanAt(s: number): string
		for n, span in tiles do
			if s < (span[2] - 1) * DS then
				return Road.key(course, course.main, n)
			end
		end
		return ""
	end
	-- Flat on the road at (s, lat), turned by `turn`. White paint on the pass road is drawn again by
	-- the client, worn and exactly on the surface: `mark` says as what, or nothing for a plain strip.
	local function strip(s: number, lat: number, w: number, len: number, color: Color3, turn: number?, mark: string?): BasePart
		if count % 90 == 0 then
			model = Kit.model(parent, "Paint")
		end
		count += 1
		local p = part(model, V(w, 0.1, len), Track.point(course.main, s, lat, 0.05) * CFrame.Angles(0, turn or 0, 0), color, M.SmoothPlastic, { shadow = false })
		if alpine and color == white then
			p:SetAttribute("Span", spanAt(s))
			p:SetAttribute("Mark", mark or "")
			p:AddTag("Road")
		end
		return p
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
		strip(s, lat, 0.9, 8, color, nil, tostring(bend))
		if bend == 0 then
			for _, side in { -1, 1 } do
				strip(s + 4.4, lat + side * 1, 0.9, 3.8, color, side * 0.62, "-")
			end
		else
			strip(s + 5, lat + bend * 1.3, 0.9, 3.8, color, -bend * 0.85, "-")
			for _, way in { -1, 1 } do
				local a = 0.85 + way * 0.7
				strip(s + 6.25 - 1.3 * math.cos(a), lat + bend * (2.73 - 1.3 * math.sin(a)), 0.8, 3, color, -bend * a, "-")
			end
		end
	end
	local main = course.main
	-- Bends: painted warnings on the way in, red and white kerbs on the inside (the pass road has
	-- its own, at the bends that need them).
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
			if tight > 1 / 520 and s - 215 > course.startS + 36 and paintable(course, s - 215, s - 185) then -- clear of the word at the start
				word("SLOW", s - 212, 0, 1.25, 4, white)
			end
		end
		if math.abs(k) > 1 / 560 and course.def.theme == "Coastal" and paintable(course, s, s + 8) then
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
						strip(back, r.lat + side * r.half * 0.38, 1.1, r.half * 0.95, if alpine then white else Kit.Hi, side * 0.95)
					end
				end
			end
		end
	end
	-- Tar repairs, square-cut and darker.
	local rng = Random.new(#course.id * 13 + 1)
	local at = 140
	while at < course.finishS - 120 do
		local long, w = rng:NextNumber(5, 13), rng:NextNumber(2.4, 5)
		if course.def.theme ~= "Neon" and paintable(course, at - long, at + long) then
			local lat, age = rng:NextNumber(-0.7, 0.7), rng:NextNumber(0.1, 0.6)
			local patch = strip(at, lat * Track.halfAt(main, at), w, long, if alpine then TARMAC:Lerp(rgb(68, 69, 72), age) else look.road:Lerp(rgb(112, 112, 114), age))
			patch.Material = M.Asphalt
			-- The client's own road surface has its repairs drawn in, so these go when it comes.
			patch:SetAttribute("Span", spanAt(at))
			patch:SetAttribute("Patch", true)
			patch:AddTag("Road")
		end
		at += rng:NextNumber(60, 190)
	end
	-- Start: the word, and four boxes behind the line. Finish: the word on the way in.
	local chalk = if alpine then white else Kit.Chalk
	word("START", course.startS + 22, 0, 1.3, 2.6, chalk)
	for box = 0, 3 do
		local lat = (box - 1.5) * Track.halfAt(main, course.startS) * 0.42
		strip(course.startS + 3, lat, 5, 0.6, chalk)
		for _, x in { -2.3, 2.3 } do
			strip(course.startS - 2, lat + x, 0.5, 9, chalk)
		end
	end
	word("FINISH", course.finishS - 40, 0, 1.4, 4.4, chalk)
	for _, side in if alpine then {} else { -1, 1 } do
		for k = 0, 7 do
			strip(course.finishS - 74 + k * 8, side * (Track.halfAt(main, course.finishS) - 1), 1.8, 8, if k % 2 == 0 then rgb(196, 52, 46) else Kit.Chalk)
		end
	end
	for _, c in course.checkpoints do
		if c ~= course.finishS then
			local half = Track.halfAt(main, c)
			strip(c - 3, 0, half * 2 - 3.8, 0.6, chalk)
			strip(c + 3, 0, half * 2 - 3.8, 0.6, chalk)
			for _, side in { -1, 1 } do -- teeth pointing the way
				for k = 0, 2 do
					strip(c - 9 - k * 5, side * (half - 3.6 - k * 0.2), 0.8, 4, if alpine then white else look.accent, side * 0.6)
				end
			end
		end
	end
end

local function buildGates(course: any, look: Look, parent: Instance)
	local quiet = course.def.theme == "Alpine"
	local chalk, slate, spruce = rgb(226, 223, 214), rgb(62, 98, 122), rgb(64, 94, 78)
	local start = arch(course, look, parent, course.startS + 14, course.def.name, if quiet then spruce else Kit.Hi, if quiet then chalk else Kit.Ink, 22)
	checker(start, course, course.startS + 8)
	for k, s in course.checkpoints do
		if s == course.finishS then
			-- On the Kettle the arch that Arena sets carries the word, so there is no second banner under it.
			local gate = if quiet then Kit.model(parent, "Gate") else arch(course, look, parent, s, "Finish", Kit.Chalk, Kit.Ink, 24)
			checker(gate, course, s - 6)
			checker(gate, course, s)
		else
			local gate = arch(course, look, parent, s, `Checkpoint {k}`, if quiet then slate else look.accent, if quiet then chalk else Kit.Ink, 19)
			local half = Track.halfAt(course.main, s)
			part(gate, V(half * 2 - (if quiet then 3.8 else 0), 0.1, 1.6), Track.point(course.main, s, 0, 0.05), if quiet then rgb(78, 118, 142) else look.accent, M.SmoothPlastic, { shadow = false })
		end
	end
end

-- The signs of the pass road, as they stand in the Alps: red chevrons round the bends, triangles
-- before them, boards with names. What stands behind a wall or a snowbank stands higher.
local function passSigns(course: any, parent: Instance)
	local plan = verges(course)[course.main]
	local tiles = spans(course, course.main)
	local model: Model = nil :: any
	local count = 0
	local posts: { string } = {} -- told to the clients, who set marker poles along the same edges
	local chalk, red, blue, brown, white = rgb(224, 221, 212), rgb(158, 51, 41), rgb(34, 72, 120), rgb(96, 66, 44), rgb(232, 230, 222)
	-- A place for a sign `out` past the edge, looking at whoever comes down the road. Nil if taken.
	local function spot(s: number, side: number, out: number): (CFrame?, number)
		if roofed(course, s, 20) or finishing(course, s) then
			return nil, 0
		end
		local base = 0
		for n, span in tiles do
			if s < (span[2] - 1) * DS then
				local verge = plan[n][side]
				local kind = verge.kind
				base = if HOLDS[kind] then verge.high - 1.4 elseif kind == "A" then 1.1 elseif kind == "B" then 0.9 elseif kind == "N" then verge.high - 2 else math.max(verge.high - 2, 0.1)
				break
			end
		end
		local at = Track.point(course.main, s, side * (Track.halfAt(course.main, s) + out), base).Position
		if onOtherPath(course, course.main, (Track.split(course.main, s)), at - V(0, base, 0), 7) then
			return nil, 0
		end
		if count % 12 == 0 then
			model = Kit.model(parent, "Signs")
		end
		count += 1
		table.insert(posts, (if side < 0 then "L" else "R") .. math.floor(s + 0.5))
		local back = Track.point(course.main, math.max(s - 50, 1)).Position
		return CFrame.lookAt(at, V(back.X, at.Y, back.Z)), if Land.snowy(course, at.Y) then 1 else 0
	end
	local function post(m: Model, cf: CFrame, x: number, top: number)
		part(m, V(0.26, top + 3, 0.26), cf * CFrame.new(x, top / 2 - 1.5, 0.25), GALV, M.Metal, { shadow = false })
	end
	local function bend(s: number, side: number, way: number)
		local cf, snow = spot(s, side, 4.2)
		if not cf then
			return
		end
		local m = Kit.model_of(model, "BendSign", cf, 1, 0, (if way > 0 then 1 else 2) + snow * 2)
		part(m, V(4.9, 4.6, 0.1), cf * CFrame.new(0, 5.4, 0), chalk, M.Metal)
		for _, half in { -1, 1 } do -- the sign faces the rider, so left and right swap
			part(m, V(3.2, 1.2, 0.06), cf * CFrame.new(way * 0.1, 5.4 + half * 0.95, -0.08) * CFrame.Angles(0, 0, way * half * math.rad(42)), red, M.Metal, { shadow = false })
		end
		post(m, cf, 0, 7.4)
	end
	local KINDS = { right = 1, left = 3, wind = 5, steep = 7, ice = 9, works = 11, rocks = 13 }
	local function warn(s: number, side: number, kind: string)
		local cf, snow = spot(s, side, 4.4)
		if cf then
			local m = Kit.model_of(model, "WarnSign", cf, 1, 0, KINDS[kind] + snow)
			for _, half in { -1, 1 } do
				local turn = CFrame.Angles(0, -half * math.pi / 2, 0) -- both halves highest in the middle
				part(m, V(0.12, 5, 2.9), cf * CFrame.new(half * 1.45, 8.3, 0) * turn, red, M.Metal, { shape = "Wedge", shadow = false })
				part(m, V(0.12, 3.1, 1.8), cf * CFrame.new(half * 0.9, 7.9, -0.05) * turn, white, M.Metal, { shape = "Wedge", shadow = false })
			end
			post(m, cf, 0, 10)
		end
	end
	-- A board with words, w by 4.6 or 3.4, on two posts
	local function board(s: number, side: number, large: boolean, text: string, plate: Color3, ink: Color3)
		local w, h = if large then 12 else 7, if large then 4.6 else 3.4
		local cf, snow = spot(s, side, 1.6 + w / 2)
		if cf then
			local at = cf * CFrame.new(0, 4.6 + h / 2, 0)
			local m = Kit.model_of(model, "SignFrame", at, 1, 0, (if large then 1 else 3) + snow)
			for _, x in { -w * 0.34, w * 0.34 } do
				part(m, V(0.4, h + 12, 0.4), at * CFrame.new(x, -6, 0.42), GALV, M.Metal, { shadow = false })
			end
			part(model, V(w, h, 0.12), at, plate, M.SmoothPlastic)
			part(model, V(w - 0.3, h - 0.3, 0.04), at * CFrame.new(0, 0, -0.07), ink, M.SmoothPlastic, { shadow = false })
			local face = part(model, V(w - 0.5, h - 0.5, 0.04), at * CFrame.new(0, 0, -0.1), plate, M.SmoothPlastic, { shadow = false })
			Kit.text(face, Enum.NormalId.Front, text, ink, 0.6)
		end
	end
	local s, straight = 200, true
	while s < course.finishS - 80 do
		local k = course.curvature[(Track.split(course.main, s))]
		if math.abs(k) > 1 / 620 then
			local tight = inside(course, s, "switchback")
			if straight then
				warn(s - 120, 1, if tight and s < 3400 or s > 7540 and s < 7700 then "wind" elseif k > 0 then "right" else "left")
			end
			straight = false
			bend(s, if k > 0 then -1 else 1, if k > 0 then 1 else -1)
			s += if tight then 40 else 60
		else
			straight = true
			s += 24
		end
	end
	for m = 1, math.floor(course.finishS / 1000) do
		local at = m * 1000
		for _, side in { 1, -1 } do -- an old stone, where it would not be snowed under
			local cf, snow = spot(at, side, 2.9)
			if cf then
				local stone = Kit.model_of(model, "KmStone", cf * CFrame.new(0, -0.4, 0), 1.7, 0, 1 + snow)
				part(stone, V(2.8, 6, 1.9), cf * CFrame.new(0, 2.6, 0), STONE, M.Granite)
				Kit.text(part(model, V(2.2, 1.7, 0.05), cf * CFrame.new(0, 4.1, -1.08), chalk, M.SmoothPlastic, { shadow = false }), Enum.NormalId.Front, `{m}`, rgb(40, 42, 46), 0.86)
				break
			end
		end
	end
	board(446, 1, true, "Unterkettel 9 km", blue, white)
	board(1330, -1, false, "1420 m", brown, white)
	board(3190, 1, true, "The Cornice", brown, white)
	board(5230, 1, false, "Viewpoint", brown, white)
	board(5452, 1, true, "Kettle Gorge", brown, white)
	board(6560, 1, false, "The Alm", brown, white)
	board(8424, 1, true, "Unterkettel", white, rgb(30, 32, 36))
	for _, left in { 1000, 500, 250 } do
		for _, side in { -1, 1 } do
			board(course.finishS - left, side, false, `Finish {left} m`, rgb(44, 66, 56), white)
		end
	end
	for _, z in course.zones do
		if z.kind == "tunnel" or z.kind == "gallery" then
			board(z.s0 - 130, 1, true, `{if z.kind == "tunnel" then "Kettle Tunnel" else "Gallery"} {math.floor((z.s1 - z.s0) / 10) * 10} m`, blue, white)
		end
	end
	for _, branch in course.branches do
		local bs = (branch.i0 - 1) * DS
		local side = if (branch.P[branch.i0 + 40] - course.main.P[branch.i0 + 40]):Dot(course.main.R[branch.i0 + 40]) > 0 then 1 else -1
		board(bs - 60, side, true, if side > 0 then `{branch.name}  >` else `<  {branch.name}`, white, rgb(30, 32, 36))
	end
	warn(520, -1, "ice")
	warn(2200, -1, "ice")
	warn(2790, 1, "works")
	warn(3262, 1, "rocks")
	warn(3590, -1, "rocks")
	warn(7380, 1, "steep")
	warn(7595, 1, "rocks")
	parent:SetAttribute("Signposts", table.concat(posts, " "))
end

-- Chevrons on the outside of corners, warnings before them, distances, names of side roads.
local function buildSigns(course: any, look: Look, parent: Instance)
	if course.def.theme == "Alpine" then
		passSigns(course, parent)
		return
	end
	local model: Model = nil :: any
	local steel = rgb(120, 126, 134)
	-- The city has no ground for a sign to stand on, nor has a viaduct, so there a plate holds it to the edge of the deck.
	-- It is long enough for the near leg of a wide sign, which is turned to the rider.
	local function hold(s: number, side: number, out: number)
		if course.def.theme == "Neon" or inside(course, s, "bridge") then
			part(model, V(out + 1.4, 0.5, 4), Track.point(course.main, s, side * (Track.halfAt(course.main, s) + out / 2 - 0.4), -1.2), steel, M.Metal, { shadow = false })
		end
	end
	-- A place for a sign beside the road, looking back at whoever is coming. Nil if taken.
	local function spot(s: number, side: number, out: number, up: number): CFrame?
		if roofed(course, s, 20) or finishing(course, s) then
			return nil
		end
		local at = Track.point(course.main, s, side * (Track.halfAt(course.main, s) + out), up).Position
		if onOtherPath(course, course.main, (Track.split(course.main, s)), at - V(0, up, 0), 9) then
			return nil
		end
		hold(s, side, out)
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
		hold(bs - 40, side, 7)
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
			local cf = spot(z.s0 + 90, -1, 7, 6) -- some begin at a gate, which would hide it
			if cf then
				sign(model, cf, 9, 3.4, "Viewpoint", rgb(110, 74, 44), Kit.Chalk, 10)
			end
		elseif z.kind == "switchback" then
			warning(z.s0 - 60, -1, nil, "STEEP")
		end
	end
end

return { buildGates = buildGates, buildPaint = buildPaint, buildRamps = buildRamps, buildRoad = buildRoad, buildSigns = buildSigns, shoulder = shoulder, verges = verges }

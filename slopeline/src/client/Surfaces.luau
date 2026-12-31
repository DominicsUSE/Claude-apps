--!nonstrict
-- The road up close. The server builds it from boxes; near the camera those are hidden and
-- replaced by smooth strips that follow the true curve and carry real surface maps:
-- asphalt, worn paint, cracks and stains, and in the rain a wet film, puddles and water
-- running downhill. Walls and rails gather dirt and rust. If Roblox will not allow meshes
-- or images, the boxes stay and nothing is lost.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Courses = require(Shared.Courses)
local Road = require(Shared.Road)
local Track = require(Shared.Track)
local Land = require(Shared.Land)
local Gfx = require(script.Parent.Gfx)
local Mood = require(script.Parent.Mood)
local Paint = require(script.Parent.Paint)
local Shapes = require(script.Parent.Shapes)
local State = require(script.Parent.State)

local Surfaces = {}

local DS = Track.DS
local GROUP = 72 -- studs of road in one mesh, or a little more
local TILE = { asphalt = 9, line = 7, wear = 173, puddle = 47, runoff = 10 }

export type Group = {
	path: any,
	spans: { { number } }, -- { first, last, number }
	at: Vector3,
	keys: { string },
	roofed: boolean,
	d: number,
	busy: boolean?, -- being made
	cold: boolean, -- salted, and wet from the snow
	laid: number, -- which season's paving this is
	fresh: boolean, -- and whether it begins here
	rest: number?, -- when to try again, after Roblox had no room for it
	road: BasePart?,
	film: BasePart?,
	stained: boolean?, -- wears its stains and repairs
	parts: { BasePart },
	flow: { any }?,
	drawn: { BasePart }?, -- boxes of white paint that this stretch has drawn itself
}
-- What stands along one edge of the road, from one distance to another; `high` holds a height
-- for the middle of every span.
type Run = { kind: string, drain: number, s0: number, s1: number, high: { { number } }, before: Run?, after: Run? }

local folder: Folder = nil :: any
local course: any = nil
local groups: { Group } = {}
local swapped: { [string]: boolean } = {} -- spans whose boxes are hidden
local boxes: { [string]: { BasePart } } = {}
local signs: { [string]: { BasePart } } = {} -- the same for paint: arrows, words, grid boxes
local tar: Color3?, chalk: Color3? = nil, nil
local runs: { [any]: { [number]: { Run } } } = {} -- the edges of the alpine road, once the server has told
local ground: any = nil -- how high the land lies at x, z
local walls: { [BasePart]: { Texture } } = {}
local making, trip = 0, 0
local nextLook, nextWall, nextFlow = 0, 0, 0

Surfaces.live = 0 -- stretches of road shown in detail
Surfaces.flowing = 0
Surfaces.dirty = 0

---------------------------------------------------------------- shapes of a stretch

local function rowsOf(path: any, i: number, j: number, left: (half: number) -> number, right: (half: number) -> number): { { any } }
	local rows = {}
	for k = i, j do
		local s = (k - 1) * DS
		local half = path.half[k]
		table.insert(rows, { CFrame.fromMatrix(path.P[k], path.R[k], path.U[k], -path.T[k]), left(half), right(half), s })
	end
	return rows
end

local function whole(group: Group): { { any } }
	local first, last = group.spans[1][1], group.spans[#group.spans][2]
	return rowsOf(group.path, first, last, function(h)
		return -h
	end, function(h)
		return h
	end)
end

-- Is an edge of this span clear of any other road?
local function clear(path: any, span: { number }, side: number, margin: number): boolean
	local i, j = span[1], span[2]
	return not (Road.covered(course, path, i, path.P[i] + path.R[i] * (side * path.half[i]), margin) or Road.covered(course, path, j, path.P[j] + path.R[j] * (side * path.half[j]), margin))
end

-- Has this span an edge of its own there, with a line and a rail? Where two roads part or meet their
-- edges run together: the pass road keeps its own until the other has truly left it (the server
-- does the same with its boxes).
local function edged(path: any, span: { number }, side: number): boolean
	return clear(path, span, side, if path == course.main and course.def.theme == "Alpine" then -1.4 else 0.5)
end

-- How sharply the road bends near a distance.
local function bendAt(path: any, s: number): number
	if path ~= course.main then
		return 0
	end
	local most = 0
	for ahead = -30, 90, 30 do
		local k = course.curvature[(Track.split(path, math.clamp(s + ahead, 8, course.length - 8)))]
		most = if math.abs(k) > math.abs(most) then k else most
	end
	return most
end

-- Paint: a line along each edge that is not over another road, and down the middle dashes, or on
-- a pass road an unbroken line where nobody can see far enough to overtake.
local function lines(group: Group, lift: number): any
	local path, shape = group.path, nil
	local alpine = course.def.theme == "Alpine"
	for _, span in group.spans do
		local i, j, n = span[1], span[2], span[3]
		for side = -1, 1, 2 do
			if edged(path, span, side) then
				shape = Shapes.ribbon(rowsOf(path, i, j, function(h)
					return side * (h - 1.6) - 0.3
				end, function(h)
					return side * (h - 1.6) + 0.3
				end), 1, TILE.line, lift, 0, shape)
			end
		end
		if path ~= course.main then
			continue
		end
		local s0, s1 = (i - 1) * DS, (j - 1) * DS
		if not alpine then
			if n % 2 == 0 then
				local mid, long = (s0 + s1) / 2, math.min((s1 - s0) * 0.7, 14) / 2
				local rows = {}
				for k = -2, 2 do
					local s = mid + long * k / 2
					table.insert(rows, { Track.point(path, s), -0.35, 0.35, s })
				end
				shape = Shapes.ribbon(rows, 1, TILE.line, lift, 0, shape)
			end
		elseif math.abs(bendAt(path, (s0 + s1) / 2)) > 1 / 650 then
			shape = Shapes.ribbon(rowsOf(path, i, j, function()
				return -0.26
			end, function()
				return 0.26
			end), 1, TILE.line, lift, 0, shape)
		else
			for k = s0 // 30, s1 // 30 do
				local d0, d1 = math.max(k * 30, s0), math.min(k * 30 + 12, s1)
				if d1 - d0 > 0.5 then
					local rows = {}
					for q = 0, 3 do
						local s = d0 + (d1 - d0) * q / 3
						table.insert(rows, { Track.point(path, s), -0.26, 0.26, s })
					end
					shape = Shapes.ribbon(rows, 1, TILE.line, lift, 0, shape)
				end
			end
		end
	end
	return shape
end

-- An arrow as they are painted for people at speed, long drawn out: { right, on } from its middle.
local AHEAD = { { -0.42, -6 }, { 0.42, -6 }, { 0.42, 1.2 }, { -0.42, 1.2 }, { -1.75, 1.2 }, { 1.75, 1.2 }, { 0, 7 }, { 0, 7 } }
local TURN = { { -0.42, -6 }, { 0.42, -6 }, { 0.42, 0.9 }, { -0.42, 1.8 }, { -0.42, 1.8 }, { 0.42, 0.9 }, { 1.5, 2.9 }, { 1.5, 4.6 }, { 1.5, 0.9 }, { 4.1, 3.75 }, { 4.1, 3.75 }, { 1.5, 6.6 } }

-- The marks the server set on this stretch as boxes, drawn on the true surface in worn paint.
local function marks(group: Group, rows: { { any } }, lift: number, into: any): any
	local list = {}
	local function flat(p: Vector3): (Vector3, Vector3)
		local near, best = rows[1][1], math.huge
		for _, row in rows do
			local d = (row[1].Position - p).Magnitude
			if d < best then
				near, best = row[1], d
			end
		end
		return p - near.UpVector * ((p - near.Position):Dot(near.UpVector) - lift), near.UpVector
	end
	for _, key in group.keys do
		for _, box in signs[key] or {} do
			table.insert(list, box)
			into = into or Shapes.new()
			local kind = box:GetAttribute("Mark")
			local x, z = box.Size.X / 2, box.Size.Z / 2
			if kind == "" then
				local outline = {}
				local n = math.ceil(z / 2)
				for k = 0, n - 1 do
					local z0, z1 = -z + 2 * z * k / n, -z + 2 * z * (k + 1) / n
					for _, q in { { -x, z0 }, { x, z0 }, { x, z1 }, { -x, z1 } } do
						table.insert(outline, q)
					end
				end
				Shapes.glyph(into, box.CFrame, outline, TILE.line, flat)
			elseif kind == "0" then
				Shapes.glyph(into, box.CFrame, AHEAD, TILE.line, flat)
			elseif kind == "1" or kind == "-1" then
				local outline = {}
				for k, q in TURN do
					outline[k] = { q[1] * tonumber(kind) :: number, q[2] }
				end
				Shapes.glyph(into, box.CFrame, outline, TILE.line, flat)
			end
		end
	end
	group.drawn = list
	return into
end

-- Rows for a mark on the road from s0 to s1. `lat` says where its middle runs, `wide` its half
-- width, `v0` to `v1` is what it shows of the sheet of wear, and a `fine` one thins out at its ends.
local function mark(path: any, s0: number, s1: number, step: number, lat: (u: number) -> number, wide: number, v0: number, v1: number, fine: boolean?): { { any } }
	local rows = {}
	local n = math.max(math.ceil((s1 - s0) / step), 1)
	for k = 0, n do
		local u = k / n
		local s, x = s0 + (s1 - s0) * u, lat(u)
		local w = if fine then wide * math.min(0.2 + u * 5, 0.2 + (1 - u) * 5, 1) else wide
		rows[k + 1] = { Track.point(path, s), x - w, x + w, v0 + (v1 - v0) * u }
	end
	return rows
end

local BITUMEN, RUBBER, CRACK, SPOT = { 0.728, 0.762 }, { 0.773, 0.837 }, { 0.852, 0.888 }, { 0.9, 0.99 } -- where they lie on the sheet
local WEB, FRESH, WET, OIL, GRIT = 0, 1, 2, 3, 4 -- which fifth of the spots

-- Everything years and weather did to this stretch: wheel tracks and dust, or salt in winter;
-- seams of bitumen where strips of tarmac meet, repairs with sealed edges, a crack now and then,
-- tyre marks before bends, meltwater from the banks. All placed by chance that belongs to the
-- place, so nothing comes round again.
local function worn(group: Group, rows: { { any } }, lift: number): any
	local path, theme = group.path, course.def.theme
	local first, last = rows[1][4], rows[#rows][4]
	local shape = Shapes.new()
	local base = {}
	for k, row in rows do
		base[k] = { row[1], row[2], row[3], row[4] / TILE.wear + (if path ~= course.main then 0.37 else 0) }
	end
	local u0 = if group.cold then 0.364 else 0.004
	Shapes.wear(shape, base, u0, u0 + 0.352, lift, 4)
	if theme == "Neon" then
		return shape
	end
	local lot = Shapes.lot
	local place = math.floor(first / 11)
	local half = path.half[group.spans[1][1]]
	local over = lift + 0.006
	local function band(list: { { any } }, sheet: { number }, high: number?)
		Shapes.wear(shape, list, sheet[1], sheet[2], over + (high or 0))
	end
	local function seal(s: number, x0: number, x1: number)
		Shapes.seam(shape, Track.point(path, s), x0, x1, BITUMEN[1], BITUMEN[2], over + 0.004)
	end
	-- The seam between the two strips the road was laid in, a little off the painted middle
	if lot(place // 20, 3) < 0.45 then
		band(mark(path, first, last, 9, function(u)
			return 0.95 + math.noise((first + (last - first) * u) / 23, 4.4) * 0.35
		end, 0.055, first / 7, last / 7), BITUMEN)
	end
	-- Sealed cracks, mostly by the edges
	for side = -1, 1, 2 do
		if lot(place, side + 5) < 0.5 then
			local s0 = first + lot(place, side + 6) * 30
			local long = 14 + lot(place, side + 7) * 34
			local x = side * (half - 4.4 - lot(place, side + 8) * 4)
			band(mark(path, s0, math.min(s0 + long, last), 3, function(u)
				return x + math.noise((s0 + long * u) / 5.3, x) * 1.5
			end, 0.085, s0 / 9, (s0 + long) / 9, true), BITUMEN)
		end
	end
	if lot(place, 10) < 0.42 then -- and one still open
		local s0, x = first + lot(place, 11) * 40, (lot(place, 12) - 0.5) * half * 1.5
		local v = lot(place, 13)
		band(mark(path, s0, s0 + 22, 6, function(u)
			return x + math.noise(u * 2, x) * 2.4
		end, 0.55, v, v + 0.5), CRACK)
	end
	-- Repairs: a square of newer tarmac, its edges sealed
	if lot(place, 20) < 0.55 then
		local s0 = first + 6 + lot(place, 21) * 36
		local long, wide = 6 + lot(place, 22) * 17, 1.9 + lot(place, 23) * 3.2
		local x = (if lot(place, 24) < 0.5 then -1 else 1) * (half * 0.2 + lot(place, 25) * half * 0.45)
		band(mark(path, s0, s0 + long, 5, function()
			return x
		end, wide, (FRESH + 0.12) / 5, (FRESH + 0.88) / 5), { SPOT[1] + 0.01, SPOT[2] - 0.01 })
		for way = -1, 1, 2 do
			band(mark(path, s0 - 0.1, s0 + long + 0.1, 6, function()
				return x + way * wide
			end, 0.1, s0 / 7, (s0 + long) / 7), BITUMEN, 0.004)
		end
		seal(s0, x - wide, x + wide)
		seal(s0 + long, x - wide, x + wide)
	end
	-- Where one season's paving met the next, right across the road
	if path == course.main and (if theme == "Alpine" then group.fresh else place % 3 == 0 and not group.roofed) then
		seal(first + 1, -half + 1.4, half - 1.4)
	end
	-- Cracks the frost has drawn across a lane or the whole road, long since sealed
	if theme == "Alpine" and not group.roofed then
		for k = 1, if first < 4300 then 2 else 1 do
			if lot(place, 100 + k) < 0.5 then
				local x0 = if lot(place, 103 + k) < 0.4 then -half + 0.6 else (lot(place, 106 + k) - 0.75) * half * 0.9
				local x1 = math.min(x0 + half * (0.7 + lot(place, 109 + k) * 1.3), half - 0.6)
				Shapes.seam(shape, Track.point(path, first + 6 + (k - 1 + lot(place, 112 + k)) * 32), x0, x1, BITUMEN[1], BITUMEN[2], over + 0.002, 1.1)
			end
		end
	end
	-- Rubber: two dark curved lines, sliding out before a bend
	local bend = bendAt(path, last + 50)
	local before = bendAt(path, first - 40)
	local skids = if math.abs(bend) > 1 / 700 and math.abs(before) < 1 / 700 then 2 elseif math.abs(bend) > 1 / 620 then 1 else 0
	for k = 1, skids do
		local s0, long = first + lot(place, 30 + k) * 34, 26 + lot(place, 34 + k) * 40
		local way = if bend > 0 then -1 else 1
		local x = (lot(place, 38 + k) - 0.55) * half * 0.9
		local gauge = 1.15 + lot(place, 42 + k) * 0.3
		local swing = 1 + lot(place, 46 + k) * 4.5
		for side = -1, 1, 2 do
			band(mark(path, s0, s0 + long, 4, function(u)
				return x + side * gauge + way * swing * u ^ 2.2
			end, 0.27, 0, 1), RUBBER, 0.002 * k)
		end
	end
	-- Oil, a web of cracks, grit
	for k = 1, 3 do
		if lot(place, 50 + k) < 0.34 then
			local kind = if k == 1 then OIL elseif k == 2 then WEB else GRIT
			local s0, x = first + lot(place, 54 + k) * 60, (lot(place, 58 + k) - 0.5) * half * 1.7
			local size = 1.3 + lot(place, 62 + k) * (if k == 1 then 1 else 2.2)
			band(mark(path, s0, s0 + size * 2.1, 4, function()
				return x
			end, size, (kind + 0.04) / 5, (kind + 0.96) / 5), SPOT, 0.003)
		end
	end
	-- Meltwater creeping out from the snow at the edge
	if theme == "Alpine" and not group.roofed and path == course.main and first < 4300 then
		for side = -1, 1, 2 do
			for k = 1, 3 do
				if lot(place, side * 3 + 70 + k) < 0.55 then
					local s0, long = first + lot(place, side * 3 + 80 + k) * 60, 9 + lot(place, side + 90 + k) * 24
					local wide = 1.6 + lot(place, side + 96 + k) * 2.6
					local x = side * (half - 0.7 - wide * 0.55)
					band(mark(path, s0, s0 + long, 6, function(u)
						return x - side * u * 1.6
					end, wide, (WET + 0.02) / 5, (WET + 0.98) / 5), SPOT, 0.0015)
				end
			end
		end
	end
	return shape
end

---------------------------------------------------------------- the edges of the pass road

-- Reads the text the server wrote about a path: three letters for each edge of each span.
local function learn(path: any, text: string)
	local own: { [number]: { Run } } = { [-1] = {}, [1] = {} }
	for n, span in Road.spans(course, path) do
		local s0, s1 = (span[1] - 1) * DS, (span[2] - 1) * DS
		for side = -1, 1, 2 do
			local at = (n - 1) * 6 + (if side < 0 then 0 else 3)
			local kind, drain, high = string.sub(text, at + 1, at + 1), tonumber(string.sub(text, at + 2, at + 2)) or 0, (string.byte(text, at + 3) - 48) / 8
			if not edged(path, span, side) then
				kind, drain, high = "-", 0, 0
			end
			local list = own[side]
			local run = list[#list]
			if not run or run.kind ~= kind or run.drain ~= drain then
				run = { kind = kind, drain = drain, s0 = s0, s1 = s1, high = {} }
				table.insert(list, run)
			end
			run.s1 = s1
			table.insert(run.high, { (s0 + s1) / 2, high })
		end
	end
	for _, list in own do
		for k, run in list do
			run.before, run.after = list[k - 1], list[k + 1]
		end
	end
	runs[path] = own
end

-- What a run is, as far as its neighbours care: a wall that holds the hill, a bank of snow, a rail
-- on posts, something else that stands on its own, or nothing.
local FAMILY = { R = "wall", C = "wall", N = "bank", W = "rail", T = "poles", ["-"] = "none" }
local function family(run: Run?): string
	return if run then FAMILY[string.upper(run.kind)] or "solid" else "none"
end

local RAIL = 3.15 -- a wall comes down to this where a rail is bolted to it
local SLOPE = 15 -- how far a bank runs out over the rail before it

-- How high a run is at a distance: even from span to span, and brought together with what stands
-- before and after it, so that no wall or bank ends in a step.
local function heights(run: Run): (s: number) -> number
	local list = run.high
	local own = family(run)
	local function joint(next_: Run?, raw: number, theirs: number?): (number, number) -- the height there, and over how far it is reached
		local kind = family(next_)
		if kind == "none" then
			return if own == "wall" then 1.1 else 0, 9
		elseif kind == own or (own == "wall" and kind == "bank") or (own == "bank" and kind == "wall") then
			return (raw + theirs :: number) / 2, 7
		elseif own == "wall" then
			return if (next_ :: Run).kind == "K" then raw else RAIL, 10
		elseif own == "bank" then
			return RAIL + 0.3, 9
		elseif kind == "wall" or kind == "bank" then
			return raw, 7
		end
		return 0, 7
	end
	local h0, f0 = joint(run.before, list[1][2], run.before and run.before.high[#run.before.high][2])
	local h1, f1 = joint(run.after, list[#list][2], run.after and run.after.high[1][2])
	return function(s)
		if s < run.s0 or s > run.s1 then -- only banks are asked for more than their own length
			local u = math.clamp(1 - (if s < run.s0 then run.s0 - s else s - run.s1) / SLOPE, 0, 1)
			return (if s < run.s0 then h0 else h1) * u * u * (3 - 2 * u)
		end
		local a = list[1]
		local h = list[#list][2]
		for k, b in list do
			if s <= b[1] then
				local t = if b == a then 0 else (s - a[1]) / (b[1] - a[1])
				h = a[2] + (b[2] - a[2]) * t
				break
			end
			a = b
		end
		local u, v = math.clamp((s - run.s0) / f0, 0, 1), math.clamp((run.s1 - s) / f1, 0, 1)
		h = h0 + (h - h0) * u * u * (3 - 2 * u)
		return h1 + (h - h1) * v * v * (3 - 2 * v)
	end
end

local ROUGH, SNOWY, TURF = 0x857C6A, 0xDFE4E9, 0x787A55
local AIR = { 0x96463C, 0xD8D3C6, 0xD8D3C6 }

-- A mesh to be made: its shape, its name, what it is made of, and how it looks on it.
type Job = { shape: any, name: string, material: Enum.Material?, skin: string?, tint: Color3?, color: Color3?, clear: number?, shadow: boolean? }

-- Where the server has set signs along the main road: { side, distance }.
local signposts: { { number } }? = nil
local function posts(): { { number } }
	if not signposts then
		local told = (workspace:FindFirstChild("World") or workspace):FindFirstChild(course.id)
		local text = told and told:GetAttribute("Signposts")
		if type(text) ~= "string" then
			return {}
		end
		local list = {}
		for side, s in string.gmatch(text, "([LR])(%d+)") do
			table.insert(list, { if side == "L" then -1 else 1, tonumber(s) :: number })
		end
		signposts = list
	end
	return signposts :: any
end

-- One shape of each material for everything beside this stretch.
local function beside(group: Group): { Job }
	local path = group.path
	local own = runs[path]
	local out = {}
	if not own then
		return out
	end
	local steel, stone, cast, wood, white, cloth, snow, earth = Shapes.new(), Shapes.new(), Shapes.new(), Shapes.new(), Shapes.new(), Shapes.new(), Shapes.new(), Shapes.new()
	local g0, g1 = (group.spans[1][1] - 1) * DS, (group.spans[#group.spans][2] - 1) * DS
	local white_ = Land.snowy(course, group.at.Y)
	local soil = if white_ then SNOWY elseif g0 < 4000 then ROUGH else TURF
	for _, zone in course.zones do
		for _, s in { zone.s0 + 38, zone.s1 - 42 } do -- where the deck comes off its abutments
			if zone.kind == "bridge" and course.def.theme == "Alpine" and path == course.main and s >= g0 and s < g1 then
				local cf = Track.point(path, s)
				Shapes.joint(steel, cast, { p = cf.Position, out = cf.RightVector, up = cf.UpVector, on = cf.LookVector, s = s } :: any, Track.halfAt(path, s) + 0.1)
			end
		end
	end
	for side = -1, 1, 2 do
		local known: { [number]: any } = {}
		local function at(s: number): any
			local e = known[s]
			if not e then
				local cf = Track.point(path, s)
				local right = cf.RightVector
				e = { p = cf.Position + right * (side * Track.halfAt(path, s)), out = right * side, up = cf.UpVector, on = cf.LookVector, s = s }
				known[s] = e
			end
			return e
		end
		local function land(e: any, x: number): number
			local p = e.p + e.out * x
			return (ground(p.X, p.Z)) - p.Y
		end
		for _, run in own[side] do
			local a, b = math.max(run.s0, g0), math.min(run.s1, g1)
			local was, next_ = family(run.before), family(run.after)
			if run.kind == "N" then -- a bank runs out in a slope, over the rail beside it
				a = math.max(run.s0 - (if was == "wall" or was == "none" then 0 else SLOPE), g0)
				b = math.min(run.s1 + (if next_ == "wall" or next_ == "none" then 0 else SLOPE), g1)
			end
			local netted = run.kind == "r" or run.kind == "c" -- walls with a fence for falling stones on top
			local kind = string.upper(run.kind)
			if b - a < 0.5 or kind == "-" then
				continue
			end
			local first, final = a == run.s0, b == run.s1
			local bend = math.abs(bendAt(path, (a + b) / 2)) > 1 / 700
			local wall = kind == "R" or kind == "C"
			local tall = heights(run)
			if run.kind == "N" and path == course.main then -- dug away around the signs
				local full = tall
				tall = function(s)
					local h = full(s)
					for _, d in posts() do
						if d[1] == side and math.abs(d[2] - s) < 7 then
							local u = 1 - math.abs(d[2] - s) / 7
							h *= 1 - 0.42 * u * u * (3 - 2 * u)
						end
					end
					return h
				end
			end
			local cold = a < 3300 and path == course.main and not group.roofed
			local own0, own1 = math.max(run.s0, g0), math.min(run.s1, g1)
			if run.drain == 3 and own1 > own0 then
				Shapes.apex(cast, at, own0, own1, side)
			elseif run.drain > 0 and own1 > own0 then
				Shapes.gutter(cast, steel, at, own0, own1, side, run.drain, if cold then 0.6 else 0.2)
			end
			if kind == "W" then
				local END = { none = "dip", bank = "on", wall = "shoe", solid = "shoe", poles = "shoe" }
				Shapes.beam(steel, white, at, a, b, side, bend or cold, first and END[was] or nil, final and END[next_] or nil)
			elseif kind == "T" then
				Shapes.poles(wood, steel, white, at, a, b, side, first, final)
			elseif kind == "P" or kind == "S" then
				local function top(): number
					return 2.55
				end
				-- Behind bales the wall steps back to make room for them
				local function base(s: number): any
					local e = at(s)
					local room = if kind == "S" then math.clamp(math.min(s - run.s0, run.s1 - s) / 9, 0, 1) else 0
					return { p = e.p + e.out * (room * room * (3 - 2 * room) * 1.6), out = e.out, up = e.up, on = e.on, s = s }
				end
				Shapes.masonry(stone, base, a, b, { x = 0.3, long = 1.7, high = 0.74, lean = 0.02, hue = 0x93918B, seed = side * 7 + 3, rough = 0.2, tall = top })
				Shapes.masonry(stone, function(s)
					local e = base(s)
					return { p = e.p + e.out * 1.7, out = -e.out, up = e.up, on = e.on, s = s }
				end, a, b, { x = 0, long = 2, high = 0.86, lean = 0.02, hue = 0x8E8C86, seed = side * 7 + 31, rough = 0.2, tall = top })
				Shapes.coping(stone, base, a, b, 0.18, 1.86, 0.34, 3.4, top, 0, 0x95948F, side + 13)
				if kind == "S" then
					Shapes.bales(cloth, at, math.max(a, run.s0 + 8), math.min(b, run.s1 - 8), side)
				end
				-- A pillar where the wall ends, and none where bales or more wall carry on
				for _, e in { if first and string.upper(if run.before then run.before.kind else "-") ~= "S" and (not run.before or run.before.kind ~= "P") then a + 0.95 else -1, if final and (not run.after or (run.after.kind ~= "S" and run.after.kind ~= "P")) then b - 0.95 else -1 } do
					if e >= 0 and kind == "P" then
						Shapes.pier(stone, at(e), 0.16, 2.14, 3.2, 0x93918B, side + e // 1)
					end
				end
			elseif kind == "J" or kind == "A" then
				Shapes.jersey(cast, white, at, a, b, side)
				if kind == "A" then
					Shapes.airfence(cloth, at, a, b, side, AIR)
				end
			elseif kind == "B" then
				Shapes.railing(cast, steel, white, at, a, b, side)
			elseif kind == "K" then
				Shapes.step(cast, white, at, a, b, side)
			elseif wall then
				-- Weep holes let the hill's water out, and leave a stain under each
				local function damp(s: number, y: number): number
					local k = math.floor(s / 7.4 + 0.5)
					local hole = 1.35 + (k % 2) * 1.1
					local x = math.abs(s - k * 7.4) + math.noise(y, k) * 0.3
					return math.clamp(1 - x / 0.85, 0, 1) * (if y < hole then 0.85 else 0) * Shapes.lot(k, side + 70)
				end
				if kind == "R" then
					Shapes.masonry(stone, at, a, b, { x = 0.42, long = 1.95, high = 0.92, lean = 0.13, hue = 0x8C8D8D, seed = side * 5 + 1, rough = 0.26, tall = tall, damp = damp })
					Shapes.coping(stone, at, a, b, 0.3, 1.9, 0.36, 3.1, tall, 0.13, 0x8E8E8B, side + 17)
				else
					Shapes.cast(cast, at, a, b, side, 0.4, 0.1, tall, damp)
				end
				for k = math.ceil(a / 7.4), math.floor(b / 7.4) do
					local hole = 1.35 + (k % 2) * 1.1
					if tall(k * 7.4) > hole + 0.6 then
						Shapes.brick(cast, at(k * 7.4), 0.36 + hole * 0.13, 0.36 + hole * 0.13, hole, hole + 0.3, -0.15, 0.15, Shapes.ink(0x26282A, 0.7), "f")
						Shapes.brick(cast, at(k * 7.4), 0.24 + hole * 0.13, 0.5 + hole * 0.13, hole - 0.09, hole, -0.2, 0.2, Shapes.ink(0x8A8A86, 0.9), "ftulr")
					end
				end
				for j, s in { a, b } do -- the end of the wall, where one can see it
					if (if j == 1 then first and was ~= "wall" and was ~= "bank" else final and next_ ~= "wall" and next_ ~= "bank") then
						if kind == "R" then
							Shapes.pier(stone, at(if j == 1 then s + 0.9 else s - 0.9), 0.34, 2.3, tall(s) + 0.15, 0x8C8D8D, side * 3 + j)
						else
							Shapes.brick(cast, at(s), 0.4, 2, -1.6, tall(s) - 0.02, 0, 0, Shapes.ink(0x97958F, 0.8), if j == 1 then "l" else "r")
						end
					end
				end
				-- What lies behind the wall stops in front of the mouth of a tunnel, and does not follow it in
				local mouth0, mouth1 = first and run.before ~= nil and run.before.kind == "K", final and run.after ~= nil and run.after.kind == "K"
				local function opens(there: string, mouth: boolean): boolean
					return there ~= "wall" and there ~= "bank" and not mouth
				end
				Shapes.backfill(if white_ then snow else earth, at, if mouth0 then a + 3 else a, if mouth1 then b - 10 else b, function(s)
					return 1.5 + tall(s) * 0.13
				end, tall, land, if white_ then SNOWY else TURF, first and opens(was, mouth0), final and opens(next_, mouth1))
				if netted then
					Shapes.net(steel, at, a, b, side, 1.7, function(s)
						return tall(s) + 0.25
					end, 6.5)
				end
				if white_ then
					Shapes.capping(snow, at, a, b, side, 0.36 + tall((a + b) / 2) * 0.12, 1.9 + tall((a + b) / 2) * 0.12, function(s)
						return tall(s) + (if kind == "R" then 0.34 else 0)
					end, 0.55)
				end
			elseif kind == "N" then
				-- Where a rail goes on from it, the end of the bank lies over the end of the rail
				Shapes.plough(snow, at, a, b, side, tall, land, function(s)
					local over = 0
					for _, end_ in { if was == "rail" then run.s0 else -99, if next_ == "rail" then run.s1 else -99 } do
						local u = math.clamp(1 - math.abs(s - end_) / 9, 0, 1)
						over = math.max(over, u * u * (3 - 2 * u))
					end
					return 0.12 - over * 0.85, over
				end)
			end
			if white_ and cold and kind ~= "T" and kind ~= "K" then
				for k = math.ceil(own0 / 53.3), math.ceil(own1 / 53.3) - 1 do
					local s = k * 53.3
					for _, d in posts() do -- not in front of a sign
						s = if d[1] == side and math.abs(d[2] - s) < 7 then d[2] - 7 else s
					end
					local x, y = 1.55, tall(s)
					if wall then
						x += y * 0.13
					elseif kind == "P" or kind == "J" or kind == "A" then
						x, y = 2.3, 0
					elseif kind == "N" then
						x = 1.5
					end
					Shapes.snowpole(white, at(s), x, y - 1.5, 8.6 + Shapes.lot(k, side) * 1.2, (Shapes.lot(k, side + 4) - 0.5) * 0.09)
				end
			end
			if wall or kind == "N" or kind == "B" or kind == "K" or kind == "H" or group.roofed or path ~= course.main then
				continue
			end
			if white_ and (kind == "W" or kind == "P") then
				local rail = kind == "W"
				local c0, c1 = a, b
				if rail then -- none where a rail turns down into the ground
					c0 = if first and was == "none" then a + Shapes.BAY else a
					c1 = if final and next_ == "none" then b - Shapes.BAY else b
				end
				if c1 - c0 > 2 then
					Shapes.capping(snow, at, c0, c1, side, if rail then 0.22 else 0.24, if rail then 0.98 else 1.8, function()
						return if rail then 2.84 else 2.9
					end, if rail then 0.24 else 0.4)
				end
			end
			if kind == "T" then
				continue -- paved, by the server
			end
			Shapes.verge(earth, at, a, b, side, if run.drain == 2 then 0.42 elseif run.drain > 0 then 0.1 elseif kind == "W" then 0 else 0.4, land, soil)
			if kind == "W" then
				-- Banked snow stops short where there is none left to speak of
				local s = a
				while s < b do
					local e = s
					while e < b and tall(math.min(e + 4, b)) > 0.12 do
						e = math.min(e + 4, b)
					end
					if e > s then
						Shapes.plough(snow, at, s, e, side, tall, land, function()
							return 1.3, 0
						end)
					end
					s = math.max(e, s) + 4
				end
			end
		end
	end
	for _, m in { { steel, "rail", Enum.Material.Metal, 0.3 }, { stone, "masonry", Enum.Material.Slate, 0.16 }, { cast, "concrete", Enum.Material.Concrete, 0.12 }, { wood, "timber", Enum.Material.Wood, 0.14 }, { white, "marker", Enum.Material.SmoothPlastic, 1 }, { cloth, "padding", Enum.Material.Fabric, 0.3 }, { snow, "bank", Enum.Material.Snow, 0.1 }, { earth, "verge", Enum.Material.Ground, 0.1 } } do
		local shape: any = m[1]
		if #shape.f > 0 then
			shape.weave = m[4]
			table.insert(out, { shape = shape, name = m[2], material = m[3], shadow = m[2] ~= "verge" and m[2] ~= "marker" } :: any)
		end
	end
	return out
end

---------------------------------------------------------------- building and removing

local function hide(key: string, on: boolean)
	swapped[key] = on or nil
	for _, p in boxes[key] or {} do
		p.Transparency = if on then 1 else 0
	end
end

local function drop(group: Group)
	for _, key in group.keys do
		hide(key, false)
	end
	for _, p in group.parts do
		p:Destroy()
	end
	if group.flow then
		for _, layer in group.flow do
			layer.part:Destroy()
			Shapes.close(layer.mesh)
		end
		group.flow = nil
	end
	for _, p in group.drawn or {} do
		p.Transparency = 0
	end
	group.drawn = nil
	table.clear(group.parts)
	if group.road then
		Surfaces.live -= 1
	end
	group.road, group.film, group.stained = nil, nil, nil
end

-- Whoever shows the part dresses it in its map then, in case that was painted again meanwhile.
local function put(shape: any, skinName: string, keep: boolean?): (BasePart?, any?, { number }?)
	local part, offset, mesh, uvs = Shapes.bake(shape, keep, not keep)
	if not part then
		return nil
	end
	part.Name = skinName
	part.CFrame = CFrame.new(offset)
	part.Material = Enum.Material.Asphalt
	part.CastShadow = false
	return part, mesh, uvs
end

-- The boxes are painted darker and bluer than stone, to look right flat. The maps bring their
-- own shadows between the stones, so the colour goes most of the way to real asphalt, and is
-- raised because the maps are drawn light enough to be tinted.
local STONE = Color3.fromRGB(116, 113, 110)
local function tinted(box: Color3): Color3
	local c = box:Lerp(STONE, 0.6)
	return Color3.new(math.min(c.R / 0.68, 1), math.min(c.G / 0.68, 1), math.min(c.B / 0.68, 1))
end

-- Sand and grit lying along each edge of the coast road: in over the tarmac by a wandering
-- amount, heaped behind the rail. Not where the edge is a bridge, a wall, or another road.
local function banks(group: Group): { Job }
	local out = {}
	local path = group.path
	if path ~= course.main or course.def.theme ~= "Coastal" then
		return out
	end
	for side = -1, 1, 2 do
		local shape = nil
		for _, span in group.spans do
			local s = (span[1] - 1) * DS
			local bare = false
			for _, zone in course.zones do
				local kind = zone.kind
				bare = bare or ((kind == "bridge" or kind == "boardwalk" or kind == "gallery" or kind == "tunnel" or kind == "town") and s > zone.s0 - 30 and s < zone.s1 + 10)
			end
			if not bare and clear(path, span, side, 3) then
				shape = Shapes.bank(whole({ path = path, spans = { span } } :: any), side, 0.3, 1.6, 8, shape)
			end
		end
		if shape then
			table.insert(out, { shape = shape, name = "bank", material = Enum.Material.Ground, color = Color3.fromRGB(176, 152, 114) } :: any)
		end
	end
	return out
end

-- The pass road was paved in lengths, and each has greyed in its own time.
local function aged(group: Group): Color3
	if course.def.theme ~= "Alpine" then
		return tinted(tar :: Color3)
	end
	local old = Shapes.lot(group.laid, 1.7)
	return Color3.fromRGB(80, 80, 82):Lerp(Color3.fromRGB(104, 103, 100), old):Lerp(Color3.new(1, 1, 1), 0.34)
end

-- Makes all the meshes of a stretch at once. Roblox takes its time over each, and a fast rider
-- would be past before they were done one after another. Nil if any of them fails.
local function bake(jobs: { Job }): { BasePart }?
	local made: { BasePart }, left = {}, #jobs
	for k, job in jobs do
		task.spawn(function()
			local ok, why = pcall(function()
				if job.skin then
					local part = put(job.shape, job.skin)
					if part then
						part.Transparency = job.clear or 0
						made[k] = part
					end
					return
				end
				local part, offset = Shapes.bake(job.shape, false, true)
				if part then
					part.CFrame = CFrame.new(offset)
					part.Material = job.material :: Enum.Material
					part.Color = job.color or Color3.new(1, 1, 1)
					part.CastShadow = job.shadow == true
					part.Name = job.name
					made[k] = part
				end
			end)
			if not ok then
				warn("Slopeline road surface: " .. tostring(why))
			end
			left -= 1
		end)
	end
	while left > 0 do
		task.wait()
	end
	for k in jobs do
		if not made[k] then
			for _, p in made do
				p:Destroy()
			end
			return nil
		end
	end
	return made
end

local function build(group: Group)
	local mine = trip
	local sink = if group.path ~= course.main then -0.1 else 0
	local rows = whole(group)
	local jobs: { Job } = {
		{ shape = Shapes.ribbon(rows, 4, TILE.asphalt, sink, 4), name = "asphalt", skin = "asphalt", tint = aged(group) },
		{ shape = Shapes.ribbon(rows, 4, TILE.puddle, sink + 0.08, 0), name = "puddle", skin = "puddle", clear = 1 },
	}
	local paint = marks(group, rows, sink + 0.065, lines(group, sink + 0.06))
	if paint then
		table.insert(jobs, { shape = paint, name = "line", skin = "line", tint = chalk })
	end
	local stained = Gfx.q.wear and Paint.skin("wear") ~= nil
	if stained then
		table.insert(jobs, { shape = worn(group, rows, sink + 0.035), name = "wear", skin = "wear" })
	end
	table.move(banks(group), 1, 2, #jobs + 1, jobs)
	table.move(beside(group), 1, 9, #jobs + 1, jobs)
	local made = if mine == trip then bake(jobs) else nil
	if not made then
		group.rest = os.clock() + 4
		return
	elseif mine ~= trip then -- the course changed while Roblox was working
		for _, p in made do
			p:Destroy()
		end
		return
	end
	for k, p in made do
		if jobs[k].skin then
			Paint.dress(p, jobs[k].skin, jobs[k].tint)
		end
		p.Parent = folder
	end
	group.parts, group.road, group.film, group.stained = made, made[1], made[2], stained
	Surfaces.live += 1
	for _, key in group.keys do
		hide(key, true)
	end
	for _, p in group.drawn or {} do
		p.Transparency = 1
	end
end

-- Lays stains and repairs over a stretch that was made without them.
local function stain(group: Group)
	local part = put(worn(group, whole(group), (if group.path ~= course.main then -0.1 else 0) + 0.035), "wear")
	if not part then
		group.rest = os.clock() + 4
	elseif not group.road or not Gfx.q.wear then -- gone, or not wanted any more
		part:Destroy()
	else
		Paint.dress(part, "wear")
		part.Parent = folder
		table.insert(group.parts, part)
		group.stained = true
	end
end

---------------------------------------------------------------- water running downhill

local PERIOD = 1.3 -- seconds a layer travels before it starts again, unseen

local function startFlow(group: Group)
	local mine = trip
	local rows = whole(group)
	local layers = {}
	for k = 1, 2 do
		local shape = Shapes.ribbon(rows, 3, TILE.runoff, (if group.path ~= course.main then -0.1 else 0) + 0.09 + k * 0.01, 0)
		-- Which way water would run at each point, in the road's own directions.
		local flow = {}
		for r, row in rows do
			local cf: CFrame = row[1]
			local across, along = -cf.RightVector.Y, -cf.LookVector.Y
			for _ = 0, 3 do
				table.insert(flow, Vector2.new(across, along))
			end
		end
		local base = table.clone(shape.t)
		local part, mesh, uvs = put(shape, "runoff", true)
		if not part or not mesh or mine ~= trip then
			if part then
				part:Destroy()
			end
			if mesh then
				Shapes.close(mesh)
			end
			group.rest = os.clock() + 10
			for _, layer in layers do
				layer.part:Destroy()
				Shapes.close(layer.mesh)
			end
			return
		end
		part.Transparency = 1
		Paint.dress(part, "runoff")
		part.Parent = folder
		layers[k] = { part = part, mesh = mesh, uvs = uvs, base = base, flow = flow }
	end
	group.flow = layers
end

-- Two copies of the ripples slide along the slope and take turns: each fades out before it
-- has stretched too far and starts again while the other covers for it, so no loop shows.
function Surfaces.flowAt(now: number, layer: number): (number, number)
	local phase = (now / PERIOD + layer * 0.5) % 1
	return phase, 1 - math.abs(phase * 2 - 1)
end

local function runFlow(now: number, wet: number)
	for _, group in groups do
		local flow = group.flow
		if flow then
			for k, layer in flow do
				local phase, weight = Surfaces.flowAt(now, k)
				layer.part.Transparency = 1 - weight * wet
				local carry = phase * PERIOD * 34 / TILE.runoff
				for v, id in layer.uvs do
					layer.mesh:SetUV(id, layer.base[v] - layer.flow[v] * carry)
				end
			end
		end
	end
end

---------------------------------------------------------------- walls

local SIDES = { Enum.NormalId.Left, Enum.NormalId.Right }
local ENDS = { Enum.NormalId.Front, Enum.NormalId.Back }

local function soil(wall: BasePart, maps: { [string]: any }, metal: boolean)
	local list = {}
	local size, at = wall.Size, wall.Position
	-- No two walls show the same stretch of dirt.
	local a, b = math.noise(at.X / 7.3, at.Y / 5.1, at.Z / 7.7) * 90, math.noise(at.Z / 3.1, at.X / 3.7, 4.4) * 90
	local function on(face: Enum.NormalId)
		local t = Instance.new("Texture")
		t.Face = face
		t.ColorMapContent = maps.ColorMap
		-- Only the colour may be set from a game's own scripts; roughness and normals are for plugins.
		t.StudsPerTileU = if metal then 9 else 22
		t.StudsPerTileV = if metal then 9 else math.clamp(size.Y, 8, 40)
		t.OffsetStudsU, t.OffsetStudsV = a, if metal then b else 0
		t.Transparency = 0.1 + math.abs(b) / 90 * 0.45
		t.Parent = wall
		table.insert(list, t)
	end
	for _, face in SIDES do
		on(face)
	end
	if math.min(size.X, size.Z) > 6 then
		for _, face in ENDS do
			on(face)
		end
	end
	walls[wall] = list
end

local function clean(wall: BasePart)
	for _, t in walls[wall] do
		t:Destroy()
	end
	walls[wall] = nil
end

local function lookAtWalls(eye: Vector3)
	local most = Gfx.q.walls
	local picked: { { any } } = {}
	if most > 0 then
		for _, wall in CollectionService:GetTagged("Wall") do
			local d = (wall.Position - eye).Magnitude - wall.Size.Magnitude / 2
			if d < 190 then
				table.insert(picked, { wall, d })
			end
		end
		table.sort(picked, function(a, b)
			return a[2] < b[2]
		end)
	end
	local keep = {}
	for k = 1, math.min(most, #picked) do
		keep[picked[k][1]] = true
	end
	for wall in walls do
		if not keep[wall] then
			clean(wall)
		end
	end
	local count = 0
	for wall in keep do
		if not walls[wall] then
			local metal = wall.Material == Enum.Material.Metal
			local maps = Paint.surface(if metal then "rust" else "grime")
			if maps then
				soil(wall, maps, metal)
			end
		end
		if walls[wall] then
			count += 1
		end
	end
	Surfaces.dirty = count
end

---------------------------------------------------------------- keeping up with the camera

local LANES = 3 -- stretches made at the same time

-- Whether the maps of the road are painted. Asks for all of them at once. Stains can come later.
local function painted(): boolean
	local all = true
	for _, name in { "asphalt", "line", "puddle" } do
		all = Paint.skin(name) ~= nil and all
	end
	if Gfx.q.wear then
		Paint.skin("wear")
	end
	return all
end

local function look(eye: Vector3, ahead: Vector3)
	local q = Gfx.q
	local best: Group?, bare: Group? = nil, nil
	if course.def.theme == "Alpine" then
		local told = (workspace:FindFirstChild("World") or workspace):FindFirstChild(course.id)
		for k, path in course.paths do
			local text = not runs[path] and told and told:GetAttribute(`Verge{k}`)
			if text then
				ground = ground or Land.forCourse(course, Land.Styles.Alpine)
				learn(path, text)
			end
		end
	end
	local ready = q.road > 0 and tar ~= nil and chalk ~= nil and (course.def.theme ~= "Alpine" or runs[course.main] ~= nil) and painted()
	local stains = ready and q.wear and Paint.skin("wear") ~= nil
	for _, group in groups do
		-- What lies behind the camera counts as twice as far, so the road ahead is always made first
		local to = group.at - eye
		group.d = to.Magnitude * (if to:Dot(ahead) < 0 then 2 else 1)
		if group.road then
			if group.d > q.road + 70 then
				drop(group)
			elseif stains and not group.stained and not group.busy and os.clock() > (group.rest or 0) and (not bare or group.d < bare.d) then
				bare = group
			end
		elseif ready and not group.busy and group.d < q.road and os.clock() > (group.rest or 0) and (not best or group.d < best.d) then
			best = group
		end
	end
	local wet = Mood.sky.wet
	local flows = 0
	-- Running water holds places that the road needs more, so it stops for a while where there are too few.
	local raining = wet > 0.25 and q.flow > 0 and Paint.skin("runoff") ~= nil and os.clock() - Shapes.short > 60
	table.sort(groups, function(a, b)
		return a.d < b.d
	end)
	local pour: Group? = nil
	for _, group in groups do
		if raining and flows < q.flow and group.road and not group.roofed then
			flows += 1
			if not group.flow and os.clock() > (group.rest or 0) then
				pour = pour or group
			end
		elseif group.flow then
			for _, layer in group.flow do
				layer.part:Destroy()
				Shapes.close(layer.mesh)
			end
			group.flow = nil
		end
		if group.film then
			local cover = if group.roofed then wet * 0.3 else wet
			group.film.Transparency = if cover < 0.02 then 1 else 1 - cover
		end
	end
	Surfaces.flowing = flows
	local job = best or bare or pour
	if making < LANES and not Shapes.failed and job and not job.busy then
		making += 1
		job.busy = true
		local mine = trip
		task.spawn(function()
			local ok, why = pcall(if best then build elseif bare then stain else startFlow, job)
			making -= 1
			job.busy = nil
			if not ok and mine == trip then
				warn("Slopeline road surface: " .. tostring(why))
			end
		end)
	end
end

local function step()
	Shapes.racing = State.racing()
	local now = os.clock()
	local view = workspace.CurrentCamera.CFrame
	local eye = view.Position
	if now > nextLook then
		nextLook = now + 0.05
		if course then
			look(eye, view.LookVector)
		elseif State.scene ~= "loading" and Gfx.q.road > 0 then
			painted() -- every course has the same road, so its maps are made behind the menu
		end
	end
	if now > nextWall then
		nextWall = now + 0.7
		lookAtWalls(eye)
	end
	if Surfaces.flowing > 0 and now > nextFlow then
		nextFlow = now + 1 / 30
		runFlow(now, Mood.sky.wet)
	end
end

local function reset()
	trip += 1
	for _, group in groups do
		drop(group)
	end
	for wall in walls do
		clean(wall)
	end
end

-- A map was painted again: what wears it changes over.
local function redress(name: string)
	for _, p in folder:GetChildren() do
		if p.Name == name then
			Paint.dress(p, name)
		end
	end
	if name == "rust" or name == "grime" then -- the walls find the new one by themselves
		for wall in walls do
			clean(wall)
		end
		nextWall = 0
	end
end

-- Another preset. How far the road is made ahead changes by itself, and stains that are missing are
-- laid over it one stretch at a time.
local function regrade()
	local q = Gfx.q
	if q.road == 0 then
		reset()
	elseif not q.wear then
		for _, group in groups do
			for k = #group.parts, 1, -1 do
				if group.parts[k].Name == "wear" then
					table.remove(group.parts, k):Destroy()
				end
			end
			group.stained = nil
		end
	end
end

function Surfaces.load(id: string)
	Surfaces.unload()
	course = Courses.get(id)
	TILE.line = if course.def.theme == "Alpine" then 3.4 else 7 -- old paint, chipped finer
	for _, path in course.paths do
		local group: Group? = nil
		for n, span in Road.spans(course, path) do
			local i, j = span[1], span[2]
			if course.surface[i] ~= "Asphalt" or Track.isGap(path, (i - 0.5) * DS) then
				group = nil
				continue
			end
			if not group or (i - group.spans[1][1]) * DS >= GROUP then
				group = { path = path, spans = {}, keys = {}, parts = {}, at = path.P[i], roofed = false, cold = false, laid = 0, fresh = false, d = 0 } :: any
				table.insert(groups, group :: Group)
			end
			local g = group :: Group
			table.insert(g.spans, { i, j, n })
			table.insert(g.keys, Road.key(course, path, n))
			g.at = path.P[(g.spans[1][1] + j) // 2]
			local s = (i - 1) * DS
			for _, zone in course.zones do
				if (zone.kind == "gallery" or zone.kind == "tunnel") and path == course.main and s >= zone.s0 and s <= zone.s1 then
					g.roofed = true
				end
			end
		end
	end
	-- The road was paved in lengths, each with its own grey; a new one begins wherever a roof or
	-- the salt does, so that no change of colour lies on the road without a seam.
	local laid, since, last = 0, 0, nil :: Group?
	for _, group in groups do
		group.cold = course.def.theme == "Alpine" and (group.spans[1][1] - 1) * DS < 3150 and not group.roofed
		since += 1
		if not last or last.path ~= group.path or last.cold ~= group.cold or last.roofed ~= group.roofed or since > 2 + Shapes.lot(laid, 6.1) * 4 then
			laid, since = laid + 1, 0
			group.fresh = true
		end
		group.laid, last = laid, group
	end
end

function Surfaces.unload()
	reset()
	table.clear(groups)
	table.clear(runs)
	Surfaces.flowing = 0
	course, tar, chalk, ground, signposts = nil, nil, nil, nil, nil
end

function Surfaces.init()
	folder = Instance.new("Folder")
	folder.Name = "SlopelineRoad"
	folder.Parent = workspace
	local function arrived(p: Instance)
		if not p:IsA("BasePart") then
			return
		end
		local key = p:GetAttribute("Span")
		if type(key) ~= "string" then
			return
		end
		if p:GetAttribute("Mark") then
			signs[key] = signs[key] or {}
			table.insert(signs[key], p)
			return
		end
		local list = boxes[key] or {}
		boxes[key] = list
		table.insert(list, p)
		p.Transparency = if swapped[key] then 1 else 0 -- it may be one that comes back as we left it
	end
	for _, p in CollectionService:GetTagged("Road") do
		arrived(p)
	end
	CollectionService:GetInstanceAddedSignal("Road"):Connect(arrived)
	CollectionService:GetInstanceRemovedSignal("Road"):Connect(function(p)
		local key = p:GetAttribute("Span")
		for _, all in { boxes, signs } do
			local list = all[key]
			local k = list and table.find(list, p)
			if k then
				table.remove(list, k)
				if #list == 0 then
					all[key] = nil
				end
			end
		end
	end)
	-- Forget a wall that streams out.
	CollectionService:GetInstanceRemovedSignal("Wall"):Connect(function(wall)
		if walls[wall :: BasePart] then
			clean(wall :: BasePart)
		end
	end)
	State.on("Graphics", regrade)
	State.on("Repainted", redress)
	RunService.PreRender:Connect(step)
	-- The course's own colours, read off the boxes.
	task.spawn(function()
		while true do
			if course and not tar then
				for _, group in groups do
					for _, p in boxes[group.keys[1]] or {} do
						if p:GetAttribute("Patch") or p:GetAttribute("Edge") then
							continue
						elseif p.Size.Y > 3 then
							tar = p.Color
						else
							chalk = p.Color
						end
					end
					if tar and chalk then
						break
					end
				end
			end
			task.wait(0.25)
		end
	end)
end

return Surfaces

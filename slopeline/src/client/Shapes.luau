--!nonstrict
--!optimize 2
-- Meshes built by code: trees, rocks, plants and strips of road. The shape functions are
-- plain geometry and know nothing of Roblox; `Shapes.bake` turns one into a MeshPart.

local AssetService = game:GetService("AssetService")
local RunService = game:GetService("RunService")

local Shapes = {}

local V, V2 = Vector3.new, Vector2.new
local sin, cos, pi = math.sin, math.cos, math.pi

-- f: three indices a face. c: a shade for every point, 0xRRGGBB with 200 as plain, and then the
-- texture coordinates in t may be left out: they are then worked out from where each face looks,
-- `weave` repeats to a stud.
export type Shape = { p: { Vector3 }, n: { Vector3 }, t: { Vector2 }, f: { number }, c: { number }?, weave: number?, j: { { number } }?, w: { { number } }?, rig: { any }? }

Shapes.racing = false -- a run is on; Surfaces says so
Shapes.failed = false -- Roblox does not allow meshes made in the game
Shapes.stiff = false -- ... or allows them but does not bend them

local function new(): Shape
	return { p = {}, n = {}, t = {}, f = {} }
end

local function point(s: Shape, p: Vector3, n: Vector3, u: number, v: number): number
	table.insert(s.p, p)
	table.insert(s.n, n)
	table.insert(s.t, V2(u, v))
	return #s.p
end

local function face(s: Shape, a: number, b: number, c: number)
	local f = s.f
	f[#f + 1], f[#f + 2], f[#f + 3] = a, b, c
end

-- Two triangles between two pairs of points.
local function quad(s: Shape, a: number, b: number, c: number, d: number)
	face(s, a, b, c)
	face(s, a, c, d)
end

-- A tapering tube through `path`, which holds { position, radius }.
local function tube(s: Shape, path: { { any } }, sides: number)
	local rows = {}
	for k, step in path do
		local ahead = (path[math.min(k + 1, #path)][1] - path[math.max(k - 1, 1)][1]).Unit
		local x = ahead:Cross(V(0.31, 0.12, 0.94)).Unit
		local z = x:Cross(ahead)
		local row = {}
		for a = 0, sides do
			local t = a / sides * pi * 2
			local out = x * cos(t) + z * sin(t)
			row[a + 1] = point(s, step[1] + out * step[2], out, a / sides * 2, k / 2)
		end
		rows[k] = row
	end
	for k = 1, #rows - 1 do
		for a = 1, sides do
			quad(s, rows[k][a], rows[k][a + 1], rows[k + 1][a + 1], rows[k + 1][a])
		end
	end
end

-- A strip of leaf from `root` along `dir`, drooping as it goes. Its normals lean up and out so
-- a crown takes light as one rounded mass instead of a pile of cards.
local function blade(s: Shape, root: Vector3, dir: Vector3, side: Vector3, long: number, wide: number, droop: number, steps: number, fold: number, heart: Vector3)
	local pos, d = root, dir
	local last: { number }? = nil
	for k = 0, steps do
		local u = k / steps
		local up = side:Cross(d).Unit
		if up.Y < 0 then
			up = -up
		end
		local n = ((pos - heart).Unit * 0.75 + up).Unit
		local l = point(s, pos - side * wide / 2 - up * fold, n, u, 0)
		local m = point(s, pos, n, u, 0.5)
		local r = point(s, pos + side * wide / 2 - up * fold, n, u, 1)
		if last then
			quad(s, last[1], last[2], m, l)
			quad(s, last[2], last[3], r, m)
		end
		last = { l, m, r }
		d = (d - Vector3.yAxis * droop / steps).Unit
		pos += d * long / steps
	end
end

---------------------------------------------------------------- the plants
-- Every one is a function of a level of detail, 0 (closest) to 1, and a variant.

function Shapes.pineTrunk(lod: number): Shape
	local s = new()
	tube(s, { { V(0, -2, 0), 1.05 }, { V(0, 0.6, 0), 0.72 }, { V(0.12, 9, 0.08), 0.46 }, { V(0, 20.5, 0), 0.08 } }, if lod == 0 then 8 else 5)
	return s
end

function Shapes.pineCrown(lod: number, variant: number): Shape
	local s = new()
	local rng = Random.new(variant * 37 + 5)
	local whorls = if lod == 0 then 17 else 9
	for w = 0, whorls - 1 do
		local t = w / (whorls - 1)
		local y = 3.4 + t ^ 0.92 * 17
		local long = 6.6 * (1 - t) ^ 0.82 + 0.9
		local arms = if lod == 0 then math.floor(8 - t * 3) else math.floor(6 - t * 2)
		local turn = rng:NextNumber(0, pi * 2)
		for a = 1, arms do
			local b = turn + a / arms * pi * 2 + rng:NextNumber(-0.2, 0.2)
			local l = long * rng:NextNumber(0.82, 1.1)
			local dir = V(cos(b), 0.32 * t + rng:NextNumber(-0.12, 0.08), sin(b)).Unit
			local side = V(-sin(b), rng:NextNumber(-0.16, 0.16), cos(b)).Unit
			blade(s, V(0, y, 0), dir, side, l, l * (if lod == 0 then 0.86 else 1.15), 0.62 - t * 0.3, if lod == 0 then 2 else 1, l * 0.07, V(0, y - 3, 0))
		end
	end
	-- The leader at the very top.
	for a = 0, 1 do
		blade(s, V(0, 18.6, 0), Vector3.yAxis, V(cos(a * pi / 2), 0, sin(a * pi / 2)), 3.4, 1.7, 0, 1, 0, V(0, 17, 0))
	end
	return s
end

-- Where a palm's trunk goes, shared with its crown so the two meet.
local function palmTop(k: number): Vector3
	return V(0, -2 + k * 26, k ^ 2 * 4.6)
end

function Shapes.palmTrunk(lod: number): Shape
	local s = new()
	local path = {}
	local rings = if lod == 0 then 22 else 6
	for k = 0, rings do
		local t = k / rings
		-- Old leaf scars ring the trunk.
		table.insert(path, { palmTop(t), (1.15 - t * 0.5) * (if k % 2 == 0 or lod > 0 then 1 else 0.9) + (if k == 0 then 0.35 else 0) })
	end
	tube(s, path, if lod == 0 then 9 else 6)
	return s
end

function Shapes.palmCrown(lod: number, variant: number): Shape
	local s = new()
	local rng = Random.new(variant * 53 + 11)
	local top = palmTop(1)
	local fronds = if lod == 0 then 15 else 9
	for k = 1, fronds do
		local b = k * 2.39996 + rng:NextNumber(-0.15, 0.15)
		local rise = 0.95 - k / fronds * 1.25 -- young ones stand, old ones hang
		local dir = V(cos(b), rise, sin(b)).Unit
		local l = rng:NextNumber(10.5, 13.5)
		blade(s, top, dir, V(-sin(b), 0, cos(b)), l, l * 0.36, 1.15 + rng:NextNumber(0, 0.35), if lod == 0 then 6 else 3, l * 0.035, top - Vector3.yAxis * 5)
	end
	return s
end

function Shapes.shrub(lod: number, variant: number): Shape
	local s = new()
	local rng = Random.new(variant * 71 + 3)
	for k = 1, if lod == 0 then 13 else 6 do
		local b, lift = k * 2.39996, rng:NextNumber(0.1, 1)
		local dir = V(cos(b), lift * 1.5, sin(b)).Unit
		local side = V(-sin(b), rng:NextNumber(-0.4, 0.4), cos(b)).Unit
		blade(s, V(0, -0.2, 0), dir, side, rng:NextNumber(1.9, 2.7), 2.3, 0.4, 2, 0.12, V(0, -0.8, 0))
	end
	return s
end

-- Grass: real blades, each three triangles, no picture needed.
function Shapes.grass(blades: number, tall: number, spread: number, variant: number): Shape
	local s = new()
	local rng = Random.new(variant * 97 + blades)
	for k = 1, blades do
		local a, d = k * 2.39996, math.sqrt(k / blades) * spread
		local root = V(cos(a) * d, -0.25, sin(a) * d)
		local b = rng:NextNumber(0, pi * 2)
		local side, lean = V(cos(b), 0, sin(b)), V(-sin(b), 0, cos(b))
		local h, w = tall * rng:NextNumber(0.55, 1.1), tall * 0.032
		local tip = root + Vector3.yAxis * h + lean * h * rng:NextNumber(0.15, 0.55)
		local mid = root + Vector3.yAxis * h * 0.55 + lean * h * 0.1
		local n = (Vector3.yAxis * 1.4 + lean * 0.5).Unit
		local a1, a2 = point(s, root - side * w, n, 0, 0), point(s, root + side * w, n, 1, 0)
		local m1, m2 = point(s, mid - side * w * 0.8, n, 0, 0.5), point(s, mid + side * w * 0.8, n, 1, 0.5)
		quad(s, a1, a2, m2, m1)
		face(s, m1, m2, point(s, tip, n, 0.5, 1))
	end
	return s
end

-- Blossoms on their own, to stand among grass. One mesh, one colour.
function Shapes.blossoms(count: number, variant: number): Shape
	local s = new()
	local rng = Random.new(variant * 41 + 19)
	for k = 1, count do
		local a, d = k * 2.39996, math.sqrt(k / count) * 1.3
		local c = V(cos(a) * d, rng:NextNumber(0.75, 1.35), sin(a) * d)
		local r, turn = rng:NextNumber(0.17, 0.27), rng:NextNumber(0, 6.28)
		for petal = 0, 4 do
			local b = turn + petal / 5 * pi * 2
			local out, side = V(cos(b), 0.35, sin(b)), V(-sin(b), 0, cos(b))
			local n = (Vector3.yAxis * 2 + out).Unit
			local o = point(s, c, n, 0.5, 0)
			quad(s, o, point(s, c + out * r * 0.7 + side * r * 0.42, n, 1, 0.6), point(s, c + out * r * 1.25, n, 0.5, 1), point(s, c + out * r * 0.7 - side * r * 0.42, n, 0, 0.6))
		end
	end
	return s
end

---------------------------------------------------------------- bodies, clothes and boards

-- Points along a smooth curve through `list`, `steps` to each gap. Every entry is a row of numbers.
function Shapes.curve(list: { { number } }, steps: number): { { number } }
	if steps <= 1 then
		return list
	end
	local out = {}
	for k = 1, #list - 1 do
		local a, b, c, d = list[math.max(k - 1, 1)], list[k], list[k + 1], list[math.min(k + 2, #list)]
		for j = 0, steps - 1 do
			local t = j / steps
			local row = {}
			for n = 1, #b do
				local p0, p1, p2, p3 = a[n], b[n], c[n], d[n]
				row[n] = 0.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t + (3 * p1 - p0 - 3 * p2 + p3) * t * t * t)
			end
			table.insert(out, row)
		end
	end
	table.insert(out, list[#list])
	return out
end

-- A skin pulled over rings: the cut of every limb, sleeve and shell. A ring is
-- { x, y, z, half width, half depth, squareness (2 is an ellipse), slope }, lying flat unless
-- `upright`, when it stands facing Z and half depth is its half height. `slope` drops the back.
-- opts: sides, steps, arc { from, to } in turns (0 is the front, 0.25 the right), open (no end
-- caps), fold (angle, along) -> how far the cloth stands out, in studs.
function Shapes.loft(s: Shape, rings: { { number } }, opts: any): Shape
	local full = {}
	for k, r in rings do
		full[k] = { r[1], r[2], r[3], r[4], r[5], r[6] or 2, r[7] or 0 }
	end
	full = Shapes.curve(full, opts.steps or 1)
	local sides = opts.sides or 12
	local from, to = 0, 1
	if opts.arc then
		from, to = opts.arc[1], opts.arc[2]
	end
	local whole = to - from >= 1
	local grid: { { Vector3 } } = {}
	local along = 0
	local marks = {}
	for k, r in full do
		local power = 2 / math.max(r[6], 0.5)
		local rx, rd = math.max(r[4], 0.002), math.max(r[5], 0.002)
		if k > 1 then
			along += (V(r[1], r[2], r[3]) - V(full[k - 1][1], full[k - 1][2], full[k - 1][3])).Magnitude + math.abs(rx - full[k - 1][4]) * 0.5
		end
		marks[k] = along
		local row = {}
		for a = 0, sides do
			local turn = (from + (to - from) * a / sides) * pi * 2
			local c, d = sin(turn), -cos(turn)
			local px, pd = math.sign(c) * math.abs(c) ^ power, math.sign(d) * math.abs(d) ^ power
			local out = if opts.fold then opts.fold(turn, along) else 0
			local x, w = px * (rx + out), pd * (rd + out)
			row[a + 1] = if opts.upright then V(r[1] + x, r[2] + w, r[3]) else V(r[1] + x, r[2] + r[7] * w, r[3] + w)
		end
		grid[k] = row
	end
	local n = #grid
	local rows: { { number } } = {}
	for k = 1, n do
		local ids = {}
		local r = full[k]
		local girth = (r[4] + r[5]) * pi
		for a = 1, sides + 1 do
			local left, right
			if whole then
				left, right = grid[k][if a == 1 then sides else a - 1], grid[k][if a == sides + 1 then 2 else a + 1]
			else
				left, right = grid[k][math.max(a - 1, 1)], grid[k][math.min(a + 1, sides + 1)]
			end
			local normal = (grid[math.min(k + 1, n)][a] - grid[math.max(k - 1, 1)][a]):Cross(right - left)
			local away = grid[k][a] - V(r[1], r[2], r[3])
			if normal.Magnitude < 1e-6 then
				normal = if away.Magnitude > 1e-6 then away else Vector3.yAxis
			elseif normal:Dot(away) < 0 then
				normal = -normal
			end
			ids[a] = point(s, grid[k][a], normal.Unit, (a - 1) / sides * girth, marks[k])
		end
		rows[k] = ids
		if k > 1 then
			for a = 1, sides do
				quad(s, rows[k - 1][a], rows[k - 1][a + 1], ids[a + 1], ids[a])
			end
		end
	end
	if whole and not opts.open then
		for _, k in { 1, n } do
			local r = full[k]
			local inward = V(full[if k == 1 then 2 else n - 1][1], full[if k == 1 then 2 else n - 1][2], full[if k == 1 then 2 else n - 1][3])
			local c = V(r[1], r[2], r[3])
			local normal = if (c - inward).Magnitude > 1e-6 then (c - inward).Unit elseif opts.upright then Vector3.zAxis else Vector3.yAxis
			local hub = point(s, c, normal, 0, 0)
			local rim = {}
			for a = 1, sides + 1 do
				rim[a] = point(s, grid[k][a], normal, 0, 0)
			end
			for a = 1, sides do
				face(s, hub, rim[a], rim[a + 1])
			end
		end
	end
	return s
end

-- A block with soft edges, anywhere and at any angle.
function Shapes.slab(s: Shape, cf: CFrame, size: Vector3, round: number, sides: number): Shape
	local x, y, z = size.X / 2, size.Y / 2, size.Z / 2
	local r = math.min(round, x, y, z)
	local first = #s.p
	Shapes.loft(s, { { 0, -y, 0, x - r, z - r, 7 }, { 0, -y + r * 0.3, 0, x - r * 0.3, z - r * 0.3, 7 }, { 0, -y + r, 0, x, z, 7 }, { 0, y - r, 0, x, z, 7 }, { 0, y - r * 0.3, 0, x - r * 0.3, z - r * 0.3, 7 }, { 0, y, 0, x - r, z - r, 7 } }, { sides = sides })
	for k = first + 1, #s.p do
		s.p[k], s.n[k] = cf * s.p[k], cf:VectorToWorldSpace(s.n[k])
	end
	return s
end

function Shapes.ball(s: Shape, c: Vector3, r: Vector3, sides: number): Shape
	local rings = {}
	local rows = math.max(sides // 2, 4)
	for k = 0, rows do
		local a = k / rows * pi
		rings[k + 1] = { c.X, c.Y - cos(a) * r.Y, c.Z, sin(a) * r.X, sin(a) * r.Z }
	end
	local first = #s.p
	Shapes.loft(s, rings, { sides = sides, open = true })
	for k = first + 1, #s.p do -- a ball knows its own normals exactly
		local d = s.p[k] - c
		s.n[k] = V(d.X / r.X ^ 2, d.Y / r.Y ^ 2, d.Z / r.Z ^ 2).Unit
	end
	return s
end

-- A round cord through points { x, y, z, radius }: laces, straps, strands of hair.
-- `flat` squashes it toward the direction it is seen from.
function Shapes.cord(s: Shape, list: { { number } }, sides: number, steps: number?): Shape
	local path = {}
	for _, p in Shapes.curve(list, steps or 1) do
		table.insert(path, { V(p[1], p[2], p[3]), math.max(p[4], 0.002) })
	end
	tube(s, path, sides)
	return s
end

-- One flat four-sided piece. `corners` gives each corner its own normal instead of sharing `n`.
function Shapes.patch(s: Shape, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3?, corners: { Vector3 }?)
	local k = corners or { n, n, n, n } :: any
	quad(s, point(s, a, k[1], a.X + a.Z, a.Y), point(s, b, k[2], b.X + b.Z, b.Y), point(s, c, k[3], c.X + c.Z, c.Y), point(s, d, k[4], d.X + d.Z, d.Y))
end

-- A profile of { x, radius } turned about the X axis: wheels.
function Shapes.lathe(s: Shape, profile: { { number } }, sides: number)
	local rows = {}
	for k, step in profile do
		local a, b = profile[math.max(k - 1, 1)], profile[math.min(k + 1, #profile)]
		local slope = V(b[2] - a[2], -(b[1] - a[1]), 0) -- square to the profile, x then outward
		local row = {}
		for j = 0, sides do
			local t = j / sides * pi * 2
			local out = V(0, sin(t), cos(t))
			local n = V(-slope.X, 0, 0) - out * slope.Y
			row[j + 1] = point(s, V(step[1], 0, 0) + out * step[2], if n.Magnitude > 1e-6 then n.Unit else out, j / sides * 2, k * 0.2)
		end
		rows[k] = row
		if k > 1 then
			for j = 1, sides do
				quad(s, rows[k - 1][j], rows[k - 1][j + 1], row[j + 1], row[j])
			end
		end
	end
end

Shapes.new = new

---------------------------------------------------------------- the crowd

-- Four ways to stand: arms up, one arm waving, hands together, hands in pockets.
local ARMS = {
	{ { 1.05, 5.6, -0.1, 1.25, 7.2, -0.1 }, { -1.05, 5.6, -0.1, -1.35, 7.1, 0 } },
	{ { 1.15, 5.4, -0.1, 1.0, 6.9, -0.2 }, { -0.98, 3.4, 0.05, -0.8, 2.7, -0.35 } },
	{ { 0.98, 3.6, -0.25, 0.18, 4.2, -0.95 }, { -0.98, 3.6, -0.25, -0.14, 4.1, -0.95 } },
	{ { 1.0, 3.6, 0.15, 0.72, 2.75, -0.2 }, { -1.0, 3.6, 0.15, -0.72, 2.75, -0.2 } },
}

-- A spectator, feet at y = 0, facing -Z. Three pieces, so each can wear its own colour.
function Shapes.fanLegs(lod: number, variant: number, seated: boolean?): Shape
	local s = new()
	local sides = if lod == 0 then 9 else 5
	for _, x in { -0.36, 0.36 } do
		local out = x * (1.1 + variant * 0.12)
		if seated then
			Shapes.loft(s, { { x, 2.05, 0.2, 0.36, 0.34 }, { out, 2.0, -1.0, 0.31, 0.34 }, { out, 1.7, -1.35, 0.28, 0.3 } }, { sides = sides, upright = true })
			Shapes.loft(s, { { out, 0.25, -1.25, 0.22, 0.24 }, { out, 1.1, -1.2, 0.26, 0.28 }, { out, 1.95, -1.15, 0.3, 0.3 } }, { sides = sides })
			Shapes.slab(s, CFrame.new(out, 0.16, -1.45), V(0.46, 0.34, 1), 0.14, if lod == 0 then 10 else 6)
		else
			Shapes.loft(s, { { out, 0.2, 0, 0.23, 0.25 }, { out, 1.2, 0, 0.28, 0.3 }, { x, 2.3, 0, 0.38, 0.4 }, { x * 0.9, 2.75, 0, 0.42, 0.4 } }, { sides = sides })
			Shapes.slab(s, CFrame.new(out, 0.16, -0.2), V(0.46, 0.34, 1), 0.14, if lod == 0 then 10 else 6)
		end
	end
	return s
end

function Shapes.fanTop(lod: number, variant: number, seated: boolean?): Shape
	local s = new()
	local down = if seated then -0.55 else 0
	local sides = if lod == 0 then 14 else 7
	Shapes.loft(s, { { 0, 2.35 + down, 0, 0.7, 0.46 }, { 0, 2.6 + down, 0, 0.82, 0.56, 2.3 }, { 0, 3.6 + down, 0, 0.84, 0.56, 2.4 }, { 0, 4.35 + down, 0, 0.88, 0.5, 2.4 }, { 0, 4.72 + down, 0, 0.5, 0.36 }, { 0, 4.95 + down, 0, 0.36, 0.36 } }, { sides = sides, steps = if lod == 0 then 2 else 1 })
	for k, a in ARMS[(variant - 1) % 4 + 1] do
		local x = if k == 1 then 0.74 else -0.74
		Shapes.cord(s, { { x, 4.4 + down, 0, 0.3 }, { a[1], a[2] + down - (if a[2] > 5 then 0.35 else 0), a[3], 0.27 }, { a[4], a[5] + down, a[6], 0.19 } }, if lod == 0 then 8 else 5, if lod == 0 then 3 else 1)
	end
	return s
end

function Shapes.fanHead(lod: number, variant: number, seated: boolean?): Shape
	local s = new()
	local down = if seated then -0.55 else 0
	Shapes.ball(s, V(0, 5.5 + down, -0.03), V(0.5, 0.6, 0.55), if lod == 0 then 12 else 7)
	if lod == 0 then
		Shapes.ball(s, V(0, 5.42 + down, -0.58), V(0.08, 0.1, 0.1), 6)
	end
	for _, a in ARMS[(variant - 1) % 4 + 1] do
		if a[5] > 3 then
			Shapes.ball(s, V(a[4], a[5] + down + (if a[5] > 5 then 0.22 else 0), a[6] - 0.04), V(0.2, 0.24, 0.2), if lod == 0 then 7 else 5)
		end
	end
	return s
end

function Shapes.fanHat(lod: number, variant: number, seated: boolean?): Shape
	local s = new()
	local down = if seated then -0.55 else 0
	local sides = if lod == 0 then 12 else 7
	if variant % 2 == 0 then -- a woollen hat and a bobble
		Shapes.loft(s, { { 0, 5.58 + down, 0.02, 0.58, 0.62 }, { 0, 5.8 + down, 0.02, 0.59, 0.63 }, { 0, 6.1 + down, 0.03, 0.47, 0.5 }, { 0, 6.32 + down, 0.04, 0.12, 0.12 } }, { sides = sides })
		Shapes.ball(s, V(0, 6.42 + down, 0.04), V(0.17, 0.17, 0.17), 6)
	else -- hair, or a hood pushed back
		Shapes.loft(s, { { 0, 5.2 + down, 0.22, 0.46, 0.42 }, { 0, 5.6 + down, 0.12, 0.57, 0.56 }, { 0, 5.95 + down, 0.06, 0.5, 0.54 }, { 0, 6.17 + down, 0.04, 0.2, 0.24 } }, { sides = sides })
	end
	return s
end

---------------------------------------------------------------- stone, snow and ice

local function hash(x: number, y: number, z: number): number
	return math.noise(x + 0.37, y + 0.61, z + 0.13)
end

-- A cube pushed out to a ball, then knocked about: flat breaks and soft hollows.
function Shapes.rock(lod: number, variant: number, squash: number?): Shape
	local s = new()
	local rng = Random.new(variant * 131 + 7)
	local cuts = {}
	for k = 1, 11 do
		local y, a = rng:NextNumber(-0.7, 1), rng:NextNumber(0, pi * 2)
		cuts[k] = { V(cos(a), y, sin(a)).Unit, rng:NextNumber(0.62, 0.86) }
	end
	local flat = squash or 0.78
	local function shape(d: Vector3): Vector3
		local r = 1
		for _, cut in cuts do -- each cut slices a face off the ball
			local along = d:Dot(cut[1])
			if along > 0 then
				r = math.min(r, cut[2] / along)
			end
		end
		r *= 1 + hash(d.X * 1.7 + variant, d.Y * 1.7, d.Z * 1.7) * 0.22 + hash(d.X * 5 + variant, d.Y * 5, d.Z * 5) * 0.09
		return V(d.X * r, d.Y * r * flat, d.Z * r * 0.9)
	end
	local grid = if lod == 0 then 9 else 4
	local axes = { { V(1, 0, 0), V(0, 1, 0), V(0, 0, 1) }, { V(-1, 0, 0), V(0, 1, 0), V(0, 0, -1) }, { V(0, 0, 1), V(0, 1, 0), V(-1, 0, 0) }, { V(0, 0, -1), V(0, 1, 0), V(1, 0, 0) }, { V(0, 1, 0), V(0, 0, 1), V(1, 0, 0) }, { V(0, -1, 0), V(0, 0, -1), V(1, 0, 0) } }
	for _, ax in axes do
		local ids = {}
		for i = 0, grid do
			for j = 0, grid do
				local a, b = i / grid * 2 - 1, j / grid * 2 - 1
				local d = (ax[1] + ax[2] * a + ax[3] * b).Unit
				ids[i * (grid + 1) + j + 1] = point(s, shape(d), d, i / grid, j / grid)
			end
		end
		for i = 0, grid - 1 do
			for j = 0, grid - 1 do
				local a = i * (grid + 1) + j + 1
				quad(s, ids[a], ids[a + grid + 1], ids[a + grid + 2], ids[a + 1])
			end
		end
	end
	-- Each corner faces the average way of the faces that meet there, across the cube's seams too.
	local sum: { [string]: Vector3 } = {}
	local function key(p: Vector3): string
		return string.format("%.3f %.3f %.3f", p.X, p.Y, p.Z)
	end
	for k = 1, #s.f, 3 do
		local a, b, c = s.p[s.f[k]], s.p[s.f[k + 1]], s.p[s.f[k + 2]]
		local n = (b - a):Cross(c - a)
		n = if n:Dot(a + b + c) < 0 then -n else n
		for _, p in { a, b, c } do
			sum[key(p)] = (sum[key(p)] or Vector3.zero) + n
		end
	end
	for k, p in s.p do
		s.n[k] = sum[key(p)].Unit
	end
	return s
end

-- The snow lying on `Shapes.rock` of the same variant: its upward faces, lifted a little.
function Shapes.rockSnow(lod: number, variant: number): Shape
	local whole, s = Shapes.rock(lod, variant), new()
	local kept: { [number]: number } = {}
	for k = 1, #whole.f, 3 do
		local up = 0
		for j = 0, 2 do
			up += whole.n[whole.f[k + j]].Y / 3
		end
		if up > 0.52 then
			for j = 0, 2 do
				local id = whole.f[k + j]
				if not kept[id] then
					local n = whole.n[id]
					kept[id] = point(s, whole.p[id] + V(n.X * 0.02, 0.03 + math.max(n.Y - 0.5, 0) * 0.13, n.Z * 0.02), (n + Vector3.yAxis * 0.7).Unit, whole.t[id].X, whole.t[id].Y)
				end
				s.f[#s.f + 1] = kept[id]
			end
		end
	end
	return s
end

-- A mountain, one to a seed: a ring of ridges climbing to one or more summits. `shape` gives
-- its size, how sharp it is (0 a hill, 1 an alp) and where its layers start, as shares of its
-- height. Returns one mesh for each layer: bare rock, snow, and the woods round its foot.
function Shapes.massif(seed: number, size: Vector3, sharp: number, snowline: number, treeline: number, cells: number): { Shape }
	local rng = Random.new(seed)
	local shift = seed * 3.71
	local peaks = {}
	for k = 1, rng:NextInteger(2, 4) do
		local a, d = rng:NextNumber(0, pi * 2), if k == 1 then 0.08 else rng:NextNumber(0.25, 0.5)
		peaks[k] = { cos(a) * d, sin(a) * d, if k == 1 then 1 else rng:NextNumber(0.5, 0.86), rng:NextNumber(1.5, 2.3) }
	end
	local wide = math.max(size.X, size.Z)
	local ax, az = size.X / wide, size.Z / wide
	local function height(u: number, w: number): number
		local d = math.sqrt(u * u + w * w)
		local rim = 1 - math.clamp((d - 0.55) / 0.45, 0, 1)
		rim = rim * rim * (3 - 2 * rim)
		if rim <= 0 then
			return -0.08
		end
		-- Bent coordinates, so ridges wander and no two flanks match.
		local x = u * ax * 2.1 + math.noise(u * 2.2, w * 2.2, shift) * 0.55
		local z = w * az * 2.1 + math.noise(u * 2.2, w * 2.2, shift + 9) * 0.55
		local top = 0
		for _, p in peaks do
			local r = math.sqrt((u - p[1]) ^ 2 + (w - p[2]) ^ 2)
			top = math.max(top, p[3] * math.max(1 - r * p[4] * 0.62, 0) ^ (1 + sharp * 0.2))
		end
		local crest, high, total, weight = 0, 1, 0, 1
		for k = 1, 5 do
			local fold = 1 - math.min(math.abs(math.noise(x, z, shift + k * 5.17)) * 1.8, 1)
			fold *= fold * weight
			crest += fold * high
			total += high
			weight = math.min(fold * 2, 1)
			high *= 0.52
			x, z = x * 2.07 - 5.3, z * 2.07 + 13.1
		end
		crest /= total
		return (top * (0.72 + crest * 0.36 * sharp + (1 - sharp) * 0.18) + crest * 0.17 * (0.4 + sharp * 0.6)) * rim - 0.08 * (1 - rim)
	end
	local grid: { { Vector3 } } = {}
	local most = 0
	for i = 0, cells do
		local row = {}
		for j = 0, cells do
			local u, w = i / cells * 2 - 1, j / cells * 2 - 1
			local h = height(u, w)
			most = math.max(most, h)
			row[j + 1] = V(u * size.X / 2, h * size.Y, w * size.Z / 2)
		end
		grid[i + 1] = row
	end
	local layers = { new(), new(), new() }
	local ids: { { [number]: number } } = { {}, {}, {} }
	local normals = {}
	for i = 1, cells + 1 do
		for j = 1, cells + 1 do
			local n = (grid[i][math.min(j + 1, cells + 1)] - grid[i][math.max(j - 1, 1)]):Cross(grid[math.min(i + 1, cells + 1)][j] - grid[math.max(i - 1, 1)][j])
			normals[i * (cells + 2) + j] = n.Unit
		end
	end
	local function corner(layer: number, i: number, j: number): number
		local key = i * (cells + 2) + j
		local id = ids[layer][key]
		if not id then
			id = point(layers[layer], grid[i][j], normals[key], i / 4, j / 4)
			ids[layer][key] = id
		end
		return id
	end
	local function lay(a: { number }, b: { number }, c: { number })
		local pa, pb, pc = grid[a[1]][a[2]], grid[b[1]][b[2]], grid[c[1]][c[2]]
		local n = (pb - pa):Cross(pc - pa)
		local up = math.abs(n.Y) / math.max(n.Magnitude, 1e-6)
		local mid = (pa + pb + pc) / 3
		local at = mid.Y / size.Y / most
		if at < -0.05 then
			return -- under the valley floor
		end
		local grain = math.noise(mid.X / 70, mid.Z / 70, shift) * 0.14 + math.noise(mid.X / 23, mid.Z / 23, shift) * 0.06
		local layer = 1
		if at + grain > snowline and up > 0.5 - math.clamp((at - snowline) * 0.5, 0, 0.22) + grain then
			layer = 2
		elseif at + grain * 0.8 < treeline and up > 0.45 then
			layer = 3
		end
		face(layers[layer], corner(layer, a[1], a[2]), corner(layer, b[1], b[2]), corner(layer, c[1], c[2]))
	end
	for i = 1, cells do
		for j = 1, cells do
			local a, b, c, d = { i, j }, { i + 1, j }, { i + 1, j + 1 }, { i, j + 1 }
			-- Split along the ridge, not across it.
			if math.abs(grid[i][j].Y - grid[i + 1][j + 1].Y) < math.abs(grid[i + 1][j].Y - grid[i][j + 1].Y) then
				lay(a, b, c)
				lay(a, c, d)
			else
				lay(a, b, d)
				lay(b, c, d)
			end
		end
	end
	return layers
end

-- Snow or gravel banked along the edge of a road. `rows` is as for `ribbon`, and `side` says
-- which edge. It reaches in over the tarmac by a wandering amount and piles up behind the rail.
function Shapes.bank(rows: { { any } }, side: number, tall: number, reach: number, seed: number, into: Shape?): Shape
	local s = into or new()
	local last: { number }? = nil
	for k, row in rows do
		local cf: CFrame, half: number, at: number = row[1], row[3], row[4]
		local grain = math.noise(at / 23, seed, side * 3.7)
		local lump = math.noise(at / 7.3, seed + 4, side)
		-- Down to nothing at either end of a stretch, where its neighbour may not have one.
		local inside = math.max(0.5 + (grain + 0.25) * reach, 0.25)
		local high = tall * (0.75 + lump * 0.5 + grain * 0.4)
		local profile = { { half - inside, 0.03 }, { half - inside * 0.45, 0.1 + math.max(lump, 0) * 0.12 }, { half + 0.5, 0.16 + high * 0.3 }, { half + 1.9, high }, { half + 3.6, high * 0.8 }, { half + 6.2, -1.7 } }
		local ids = {}
		for j, p in profile do
			local before, after = profile[math.max(j - 1, 1)], profile[math.min(j + 1, #profile)]
			local slope = (after[2] - before[2]) / math.max(after[1] - before[1], 0.01)
			local n = (cf.UpVector - cf.RightVector * side * slope).Unit
			ids[j] = point(s, (cf * CFrame.new(side * p[1], p[2], 0)).Position, n, p[1] / 6, at / 6)
		end
		if last then
			for j = 1, #ids - 1 do
				quad(s, last[j], last[j + 1], ids[j + 1], ids[j])
			end
		end
		last = ids
	end
	return s
end

-- Wind-packed snow: steep on one side, long on the other, down to nothing at the rim.
function Shapes.drift(variant: number): Shape
	local s = new()
	local rings, sides = 5, 14
	local top = point(s, V(0.3, 1, 0), Vector3.yAxis, 0.5, 0.5)
	local last: { number } = {}
	for k = 1, rings do
		local t = k / rings
		local row = {}
		for a = 0, sides - 1 do
			local b = a / sides * pi * 2
			local r = t * (3.2 + hash(cos(b) * 1.3 + variant * 3, sin(b) * 1.3, 0) * 1.1)
			local h = cos(t * pi) * 0.62 + 0.38
			row[a + 1] = point(s, V(cos(b) * r * 1.35 + 0.3 * (1 - t), h, sin(b) * r), V(cos(b) * sin(t * pi) * 0.5, 1, sin(b) * sin(t * pi) * 0.5).Unit, 0.5 + cos(b) * t / 2, 0.5 + sin(b) * t / 2)
		end
		for a = 1, sides do
			local b = a % sides + 1
			if k == 1 then
				face(s, top, row[b], row[a])
			else
				quad(s, last[a], last[b], row[b], row[a])
			end
		end
		last = row
	end
	return s
end

function Shapes.crystals(variant: number): Shape
	local s = new()
	local rng = Random.new(variant * 23 + 2)
	for k = 1, 6 do
		local a, d = k * 2.39996, math.sqrt(k / 6) * 0.8
		local root = V(cos(a) * d, -0.4, sin(a) * d)
		local dir = V(cos(a) * d * 0.5, 1, sin(a) * d * 0.5).Unit
		local h, r = rng:NextNumber(1.2, 3) * (1.2 - d * 0.6), rng:NextNumber(0.16, 0.34)
		tube(s, { { root, r }, { root + dir * h * 0.78, r * 0.9 }, { root + dir * h, 0.01 } }, 6)
	end
	return s
end

---------------------------------------------------------------- the road

-- A strip of road following the true curve. `rows` holds { cframe, left, right, distance };
-- the skirt closes its sides and underneath. `across` is how many quads wide. UVs are in
-- studs / tile. Pass `into` to add to a strip already begun.
function Shapes.ribbon(rows: { { any } }, across: number, tile: number, lift: number, skirt: number, into: Shape?): Shape
	local s = into or new()
	local last: { number }? = nil
	for _, row in rows do
		local cf: CFrame, left: number, right: number, at: number = row[1], row[2], row[3], row[4]
		local ids = {}
		for k = 0, across do
			local x = left + (right - left) * k / across
			ids[k + 1] = point(s, (cf * CFrame.new(x, lift, 0)).Position, cf.UpVector, x / tile, at / tile)
		end
		if skirt > 0 then
			for k, x in { left, right } do
				local n = cf.RightVector * (if k == 1 then -1 else 1)
				table.insert(ids, point(s, (cf * CFrame.new(x, lift, 0)).Position, n, 0, at / tile))
				table.insert(ids, point(s, (cf * CFrame.new(x, -skirt, 0)).Position, n, skirt / tile, at / tile))
			end
			for _, x in { left, right } do
				table.insert(ids, point(s, (cf * CFrame.new(x, -skirt, 0)).Position, -cf.UpVector, x / tile, at / tile))
			end
		end
		if last then
			for k = 1, across do
				quad(s, last[k], last[k + 1], ids[k + 1], ids[k])
			end
			if skirt > 0 then
				local e = across + 2
				quad(s, last[e + 1], last[e], ids[e], ids[e + 1])
				quad(s, last[e + 2], last[e + 3], ids[e + 3], ids[e + 2])
				quad(s, last[e + 4], last[e + 5], ids[e + 5], ids[e + 4])
			end
		end
		last = ids
	end
	return s
end

-- Cuts a piece out of the sheet of road wear and lays it on the road. `rows` holds
-- { cframe, left, right, v }, and `u0` to `u1` is where on the sheet it lies across.
function Shapes.wear(s: Shape, rows: { { any } }, u0: number, u1: number, lift: number, across: number?): Shape
	local n = across or 1
	local last: { number }? = nil
	for _, row in rows do
		local cf: CFrame, left: number, right: number, v: number = row[1], row[2], row[3], row[4]
		local ids = {}
		for k = 0, n do
			ids[k + 1] = point(s, (cf * CFrame.new(left + (right - left) * k / n, lift, 0)).Position, cf.UpVector, u0 + (u1 - u0) * k / n, v)
		end
		if last then
			for k = 1, n do
				quad(s, last[k], last[k + 1], ids[k + 1], ids[k])
			end
		end
		last = ids
	end
	return s
end

-- Paint laid flat on the road. `cf` is the middle of the mark, facing on down the road; `outline`
-- holds the corners of its quads, { right, on } in studs, four by four. `flat` puts a point onto
-- the true surface.
function Shapes.glyph(s: Shape, cf: CFrame, outline: { { number } }, tile: number, flat: (p: Vector3) -> (Vector3, Vector3)): Shape
	local first = #s.p
	for k, q in outline do
		local p, n = flat((cf * CFrame.new(q[1], 0, -q[2])).Position)
		point(s, p, n, (q[1] + cf.X) / tile, (q[2] + cf.Z) / tile)
		if k % 4 == 0 then
			local a = first + k - 3
			quad(s, a, a + 1, a + 2, a + 3)
		end
	end
	return s
end

-- A narrow strip of the same sheet laid right across the road, from `x0` to `x1`. `stray` is how far
-- it wanders to and fro: hardly for a sawn edge, much for a crack the frost has made.
function Shapes.seam(s: Shape, cf: CFrame, x0: number, x1: number, u0: number, u1: number, lift: number, stray: number?): Shape
	local last: { number }? = nil
	local n, thick = math.ceil((x1 - x0) / (if stray then 1.3 else 3)), if stray then 0.07 else 0.1
	for k = 0, n do
		local x = x0 + (x1 - x0) * k / n
		local z = math.noise(x / 5.3, cf.X / 9, cf.Z / 9) * (stray or 0.22)
		if stray then
			z += math.noise(x / 1.7, cf.Z / 9, 3.3) * 0.25
		end
		local ids = {}
		for way = 1, 2 do
			ids[way] = point(s, (cf * CFrame.new(x, lift, z + (if way == 1 then thick else -thick))).Position, cf.UpVector, if way == 1 then u0 else u1, x / 7)
		end
		if last then
			quad(s, last[1], ids[1], ids[2], last[2])
		end
		last = ids
	end
	return s
end

-- Lets the game draw a frame when making a mesh takes too long. However many are being made at
-- once, together they get one short slice of each frame, longer while no run is on, and `first`,
-- the road, most of it. Everything that calls this runs in a thread.
local SLICE, IDLE, REST = 0.005, 0.01, 0.4
local frame, opened, since, rushed = 0, -1, 0, -9
RunService.Heartbeat:Connect(function()
	frame += 1
end)
local function breathe(first: boolean?)
	local slice = if Shapes.racing then SLICE else IDLE
	while true do
		if opened ~= frame then
			opened, since = frame, os.clock()
		end
		if first then
			rushed = frame
		end
		if os.clock() - since < (if first or frame - rushed > 1 then slice else slice * REST) then
			return
		end
		task.wait()
	end
end
Shapes.breathe = breathe

---------------------------------------------------------------- beside the road
-- Rails, walls, gutters and banked snow. All of it is swept or set along the true edge of the
-- road, in shades of real colour, so one mesh of one material holds everything of its kind.

-- A place at the edge: the point, which way is out, up and on, and how far down the road it is.
export type Edge = { p: Vector3, out: Vector3, up: Vector3, on: Vector3, s: number }
export type EdgeAt = (s: number) -> Edge

local floor, max, min = math.floor, math.max, math.min

-- A number from 0 to 1 that belongs to a place, the same whenever it is asked for.
local function lot(a: number, b: number): number
	return (sin(a * 127.1 + b * 311.7) * 43758.5453) % 1
end
Shapes.lot = lot

-- A colour, 0xRRGGBB, made lighter or darker, as shades are written.
local function ink(hex: number, k: number): number
	k *= 200 / 255
	return floor(min(hex // 65536 * k, 255)) * 65536 + floor(min(hex // 256 % 256 * k, 255)) * 256 + floor(min(hex % 256 * k, 255))
end
Shapes.ink = ink

-- Between two colours.
local function blend(a: number, b: number, t: number): number
	t = math.clamp(t, 0, 1)
	local r, g, c = a // 65536, a // 256 % 256, a % 256
	return floor(r + (b // 65536 - r) * t) * 65536 + floor(g + (b // 256 % 256 - g) * t) * 256 + floor(c + (b % 256 - c) * t)
end

local STEEL, RUST, CONCRETE, SOOT, STONE, LICHEN, LARCH = 0xA4A9AD, 0x6E4A34, 0x97958F, 0x4B4A47, 0x85868A, 0x8B8672, 0x86745F
local SNOW, SLUSH, EARTH, GRAVEL, WHITE, BLACK = 0xE9EEF3, 0x8E8A84, 0x6A5B49, 0x86827A, 0xECEBE6, 0x26282A

local function spot(s: Shape, p: Vector3, n: Vector3, c: number): number
	local k = #s.p + 1
	s.p[k], s.n[k] = p, n
	if not s.c then
		s.c = {}
	end
	(s.c :: any)[k] = c
	return k
end

local function off(e: Edge, x: number, y: number, z: number?): Vector3
	local p = e.p + e.out * x + e.up * y
	return if z then p + e.on * z else p
end

-- Sweeps a cross-section along the edge. `cut` gives { out, up, shade } corner by corner: from the
-- road's side up, over, and down behind. `round` lets the light run smoothly over the corners.
function Shapes.sweep(s: Shape, edges: { Edge }, cut: (e: Edge, k: number) -> { { number } }, round: boolean?): Shape
	local last: { number }? = nil
	for k, e in edges do
		breathe(true)
		local c = cut(e, k)
		local m = #c
		local row = {}
		for j = 1, if round then m else m - 1 do
			local a, b = c[if round then max(j - 1, 1) else j], c[min(j + 1, m)]
			local n = e.up * (b[1] - a[1]) - e.out * (b[2] - a[2])
			n = if n.Magnitude > 1e-6 then n.Unit else e.up
			table.insert(row, spot(s, off(e, c[j][1], c[j][2]), n, c[j][3]))
			if not round then
				table.insert(row, spot(s, off(e, b[1], b[2]), n, b[3]))
			end
		end
		if last then
			for j = 1, #row - 1, if round then 1 else 2 do
				quad(s, last[j], last[j + 1], row[j + 1], row[j])
			end
		end
		last = row
	end
	return s
end

local FACES = {
	f = { { 0, 0, 0 }, { 0, 1, 0 }, { 0, 1, 1 }, { 0, 0, 1 } }, b = { { 1, 0, 0 }, { 1, 1, 0 }, { 1, 1, 1 }, { 1, 0, 1 } },
	t = { { 0, 1, 0 }, { 1, 1, 0 }, { 1, 1, 1 }, { 0, 1, 1 } }, u = { { 0, 0, 0 }, { 1, 0, 0 }, { 1, 0, 1 }, { 0, 0, 1 } },
	l = { { 0, 0, 0 }, { 1, 0, 0 }, { 1, 1, 0 }, { 0, 1, 0 } }, r = { { 0, 0, 1 }, { 1, 0, 1 }, { 1, 1, 1 }, { 0, 1, 1 } },
}
-- A block standing at the edge: out from x0 to x1, up from y0 to y1, along from z0 to z1. `sides`
-- names the faces anyone can see: front, top, left, right, back, under. `lean` shifts its top out.
function Shapes.brick(s: Shape, e: Edge, x0: number, x1: number, y0: number, y1: number, z0: number, z1: number, c: number, sides: string?, lean: number?): Shape
	local way = { f = -e.out, b = e.out, t = e.up, u = -e.up, l = -e.on, r = e.on }
	for name in string.gmatch(sides or "ftlrb", ".") do
		local ids = {}
		for k, q in FACES[name] do
			ids[k] = spot(s, off(e, x0 + (x1 - x0) * q[1] + (lean or 0) * q[2], y0 + (y1 - y0) * q[2], z0 + (z1 - z0) * q[3]), way[name], c)
		end
		quad(s, ids[1], ids[2], ids[3], ids[4])
	end
	return s
end

-- Where the deck of a bridge may grow and shrink: steel combs right across the road with a dark gap
-- between them, bedded in concrete. `e` is the middle of the road, `half` how far it goes each way.
function Shapes.joint(steel: Shape, cast: Shape, e: Edge, half: number)
	for way = -1, 1, 2 do
		local function strip(shape: Shape, x0: number, x1: number, z0: number, z1: number, y: number, c: number)
			Shapes.brick(shape, e, x0, x1, 0, y, min(z0 * way, z1 * way), max(z0 * way, z1 * way), c, "tlr")
		end
		for k = 0, 9 do -- poured bay by bay
			local x0, x1 = -half + half * k / 5, -half + half * (k + 1) / 5
			strip(cast, x0, x1, 0.95, 2.1, 0.07, ink(0x8B8983, 0.86 + lot(k, way + 4) * 0.16))
			strip(steel, x0, x1, 0.62, 0.95, 0.09, ink(0x8A8E91, 0.9 + lot(k, way + 9) * 0.12))
		end
	end
	Shapes.brick(steel, e, -half, half, 0, 0.055, -0.62, 0.62, ink(0x1E1F21, 1), "t")
	local n = math.floor(half * 2 / 0.7)
	for k = 0, n - 1 do -- the teeth, from either side by turns
		local x, way = -half + (k + 0.5) * half * 2 / n, if k % 2 == 0 then 1 else -1
		Shapes.brick(steel, e, x - 0.24, x + 0.24, 0, 0.085, min(way * 0.62, -way * 0.4), max(way * 0.62, -way * 0.4), ink(0x8A8E91, 0.94), "tlr")
	end
end

local function line(at: EdgeAt, s0: number, s1: number, step: number): { Edge }
	local out = {}
	local n = max(math.ceil((s1 - s0) / step - 1e-6), 1)
	for k = 0, n do
		out[k + 1] = at(s0 + (s1 - s0) * k / n)
	end
	return out
end
Shapes.line = line

-- The marks `every` studs apart that fall between two distances, so what one stretch of road
-- begins the next carries on.
local function marks(s0: number, s1: number, every: number): (number, number)
	return math.ceil(s0 / every - 1e-6), math.ceil(s1 / every - 1e-6) - 1
end

local BAY = 13.32 -- a length of rail, four metres; it hangs on a post at each end and one between
Shapes.BAY = BAY

-- A steel crash barrier: a W-shaped beam on posts, lapped and bolted every four metres.
-- `white` takes the reflectors, and in bends or snow the marker posts. `first` and `final` say how
-- it ends: "dip" turns the last length down into the ground, "shoe" bolts it to what stands there
-- with a flat plate, "on" lets it run on under the snow; nil where the next stretch goes on with it.
function Shapes.beam(s: Shape, white: Shape, at: EdgeAt, s0: number, s1: number, side: number, sharp: boolean, first: string?, final: string?)
	local W = { { 0.44, 1.72 }, { 0.24, 1.8 }, { 0.2, 2.04 }, { 0.44, 2.2 }, { 0.47, 2.3 }, { 0.44, 2.4 }, { 0.2, 2.56 }, { 0.24, 2.8 }, { 0.44, 2.88 } }
	local SHADE = { 0.62, 0.9, 1, 0.78, 0.68, 0.88, 1.06, 1.08, 0.95 }
	local function dip(d: number): number
		local u = 0
		if first == "dip" then
			u = max(u, 1 - (d - s0) / BAY)
		end
		if final == "dip" then
			u = max(u, 1 - (s1 - d) / BAY)
		end
		return u * u * (3 - 2 * u) * 2.7
	end
	local OVER = { shoe = 2.4, on = 1.5 } -- how far it reaches past the end
	local from, till = s0 - (OVER[first or ""] or 0), s1 + (OVER[final or ""] or 0)
	Shapes.sweep(s, line(at, from, till, if first == "dip" or final == "dip" then 2 else 4), function(e)
		local old = lot(floor(e.s / BAY), side) -- each length left the works, and weathered, on its own
		local down, cut = dip(e.s), {}
		for j, q in W do
			local dull = 0.86 + old * 0.12 + math.noise(e.s / 3.1, j * 0.7, side) * 0.14
			local rust = max(math.noise(e.s / 9, j * 0.45, side * 5.5) - 0.24, 0) * (if j < 3 then 2.2 else 1)
			cut[j] = { q[1], q[2] - down, ink(blend(STEEL, RUST, rust), SHADE[j] * dull) }
		end
		return cut
	end, true)
	local function stand(e: Edge, down: number, grey: number)
		Shapes.brick(s, e, 0.64, 0.98, -2, 2.74 - down, -0.24, 0.24, ink(STEEL, grey), "ftlr")
		Shapes.brick(s, e, 0.4, 0.64, 1.98 - down, 2.62 - down, -0.2, 0.2, ink(STEEL, grey * 0.8), "tulr")
	end
	for j, how in { first or "", final or "" } do
		if how == "shoe" then
			local way = if j == 1 then 1 else -1
			local e = at(if j == 1 then from else till)
			-- The plate goes over the last stretch of the beam; six bolts, and a post close by
			local z0, z1 = min(-0.35 * way, 1.7 * way), max(-0.35 * way, 1.7 * way)
			Shapes.brick(s, e, 0.13, 0.2, 1.7, 2.92, z0, z1, ink(STEEL, 0.86), "ftulr")
			for q = 0, 5 do
				Shapes.brick(s, e, 0.06, 0.14, 1.98 + q % 2 * 0.56, 2.1 + q % 2 * 0.56, way * (0.1 + q // 2 * 0.6) - 0.07, way * (0.1 + q // 2 * 0.6) + 0.07, ink(STEEL, 0.55), "ftulr")
			end
			stand(at(if j == 1 then s0 + 0.7 else s1 - 0.7), 0, 0.74)
		end
	end
	local a, b = marks(s0, s1, BAY / 2)
	for k = a, b do
		local d = k * BAY / 2
		local e, down = at(d), dip(d)
		if down < 2 and not (first == "shoe" and d - s0 < 2.5) and not (final == "shoe" and s1 - d < 2.5) then
			stand(e, down, 0.7 + lot(k, side + 3) * 0.14)
		end
		if k % 2 == 0 then -- the lap: the upper length lies over the next, and eight bolts hold it
			local lap = { at(d - 0.62), at(d + 0.55) }
			Shapes.sweep(s, lap, function()
				local cut = {}
				for j, q in W do
					cut[j] = { q[1] - 0.035, q[2] - down, ink(STEEL, SHADE[j] * 0.94) }
				end
				return cut
			end, true)
			for _, z in { -0.4, 0.3 } do
				for _, q in { { 0.17, 1.9 }, { 0.17, 2.07 }, { 0.17, 2.54 }, { 0.17, 2.72 } } do
					Shapes.brick(s, e, q[1] - 0.05, q[1] + 0.05, q[2] - 0.05 - down, q[2] + 0.05 - down, z - 0.05, z + 0.05, ink(STEEL, 0.6), "ftu")
				end
			end
		end
		if k % 4 == 1 and down == 0 then
			Shapes.brick(white, e, 0.3, 0.46, 2.2, 2.4, -0.16, 0.16, ink(WHITE, 0.9), "ftlr")
			Shapes.brick(white, e, 0.28, 0.3, 2.22, 2.38, -0.13, 0.13, ink(0xF4F1E2, 1.25), "f")
		end
		if (k % 8 == 4 or (sharp and k % 4 == 0)) and down == 0 then
			Shapes.marker(white, e, 0.72, 2.74, 4.35)
		end
	end
end

-- The white post with a dark band that marks the edge of every road in the Alps.
function Shapes.marker(s: Shape, e: Edge, x: number, y0: number, y1: number)
	local top = y1 - 0.62
	local dirt = blend(WHITE, SLUSH, 0.25)
	Shapes.sweep(s, { { p = off(e, 0, 0, -0.2), out = e.out, up = e.up, on = e.on, s = 0 }, { p = off(e, 0, 0, 0.2), out = e.out, up = e.up, on = e.on, s = 0 } }, function(_, k)
		local tilt = if k == 1 then 0 else 0.16
		return {
			{ x, y0, ink(dirt, 0.8) }, { x, top - 0.36 + tilt, ink(WHITE, 0.95) }, { x - 0.01, top - 0.36 + tilt, ink(BLACK, 1) }, { x - 0.01, top + 0.3 + tilt, ink(BLACK, 1) },
			{ x, top + 0.3 + tilt, ink(WHITE, 1) }, { x + 0.03, y1 - 0.06, ink(WHITE, 1) }, { x + 0.2, y1, ink(WHITE, 1) }, { x + 0.2, y0, ink(dirt, 0.8) },
		}
	end)
	Shapes.brick(s, e, x, x + 0.2, y0, y1 - 0.04, -0.2, 0.2, ink(WHITE, 0.86), "lr")
	Shapes.brick(s, e, x - 0.03, x, top - 0.13, top + 0.17, -0.06, 0.06, ink(0xD8D4C4, 1), "f")
end

-- The tall poles that show a plough where the road is once snow has levelled everything.
function Shapes.snowpole(s: Shape, e: Edge, x: number, y0: number, tall: number, tilt: number)
	local rows = { { y0, 0x8E3F2C }, { tall * 0.55, 0x9C4A30 }, { tall * 0.55, 0xDEDBD0 }, { tall * 0.7, 0xDEDBD0 }, { tall * 0.7, 0xA85236 }, { tall, 0xB05A3A } }
	local ids = {}
	for r, row in rows do
		ids[r] = {}
		for j = 0, 4 do
			local a = j / 5 * 2 * pi
			local way = e.out * cos(a) + e.on * sin(a)
			ids[r][j + 1] = spot(s, off(e, x + tilt * (row[1] - y0), row[1]) + way * 0.11, way, ink(row[2], 0.95))
		end
	end
	for r = 1, #rows - 1, 2 do
		for j = 1, 5 do
			quad(s, ids[r][j], ids[r][j % 5 + 1], ids[r + 1][j % 5 + 1], ids[r + 1][j])
		end
	end
end

-- A fence that catches falling stones: steel posts along the top of a wall, and between them a net
-- hung from two cables, sagging where it has caught something.
function Shapes.net(s: Shape, at: EdgeAt, s0: number, s1: number, side: number, x: number, foot: (s: number) -> number, tall: number)
	local LONG = 16.65
	local a, b = marks(s0, s1, LONG)
	local function place(d: number, u: number): Vector3 -- u from the foot of the net to its top
		local e = at(d)
		local bay = d / LONG % 1
		local belly = 4 * bay * (1 - bay)
		local out = x - u * tall * 0.16 - belly * sin(u * pi) * (0.3 + lot(floor(d / LONG), side) * 0.9)
		return off(e, out, foot(d) + u * tall - belly * u * 0.5)
	end
	for k = a, b do
		local e = at(k * LONG)
		local y = foot(k * LONG)
		Shapes.brick(s, e, x - 0.02, x + 0.36, y - 1.2, y + tall + 0.1, -0.2, 0.2, ink(STEEL, 0.6), "ftlrb", -tall * 0.16)
	end
	local function wire(p: Vector3, q: Vector3, w: number, n: Vector3, c: number)
		local d = (q - p)
		if d.Magnitude < 0.05 then
			return
		end
		local wide = d:Cross(n).Unit * w
		quad(s, spot(s, p - wide, n, c), spot(s, p + wide, n, c), spot(s, q + wide, n, c), spot(s, q - wide, n, c))
	end
	local GRID, step = 7, 1.1
	local grey = ink(0x8B8E90, 0.75)
	for k = floor(s0 / step) - GRID, math.ceil(s1 / step) do
		for way = -1, 1, 2 do -- the diamonds of the net: wires running up to the left and to the right
			local last: Vector3? = nil
			for j = 0, GRID do
				local d = (k + (if way > 0 then j else GRID - j)) * step
				local p = if d >= s0 and d <= s1 then place(d, j / GRID) else nil
				if p and last then
					wire(last, p, 0.028, -at(d).out, grey)
				end
				last = p
			end
		end
	end
	for _, u in { 0.02, 1 } do
		local list = line(at, s0, s1, 4)
		for k = 1, #list - 1 do
			wire(place(list[k].s, u), place(list[k + 1].s, u), 0.06, -list[k].out, ink(0x8B8E90, 0.6))
		end
	end
end

-- The village rail: peeled larch poles on steel posts.
function Shapes.poles(wood: Shape, steel: Shape, white: Shape, at: EdgeAt, s0: number, s1: number, side: number, first: boolean, final: boolean)
	for _, d in { if first then s0 + 0.5 else -1, if final then s1 - 0.5 else -1 } do
		if d >= 0 then
			Shapes.brick(steel, at(d), 0.92, 1.26, -2, 2.72, -0.22, 0.22, ink(STEEL, 0.66), "ftlrb")
		end
	end
	local a, b = marks(s0, s1, BAY)
	for k = a - 1, b do
		local d0, d1 = max(k * BAY + 0.05, s0), min((k + 1) * BAY - 0.05, s1)
		if d1 - d0 < 0.2 then
			continue
		end
		for low, bar in { { 2.36, 0.43 }, { 1.12, 0.31 } } do
			local hue = blend(LARCH, 0x8A8074, lot(k, side * 3 + low))
			local bend = lot(k + 9, low) * 0.06
			Shapes.sweep(wood, line(at, d0, d1, 4.5), function(e)
				local cut = {}
				local r = bar[2] * (0.96 + bend * ((e.s / BAY) % 1))
				for j = 0, 8 do
					local t = (j / 8 * 1.62 - 0.31) * pi
					cut[j + 1] = { 0.62 - cos(t) * r, bar[1] + sin(t) * r, ink(hue, 0.82 + sin(t) * 0.16 + math.noise(e.s / 2.3, j * 1.7, k * 0.71 + low) * 0.3) }
				end
				return cut
			end, true)
			for _, d in { d0, d1 } do -- sawn ends
				local e = at(d)
				local hub = spot(wood, off(e, 0.62, bar[1]), if d == d0 then -e.on else e.on, ink(0xA08A6C, 0.9))
				local rim = {}
				for j = 0, 8 do
					local t = j / 8 * 2 * pi
					rim[j + 1] = spot(wood, off(e, 0.62 - cos(t) * bar[2] * 0.97, bar[1] + sin(t) * bar[2] * 0.97), if d == d0 then -e.on else e.on, ink(0xA08A6C, 0.75))
				end
				for j = 1, 8 do
					face(wood, hub, rim[j], rim[j + 1])
				end
			end
		end
	end
	a, b = marks(s0, s1, BAY / 2)
	for k = a, b do
		local e = at(k * BAY / 2)
		Shapes.brick(steel, e, 0.92, 1.26, -2, 2.72, -0.22, 0.22, ink(STEEL, 0.66), "ftlr")
		if k % 2 == 0 then -- the shoe two poles meet in
			for _, bar in { { 2.36, 0.47 }, { 1.12, 0.35 } } do
				Shapes.sweep(steel, { at(k * BAY / 2 - 0.34), at(k * BAY / 2 + 0.34) }, function()
					local cut = {}
					for j = 0, 6 do
						local t = (j / 6 * 1.5 - 0.25) * pi
						cut[j + 1] = { 0.62 - cos(t) * bar[2], bar[1] + sin(t) * bar[2], ink(STEEL, 0.62 + sin(t) * 0.12) }
					end
					return cut
				end, true)
			end
		end
		if k % 4 == 1 then
			Shapes.brick(white, e, 0.14, 0.24, 2.24, 2.46, -0.14, 0.14, ink(0xF4F1E2, 1.2), "ftlr")
		end
	end
end

-- Stones laid in rough courses, each its own size, face and shade, with old mortar in the joints.
-- `tall` is the height of the wall at a distance, `lean` how far it falls back for each stud up,
-- `damp` how wet a spot is.
type Wall = { x: number, long: number, high: number, lean: number, hue: number, seed: number, rough: number, tall: (s: number) -> number, damp: ((s: number, y: number) -> number)? }
function Shapes.masonry(s: Shape, at: EdgeAt, s0: number, s1: number, o: Wall): Shape
	local top = 0
	for d = s0, s1, 4 do
		top = max(top, o.tall(d))
	end
	-- What shows between the stones
	Shapes.sweep(s, line(at, s0, s1, 4), function(e)
		local h = o.tall(e.s)
		return { { o.x + 0.13, -1.6, ink(0x5C5A54, 0.6) }, { o.x + 0.13, 0.2, ink(0x6A675F, 0.7) }, { o.x + 0.13 + h * o.lean, h - 0.05, ink(0x6A675F, 0.85) } }
	end)
	local row, floor0 = 0, -0.8
	while floor0 < top do
		local high = o.high * (0.72 + lot(row * 3.1, o.seed) * 0.62)
		local long = o.long * (0.7 + high / o.high * 0.35)
		local function joint(k: number): number
			return (k + lot(row, o.seed + 5) + (lot(k, row * 7.3 + o.seed) - 0.5) * 0.7) * long
		end
		local y0 = floor0
		breathe(true)
		floor0 = if row == 0 then high else floor0 + high
		local ceiling = floor0
		for k = floor(s0 / long) - 2, math.ceil(s1 / long) + 1 do
			local d0, d1 = joint(k), joint(k + 1)
			if d1 <= s0 or d0 > s1 then
				continue
			end
			d0, d1 = max(d0, s0), min(d1, s1)
			local tall = o.tall((d0 + d1) / 2)
			-- The bed joint wavers, and here and there a stone was too low and got another on top
			local a, b = y0 + (lot(k, row + 39) - 0.5) * 0.12, min(ceiling + (lot(k, row + 40) - 0.5) * 0.12, tall)
			if b - a < 0.18 or d1 - d0 < 0.25 then
				continue
			end
			local bits = { { d0, d1, a, b } }
			if lot(k * 2.3, row + o.seed) > 0.8 and b - a > 0.5 then
				local m = a + (b - a) * (0.4 + lot(k, row) * 0.25)
				bits = { { d0, d1, a, m }, { d0, d1, m, b } }
			elseif lot(k * 2.3, row + o.seed) < 0.16 and d1 - d0 > 1.4 then
				local m = d0 + (d1 - d0) * (0.35 + lot(k, row) * 0.3)
				bits = { { d0, m, a, b }, { m, d1, a, b } }
			end
			for w, bit in bits do
				local luck = lot(k * 3.7 + w * 0.31, row * 1.9 + o.seed)
				local hue = blend(blend(o.hue, if lot(k + w, row + 3) < 0.35 then 0x7D7568 else 0x6F7377, lot(k + w * 9, row + 11) * 0.8), LICHEN, max(luck - 0.6, 0) * 1.6)
				local shade = 0.86 + lot(k + 5 * w, row * 3.3) * 0.24
				local front = o.x + (lot(k + w, row + 80) - 0.5) * o.rough
				local e0, e1 = at(bit[1]), at(bit[2])
				local ids = {}
				-- The face, pulled in at the corners, and its worn edges running back into the joint
				local least = min(bit[2] - bit[1], bit[4] - bit[3])
				local gap, soft = 0.03, min(0.07 + lot(k + w, row + 21) * 0.08, least * 0.2)
				for r, ring in { { gap, 0.13 }, { gap + soft, 0 } } do
					for c, q in { { e0, 1, bit[3] }, { e1, -1, bit[3] }, { e1, -1, bit[4] }, { e0, 1, bit[4] } } do
						local e: any = q[1]
						local cut = if r == 2 then lot(k * 5 + c, row + w) * min(0.09, least * 0.12) else 0 -- no corner is square
						local y = q[3] + (if c < 3 then ring[1] + cut else -ring[1] - cut)
						local x = front + ring[2] + y * o.lean + (if r == 2 then (lot(k * 5 + c, row) - 0.5) * o.rough * 0.7 else 0)
						local wet = if o.damp then o.damp(e.s, y) else 0
						local n = (-e.out + e.up * (o.lean + (if r == 1 then (if c < 3 then -0.8 else 0.8) else 0)) - e.on * (if r == 1 then q[2] * 0.8 else 0)).Unit
						ids[(r - 1) * 4 + c] = spot(s, off(e, x, y, q[2] * (ring[1] + cut)), n, ink(blend(hue, SOOT, wet), shade * (if r == 1 then 0.74 elseif c < 3 then 0.94 else 1.04) * (1 - wet * 0.35) * (if row == 0 and c < 3 then 0.75 else 1)))
					end
				end
				quad(s, ids[5], ids[6], ids[7], ids[8])
				for c = 1, 4 do
					local d = c % 4 + 1
					quad(s, ids[c], ids[d], ids[4 + d], ids[4 + c])
				end
			end
		end
		row += 1
	end
	return s
end

-- Slabs along the top of a wall.
function Shapes.coping(s: Shape, at: EdgeAt, s0: number, s1: number, x0: number, x1: number, thick: number, long: number, tall: (s: number) -> number, lean: number, hue: number, seed: number): Shape
	for k = floor(s0 / long), math.ceil(s1 / long) do
		local d0, d1 = max((k + lot(k, seed) * 0.3) * long, s0), min((k + 1 + lot(k + 1, seed) * 0.3) * long, s1)
		if d1 - d0 < 0.2 then
			continue
		end
		local shade, lift, shove = 0.9 + lot(k, seed + 2) * 0.2, (lot(k, seed + 4) - 0.5) * 0.07, (lot(k, seed + 6) - 0.5) * 0.1
		local c = blend(hue, LICHEN, lot(k, seed + 8) * 0.5)
		local rows = { at(d0 + 0.03), at(d1 - 0.03) }
		Shapes.sweep(s, rows, function(e)
			local y = tall(e.s) + lift
			local a, b = x0 + shove + y * lean, x1 + shove + y * lean
			return { { a + 0.1, y - 0.04, ink(c, shade * 0.5) }, { a, y - 0.02, ink(c, shade * 0.7) }, { a, y + thick - 0.06, ink(c, shade * 0.92) }, { a + 0.07, y + thick, ink(c, shade * 1.06) }, { b - 0.05, y + thick + 0.03, ink(c, shade) }, { b, y + thick - 0.06, ink(c, shade * 0.9) }, { b, y - 0.6, ink(c, shade * 0.7) } }
		end)
		for j, e in rows do
			local y, a, b = tall(e.s) + lift, x0 + shove, x1 + shove
			Shapes.brick(s, e, a + y * lean, b + y * lean, y - 0.02, y + thick - 0.03, 0, 0, ink(c, shade * 0.62), if j == 1 then "l" else "r")
		end
	end
	return s
end

-- The pillar a stone wall ends in: squared blocks, course on course, with a slab on top.
function Shapes.pier(s: Shape, e: Edge, x0: number, x1: number, tall: number, hue: number, seed: number)
	local y, k = -1.6, 0
	while y < tall - 0.1 do
		local top = min(y + 0.75 + lot(k, seed) * 0.35, tall)
		if tall - top < 0.35 then
			top = tall
		end
		local out, shade = (lot(k, seed + 1) - 0.5) * 0.08, 0.84 + lot(k, seed + 2) * 0.24
		local c = blend(blend(hue, 0x6F7377, lot(k, seed + 3) * 0.6), LICHEN, max(lot(k, seed + 4) - 0.6, 0))
		Shapes.brick(s, e, x0 - out, x1 + out, y + 0.05, top, -0.95 - out, 0.95 + out, ink(c, shade * (if y < 0.3 then 0.8 else 1)), "ftlrb")
		Shapes.brick(s, e, x0 + 0.07, x1 - 0.07, y - 0.02, y + 0.06, -0.88, 0.88, ink(0x5C5A54, 0.6), "flrb")
		y, k = top, k + 1
	end
	Shapes.brick(s, e, x0 - 0.16, x1 + 0.16, tall, tall + 0.34, -1.12, 1.12, ink(blend(hue, 0x9A9A96, 0.5), 1.02), "ftulrb")
end

-- Cast concrete: boards of the formwork show, water has run from the drains, joints every few metres.
function Shapes.cast(s: Shape, at: EdgeAt, s0: number, s1: number, side: number, x: number, lean: number, tall: (s: number) -> number, damp: (s: number, y: number) -> number): Shape
	for k = floor(s0 / BAY), math.ceil(s1 / BAY) do
		local d0, d1 = max(k * BAY + 0.05, s0), min((k + 1) * BAY - 0.05, s1)
		if d1 - d0 < 0.2 then
			continue
		end
		local shade = 0.86 + lot(k, side + 60) * 0.2
		Shapes.sweep(s, line(at, d0, d1, 1.7), function(e)
			local h, cut = tall(e.s), {}
			local function dye(y: number): number
				local wet = damp(e.s, y)
				local run = max(math.noise(e.s / 0.8, y / 11, side * 7.7) + 0.1, 0) * (0.25 + 0.75 * y / h) * 0.95 -- streaks from the top
				return ink(blend(blend(CONCRETE, SOOT, wet), 0x5E6257, run), shade * (0.94 + math.noise(e.s / 4, y / 2.5, k * 0.3) * 0.22) * (1 - wet * 0.25) * (if y < 0.4 then 0.75 else 1))
			end
			table.insert(cut, { x, -1.6, dye(0) })
			local y = 0
			while y < h - 0.5 do
				table.insert(cut, { x + y * lean, y, dye(y) })
				y += 1.05
			end
			table.insert(cut, { x + h * lean, h - 0.12, dye(h) })
			table.insert(cut, { x + h * lean + 0.12, h, ink(CONCRETE, shade * 1.04) })
			table.insert(cut, { x + h * lean + 1.2, h + 0.03, ink(CONCRETE, shade * 0.98) })
			table.insert(cut, { x + h * lean + 1.2, h - 0.7, ink(CONCRETE, shade * 0.7) })
			return cut
		end)
		for z = 0, 2 do -- what is left of the bolts that held the boards
			for y = 1.2, 5, 1.9 do
				local e = at(d0 + (d1 - d0) * (z + 0.5) / 3)
				if y < tall(e.s) - 0.5 then
					Shapes.brick(s, e, x + y * lean - 0.015, x + y * lean, y, y + 0.13, -0.065, 0.065, ink(SOOT, 0.8), "f")
				end
			end
		end
		Shapes.sweep(s, line(at, d1, min(d1 + 0.1, s1), 1), function(e) -- the joint
			local h = tall(e.s)
			return { { x + 0.1, -1.6, ink(SOOT, 0.5) }, { x + 0.1 + h * lean, h - 0.05, ink(SOOT, 0.6) } }
		end)
	end
	return s
end

-- Precast concrete barriers, end to end.
function Shapes.jersey(s: Shape, white: Shape, at: EdgeAt, s0: number, s1: number, side: number): Shape
	for k = floor(s0 / BAY), math.ceil(s1 / BAY) do
		local d0, d1 = max(k * BAY + 0.07, s0), min((k + 1) * BAY - 0.07, s1)
		if d1 - d0 < 0.3 then
			continue
		end
		local shade, shove = 0.84 + lot(k, side + 30) * 0.24, (lot(k, side + 31) - 0.5) * 0.16
		local function dye(e: Edge, y: number): number
			local mud = max(0.62 - y * 0.5, 0) + max(math.noise(e.s / 1.3, y / 3, k * 0.77), 0) * 0.5
			return ink(blend(CONCRETE, 0x6B6459, mud), shade * (1 + math.noise(e.s / 3, y, k * 0.3) * 0.16))
		end
		local rows = line(at, d0, d1, 3.4)
		Shapes.sweep(s, rows, function(e)
			local x = shove + 0.16
			return { { x, -0.4, dye(e, 0) }, { x, 0.26, dye(e, 0.26) }, { x + 0.36, 0.98, dye(e, 1) }, { x + 0.54, 2.62, dye(e, 2.6) }, { x + 0.6, 2.7, dye(e, 3) }, { x + 0.92, 2.7, dye(e, 3) }, { x + 0.98, 2.62, dye(e, 2.6) }, { x + 1.16, 0.98, dye(e, 1) }, { x + 1.52, 0.26, dye(e, 0.3) }, { x + 1.52, -0.4, dye(e, 0) } }
		end)
		for j, e in { rows[1], rows[#rows] } do -- the ends, with the steel that couples them
			local last: { number }? = nil
			for _, q in { { -0.4, 0.16, 1.68 }, { 0.26, 0.16, 1.68 }, { 0.98, 0.52, 1.32 }, { 2.62, 0.7, 1.14 }, { 2.7, 0.76, 1.08 } } do
				local n, c = if j == 1 then -e.on else e.on, ink(CONCRETE, shade * 0.7)
				local ids = { spot(s, off(e, shove + q[2], q[1]), n, c), spot(s, off(e, shove + q[3], q[1]), n, c) }
				if last then
					quad(s, last[1], last[2], ids[2], ids[1])
				end
				last = ids
			end
		end
		for _, z in { 0.27, 0.73 } do -- slots for the forks of a lorry, which let water through
			Shapes.brick(s, at(d0 + (d1 - d0) * z), shove + 0.15, shove + 0.2, -0.05, 0.22, -0.62, 0.62, ink(SOOT, 0.35), "f")
		end
		if k % 2 == 0 then
			local e = at((d0 + d1) / 2)
			Shapes.brick(white, e, shove + 0.6, shove + 0.68, 2.72, 3.02, -0.22, 0.22, ink(0xF4F1E2, 1.2), "ftlrb")
		end
	end
	return s
end

-- A bridge's edge: a concrete upstand, and a steel railing with a broad handrail.
function Shapes.railing(concrete: Shape, steel: Shape, white: Shape, at: EdgeAt, s0: number, s1: number, side: number)
	Shapes.sweep(concrete, line(at, s0, s1, 4), function(e)
		local d = 0.9 + math.noise(e.s / 6, side, 1.1) * 0.24
		return { { -0.02, -0.4, ink(SOOT, 0.8) }, { 0, 0.5, ink(CONCRETE, d * 0.86) }, { 0.1, 0.62, ink(CONCRETE, d * 1.08) }, { 1.5, 0.66, ink(CONCRETE, d) }, { 1.6, 0.56, ink(CONCRETE, d * 0.9) }, { 1.6, -1.4, ink(CONCRETE, d * 0.7) }, { 1.0, -2.2, ink(CONCRETE, d * 0.5) } }
	end)
	for _, bar in { { 3.55, 0.17, 7 }, { 2.95, 0.06, 4 }, { 2.45, 0.06, 4 }, { 1.95, 0.06, 4 }, { 1.45, 0.06, 4 } } do
		Shapes.sweep(steel, line(at, s0, s1, 4), function(e)
			local cut = {}
			for j = 0, bar[3] do
				local a = (j / bar[3] * 2 - 0.5) * pi
				cut[j + 1] = { 0.62 - cos(a) * bar[2], bar[1] + sin(a) * bar[2], ink(STEEL, 0.84 + sin(a) * 0.2 + math.noise(e.s / 5, bar[1]) * 0.1) }
			end
			return cut
		end, true)
	end
	local a, b = marks(s0, s1, BAY / 2)
	for k = a, b do
		local e = at(k * BAY / 2)
		Shapes.brick(steel, e, 0.5, 0.74, 0.6, 3.5, -0.1, 0.1, ink(STEEL, 0.72), "flrb")
		Shapes.brick(steel, e, 0.32, 0.92, 0.62, 0.7, -0.34, 0.34, ink(STEEL, 0.6), "ftlrb")
		if k % 4 == 1 then
			Shapes.brick(white, e, 0.02, 0.1, 0.3, 0.48, -0.16, 0.16, ink(0xF4F1E2, 1.2), "ftlr")
		end
	end
end

-- The raised step along a tunnel wall.
function Shapes.step(s: Shape, white: Shape, at: EdgeAt, s0: number, s1: number, side: number)
	Shapes.sweep(s, line(at, s0, s1, 4), function(e)
		local d = 0.86 + math.noise(e.s / 7, side, 3.3) * 0.2
		return { { 0, -0.6, ink(SOOT, 0.9) }, { 0.02, 0.2, ink(blend(CONCRETE, SOOT, 0.6), d) }, { 0.04, 0.66, ink(CONCRETE, d) }, { 0.14, 0.76, ink(CONCRETE, d * 1.12) }, { 3.4, 0.8, ink(CONCRETE, d * 0.9) } }
	end)
	local a, b = marks(s0, s1, BAY * 2)
	for k = a, b do
		Shapes.brick(white, at(k * BAY * 2), -0.05, 0.05, 0.34, 0.56, -0.26, 0.26, ink(0xF4F1E2, 1.25), "ftlr")
	end
end

-- Air fence: fabric cells kept full by a fan, laced end to end over whatever stands behind.
function Shapes.airfence(s: Shape, at: EdgeAt, s0: number, s1: number, side: number, colors: { number }): Shape
	local LONG = 9.6
	for k = floor(s0 / LONG), math.ceil(s1 / LONG) do
		local d0, d1 = max(k * LONG + 0.04, s0), min((k + 1) * LONG - 0.04, s1)
		if d1 - d0 < 0.5 then
			continue
		end
		local hue = colors[k % #colors + 1]
		Shapes.sweep(s, line(at, d0, d1, 1.4), function(e)
			local u = math.clamp((e.s - k * LONG) / LONG, 0, 1)
			local plump = min(min(u, 1 - u) / 0.09, 1)
			plump = 1 - (1 - plump) ^ 2
			local cut = {}
			for j = 0, 12 do -- three cells, one on another
				local y = j / 12 * 3.7
				local cell = math.abs(sin(j / 12 * 3 * pi)) ^ 0.6
				local crease = math.noise(e.s * 1.1, y * 1.3, k * 3.1) * 0.09
				local mud = max(0.75 - y, 0) * 0.6 + max(math.noise(e.s / 2, y, k), 0) * 0.18
				cut[j + 1] = { 0.5 - cell * 0.42 * plump + crease, y * (0.93 + plump * 0.07), ink(blend(hue, 0x77726A, mud), 0.7 + cell * 0.3 + crease) }
			end
			table.insert(cut, { 1.05, 3.86 * (0.93 + plump * 0.07), ink(hue, 1.02) })
			table.insert(cut, { 1.7, 3.5, ink(hue, 0.9) })
			table.insert(cut, { 1.9, 0, ink(hue, 0.6) })
			return cut
		end, true)
	end
	return s
end

-- Straw bales in two courses, laid like bricks and tied with twine.
function Shapes.bales(s: Shape, at: EdgeAt, s0: number, s1: number, side: number): Shape
	local LONG, HIGH = 4.1, 1.55
	for row = 0, 1 do
		for k = floor(s0 / LONG) - 1, math.ceil(s1 / LONG) do
			local d0 = (k + row * 0.5) * LONG
			if d0 < s0 or d0 + LONG > s1 + 1 or (row == 1 and lot(k, side + 90) < 0.05) then
				continue
			end
			local mid = at(d0 + LONG / 2)
			-- Nobody set them quite straight
			local skew = (lot(k, row + 94) - 0.5) * 0.09
			local e = { p = mid.p, out = (mid.out + mid.on * skew).Unit, on = (mid.on - mid.out * skew).Unit, up = mid.up, s = mid.s }
			local x, y = 0.06 + lot(k, row + 91) * 0.22, row * HIGH - 0.04
			local hue = blend(0xBDB08A, 0x9D9680, lot(k, row + 92))
			local shade = 0.86 + lot(k, row + 93) * 0.22
			local rows = {}
			for j = 0, 12 do
				rows[j + 1] = { p = off(e, 0, 0, (j / 12 - 0.5) * (LONG - 0.07)), out = e.out, up = e.up, on = e.on, s = j }
			end
			Shapes.sweep(s, rows, function(_, j)
				-- Packed in flakes, each with its own shade; the corners are soft
				local trim = if j == 1 or j == 13 then 0.09 else 0
				local flake = shade * (0.72 + lot(k * 13 + j, row + 95) * 0.42)
				local r = 0.13 + trim
				local puff = (lot(k + j, row + 96) - 0.5) * 0.05 + trim
				return {
					{ x + puff + 0.06, y + 0.02, ink(hue, flake * 0.62) }, { x + puff, y + r, ink(hue, flake * 0.86) }, { x + puff, y + HIGH - r, ink(hue, flake) },
					{ x + puff + r, y + HIGH - trim, ink(hue, flake * 1.06) }, { x + 1.6, y + HIGH - trim, ink(hue, flake * 1.02) }, { x + 1.72, y + HIGH - 0.2, ink(hue, flake * 0.9) }, { x + 1.72, y, ink(hue, flake * 0.6) },
				}
			end)
			for j, r in { rows[1], rows[13] } do
				Shapes.brick(s, r, x + 0.13, x + 1.6, y + 0.1, y + HIGH - 0.13, 0, 0, ink(hue, shade * 0.7), if j == 1 then "l" else "r")
			end
			for _, z in { -LONG * 0.2, LONG * 0.2 } do
				Shapes.brick(s, e, x - 0.03, x + 1.6, y + 0.04, y + HIGH + 0.02, z - 0.02, z + 0.02, ink(0x6E6248, 0.8), "ft")
			end
			-- Loose straw, on the face and along the upper edge
			for j = 1, 16 do
				local function r(n: number): number
					return lot(k * 31 + j, row * 9 + n)
				end
				local rim = j > 8
				local p = off(e, x + (if rim then 0.1 + r(1) * 0.5 else 0), y + (if rim then HIGH - 0.04 else 0.15 + r(2) * 1.2), (r(3) - 0.5) * (LONG - 0.4))
				local way = (e.out * (if rim then r(4) - 0.9 else -0.25) + e.up * (if rim then 0.35 + r(5) * 0.5 else r(5) - 0.7) + e.on * (r(6) - 0.5) * 1.6).Unit
				local thin = way:Cross(e.out).Unit * 0.022
				local c = ink(if r(7) > 0.5 then 0xCDC093 else 0x8F8360, 0.9)
				local tip = spot(s, p + way * (0.2 + r(8) * 0.3), -e.out, c)
				local a, b = spot(s, p - thin, -e.out, c), spot(s, p + thin, -e.out, c)
				face(s, a, b, tip)
				face(s, b, a, tip)
			end
		end
	end
	return s
end

-- An open channel of concrete between the tarmac and the kerb, dished and dark along the middle,
-- with a kerbstone behind it where `kind` is 2. Every GULLY studs iron covers a drain.
Shapes.GULLY = 78
function Shapes.gutter(s: Shape, iron: Shape, at: EdgeAt, s0: number, s1: number, side: number, kind: number, wet: number)
	Shapes.sweep(s, line(at, s0, s1, 4), function(e)
		local d = 0.86 + math.noise(e.s / 5, side, 7.1) * 0.22
		local leaf = max(math.noise(e.s / 11, side * 4, 2.6), 0) * 0.7
		local bed = blend(blend(CONCRETE, SOOT, 0.45 + wet * 0.35), EARTH, leaf)
		local cut = { { -1.28, 0.02, ink(SOOT, 0.8) }, { -1.22, 0.07, ink(CONCRETE, d) }, { -1.0, 0.06, ink(CONCRETE, d * 0.95) }, { -0.7, 0.05, ink(bed, d * 0.9) }, { -0.42, 0.05, ink(bed, d * 0.8) }, { -0.2, 0.06, ink(bed, d * 0.95) } }
		if kind == 2 then
			table.insert(cut, { -0.14, 0.08, ink(SOOT, 0.7) })
			table.insert(cut, { -0.12, 0.36, ink(STONE, d * 0.95) })
			table.insert(cut, { -0.02, 0.44, ink(STONE, d * 1.12) })
			table.insert(cut, { 0.4, 0.45, ink(STONE, d) })
			table.insert(cut, { 0.42, -0.6, ink(STONE, d * 0.7) })
		else
			table.insert(cut, { 0.02, 0.08, ink(CONCRETE, d) })
			table.insert(cut, { 0.1, -0.5, ink(CONCRETE, d * 0.7) })
		end
		return cut
	end)
	-- Joints between lengths
	local a, b = marks(s0, s1, 6.66)
	for k = a, b do
		Shapes.brick(s, at(k * 6.66), -1.23, if kind == 2 then 0.4 else 0.02, 0.055, if kind == 2 then 0.46 else 0.085, -0.035, 0.035, ink(SOOT, 0.55), "t")
		if kind == 2 then
			Shapes.brick(s, at(k * 6.66), -0.135, -0.1, 0.05, 0.4, -0.035, 0.035, ink(SOOT, 0.55), "f")
		end
	end
	a, b = marks(s0, s1, Shapes.GULLY)
	for k = a, b do
		local e = at(k * Shapes.GULLY)
		Shapes.brick(iron, e, -1.36, -0.12, 0.02, 0.095, -0.95, 0.95, ink(0x55534F, 1), "ftlr")
		Shapes.brick(iron, e, -1.26, -0.22, 0.03, 0.1, -0.84, 0.84, ink(BLACK, 0.35), "t")
		for j = 0, 6 do -- bars lie across the way wheels go
			local z = -0.72 + j * 0.24
			Shapes.brick(iron, e, -1.26, -0.22, 0.05, 0.115, z - 0.065, z + 0.065, ink(0x6B6964, 0.9 + lot(j, k) * 0.2), "tlr")
		end
	end
end

-- The low kerb a rider may clip, on the inside of the few bends that need one: cast blocks, red
-- and white by turns, scuffed by boards and faded.
function Shapes.apex(s: Shape, at: EdgeAt, s0: number, s1: number, side: number)
	local LONG = 6.66
	for k = floor(s0 / LONG), math.ceil(s1 / LONG) do
		local d0, d1 = max(k * LONG, s0), min((k + 1) * LONG - 0.06, s1)
		if d1 - d0 < 0.2 then
			continue
		end
		Shapes.sweep(s, line(at, d0, d1, 1.7), function(e)
			local cut = {}
			for j, q in { { -1.3, 0 }, { -1.26, 0.07 }, { -0.8, 0.12 }, { -0.3, 0.2 }, { 0.02, 0.24 }, { 0.12, -0.4 } } do
				local bare = max(math.noise(e.s / 1.3, j * 0.9, side * 2.2) + 0.12, 0) * 1.5
				cut[j] = { q[1], q[2], ink(blend(if k % 2 == 0 then 0x94443A else 0xD6D2C6, CONCRETE, bare), 0.9 + lot(k, j) * 0.1) }
			end
			return cut
		end)
	end
end

-- The strip between tarmac and hillside: chippings, then earth, down to the land. `land` is how
-- high the land lies `x` studs out, measured from the edge.
function Shapes.verge(s: Shape, at: EdgeAt, s0: number, s1: number, side: number, from: number, land: (e: Edge, x: number) -> number, soil: number): Shape
	return Shapes.sweep(s, line(at, s0, s1, 4), function(e)
		local n = math.noise(e.s / 6.3, side * 3.1, 5.5)
		local creep = if from == 0 then -0.25 - max(n, 0) * 1.1 else from
		local far = land(e, 9.5) - 1.2
		local near = math.clamp(land(e, 5) + 0.5, -2.6, -0.3)
		local c = 0.9 + math.noise(e.s / 2.7, side, 0.4) * 0.3
		return {
			{ creep, 0.045, ink(blend(GRAVEL, soil, 0.1), c) }, { max(creep + 0.6, 0.5), 0.06, ink(GRAVEL, c * 1.05) }, { 1.7, 0.02 + n * 0.12, ink(blend(GRAVEL, soil, 0.35), c * 0.96) },
			{ 2.9, -0.2 + n * 0.3, ink(blend(GRAVEL, soil, 0.8), c * 0.92) }, { 5, near + n * 0.4, ink(soil, c * 0.9) }, { 9.5, far, ink(soil, 0.85) },
		}
	end, true)
end

-- What fills the space behind a retaining wall, from its top back to the hill. Where the wall ends
-- (`first`, `final`) it slides out into the slope a few studs further on.
function Shapes.backfill(s: Shape, at: EdgeAt, s0: number, s1: number, x: (s: number) -> number, tall: (s: number) -> number, land: (e: Edge, x: number) -> number, hue: number, first: boolean, final: boolean): Shape
	local OUT = 9
	return Shapes.sweep(s, line(at, if first then s0 - OUT else s0, if final then s1 + OUT else s1, if first or final then 2 else 4), function(e)
		local h, x0 = tall(e.s), x(e.s)
		local back = max(land(e, 11), h * 0.4)
		local n = math.noise(e.s / 5, x0, 8.8)
		local c = 0.94 + n * 0.16
		local cut = { { x0, h - 0.5, ink(hue, 0.7) }, { x0 + 0.1, h + 0.12 + n * 0.2, ink(hue, c) }, { x0 + 1.4, h + 0.3 + (back - h) * 0.12 + n * 0.5, ink(hue, c * 1.03) }, { 7, h + (back - h) * 0.6 + n * 0.6, ink(hue, c) }, { 12, land(e, 12) - 1.2, ink(hue, 0.9) } }
		local past = max(s0 - e.s, e.s - s1) / OUT
		if past > 0 then
			local u = min(past * 1.05 + n * 0.1 * past, 1)
			u = u * u * (3 - 2 * u)
			for j = 1, 4 do
				local p = cut[j]
				p[1] += (5 - j) * 0.45 * u
				p[2] += (land(e, p[1]) - (if j == 1 then 1.2 else 0.5) - p[2]) * u
				p[3] = ink(hue, if j == 1 then 0.8 else c)
			end
		end
		return cut
	end, true)
end

-- A broken block of packed snow, its corners knocked off square, lying as it fell.
local function clod(s: Shape, at: Vector3, r: number, seed: number, c: number)
	local turn = CFrame.Angles(lot(seed, 1) * 0.9 - 0.45, lot(seed, 2) * 6.3, lot(seed, 3) * 0.9 - 0.45)
	local size = V(0.8 + lot(seed, 4) * 0.6, 0.5 + lot(seed, 5) * 0.5, 0.6 + lot(seed, 6) * 0.5) * r
	local p = {}
	for k = 0, 7 do
		local x, y, z = k % 2 * 2 - 1, k // 2 % 2 * 2 - 1, k // 4 * 2 - 1
		local worn = if y > 0 then 0.55 + lot(seed + k, 7) * 0.45 else 0.95 + lot(seed + k, 7) * 0.2
		p[k + 1] = at + turn * V(x * size.X * worn, y * size.Y * (0.8 + lot(seed + k, 8) * 0.3), z * size.Z * worn)
	end
	for q, side in { { 3, 4, 8, 7 }, { 1, 2, 4, 3 }, { 5, 6, 8, 7 }, { 1, 3, 7, 5 }, { 2, 4, 8, 6 } } do
		local a, b, d = p[side[1]], p[side[2]], p[side[4]]
		local n = (b - a):Cross(d - a)
		n = if n.Magnitude > 1e-6 then n.Unit else Vector3.yAxis
		n = if n:Dot((a + p[side[3]]) / 2 - at) < 0 then -n else n
		local ids = {}
		for w, corner in side do
			ids[w] = spot(s, p[corner], n, ink(c, if q == 1 then 1.03 else 0.8 + lot(seed, q + 9) * 0.14))
		end
		quad(s, ids[1], ids[2], ids[3], ids[4])
	end
end

-- Snow the blower has thrown up. Its face is cut sheer and scalloped by the blower's drum: each fall
-- of the winter is a layer in it, some clean, some grey, with a band of grit from the dry days
-- between two of them. Pieces have broken out of the face and the crown and lie at the foot in the
-- brown slush. `tall` is its height; under half a stud it is a grey rind that is melting. `front` is
-- how far out its foot stands, and how whole the face is there: 1 where it must cover something.
function Shapes.plough(s: Shape, at: EdgeAt, s0: number, s1: number, side: number, tall: (s: number) -> number, land: (e: Edge, x: number) -> number, front: (s: number) -> (number, number)): Shape
	local STEP, SPLASH, GRIT, OLD = 1.2, 0x7F7A71, 0x6F6557, 0xA9ACAE
	local rows = line(at, s0, s1, STEP)
	local step = (s1 - s0) / (#rows - 1)
	table.insert(rows, 1, at(max(s0 - step, 0))) -- one more at either end, for the light to run on over the joint
	table.insert(rows, at(s1 + step))
	local top = 0
	for _, e in rows do
		top = max(top, tall(e.s))
	end
	local levels: { number }, y = {}, 0.85
	while y < top * 1.1 do
		table.insert(levels, y)
		y += 0.6 + lot(#levels, side + 2) * 0.95
	end
	local function broken(d: number): boolean -- where a slab has come out of the crown
		return lot(floor(d / 3.7), side + 12) < 0.24
	end
	local function crest(d: number, h: number): number
		local much = min(h / 2, 1)
		local high = h * (1 + math.noise(d / 27, side * 2.7, 1.3) * 0.26)
			+ (math.noise(d / 3.3, side * 6.1, 4.2) * 0.4 + (lot(floor(d / 2.3), side + 9) - 0.5) * 0.44) * much
		if h > 1.6 and broken(d) then
			high -= 0.4 + lot(floor(d / 3.7), side + 13) * 0.8
		end
		return max(high, 0.03)
	end
	local grid: { { { number } } } = {}
	for k, e in rows do
		breathe(true)
		local h, d = tall(e.s), e.s
		local foot, sound = front(d)
		local slow, quick, block = math.noise(d / 27, side * 2.7, 1.3), math.noise(d / 3.3, side * 6.1, 4.2), lot(floor(d / 2.3), side + 9) - 0.5
		local high = crest(d, h)
		local bulk, fresh = min(high, 1), math.clamp((h - 0.6) / 1.6, 0, 1) -- old remnants are grey all through
		local splash = 1.5 + math.noise(d / 5.7, side, 9.4) * 1.1 -- how high wheels have thrown the slush
		local drum = math.abs(math.sin(d * 0.62 + slow * 3)) * 0.2 * bulk
		local run = max(math.noise(d / 1.7, side * 8.8, 2.4), 0) -- dirt washed down the face
		local function gone(q: number, level: number): number -- how much of the face has fallen out here
			local r = lot(floor(d / 2.7 + level * 0.37), level * 3 + side)
			return if r > 0.7 then (r - 0.45) * bulk else 0
		end
		local function face(q: number, level: number): number -- how far out the face stands at a height
			local rough = drum + gone(q, level) + ((lot(level, side + 5) - 0.5) * 0.3 + math.noise(d / 1.3, q * 0.8, side) * 0.3) * bulk
			return foot + 0.26 + 0.17 * q / high ^ 0.5 + rough * (1 - sound)
		end
		local function dye(q: number, level: number, grit: number): number
			local dull = lot(level, side) ^ 1.5 * 0.75 + (1 - fresh) * 0.5 + run * 0.35
			local c = blend(SNOW, OLD, if gone(q, level) > 0 then 0.05 else min(dull, 0.9))
			local mud = math.clamp((splash - q) / 1.3, 0, 1) * 0.85 + math.noise(d / 1.4, q * 1.7, side * 3) * 0.3
			return blend(blend(c, GRIT, grit), SPLASH, math.clamp(mud, 0, 0.9))
		end
		local toe = foot - (0.32 + max(quick, -0.4) * 0.6 + (block + 0.5) * 0.3) * min(h + 0.35, 1.25)
		local cut: { { number } } = {
			{ toe, 0.05, ink(0x4E4B47, 0.86) }, { toe + 0.2, 0.05 + bulk * 0.12, ink(blend(SLUSH, SPLASH, 0.6), 0.8) },
			{ foot + 0.08, 0.07 + bulk * (0.3 + max(quick, 0) * 0.45), ink(blend(SPLASH, SNOW, 0.08 + fresh * 0.14), 0.92) },
		}
		for level, mid in levels do
			local q = mid + math.noise(d / 41, level * 3.3, side) * 0.7 + math.noise(d / 9, level * 1.7, side) * 0.34
			local line = (0.35 + lot(level, side + 3) * 0.6) * math.clamp(0.6 + math.noise(d / 6.1, level * 2.1, side) * 2.2, 0, 1)
			local thick = 0.1 + lot(level, side + 7) * 0.12
			for j, up in { -thick, 0, thick } do
				local v = math.clamp(q + up, 0.12 + bulk * 0.3, max(high - 0.03, 0.12 + bulk * 0.3))
				local lies, own = q + up < high - 0.05, if j == 3 then level + 1 else level
				table.insert(cut, { face(v, own) + (if j == 2 then 0.09 else 0), v, ink(dye(v, own, if not lies then 0.03 elseif j == 2 then line else line * 0.35), if j == 2 and lies then 0.9 else 0.99) })
			end
		end
		local x = face(high, #levels + 1)
		local clean = ink(blend(SNOW, SLUSH, (1 - fresh) * 0.4), 1.02)
		table.insert(cut, { x + 0.04, high, ink(blend(SNOW, SLUSH, (1 - fresh) * 0.4 + 0.08), 1) })
		table.insert(cut, { x + 0.45, high + (0.08 + max(quick, 0) * 0.3 + block * 0.12) * bulk, clean })
		table.insert(cut, { x + 1.7 + min(high, 2) * 0.4, high * (1.05 + slow * 0.1) + quick * 0.25 * bulk, clean })
		local rest = max(land(e, 6.5) + 0.7, -3)
		table.insert(cut, { foot + 4.6, max(high * 0.74, rest) + slow * 0.4, clean })
		table.insert(cut, { 10, land(e, 10) - 1.2, ink(SNOW, 0.96) })
		grid[k] = cut
	end
	local function place(k: number, j: number): Vector3
		return off(rows[k], grid[k][j][1], grid[k][j][2])
	end
	local last: { number }? = nil
	for k = 2, #rows - 1 do
		local e, row = rows[k], {}
		local m = #grid[k]
		for j = 1, m do
			local n = (place(k + 1, j) - place(k - 1, j)):Cross(place(k, min(j + 1, m)) - place(k, max(j - 1, 1)))
			n = if n.Magnitude > 1e-4 then n.Unit else e.up
			row[j] = spot(s, place(k, j), if n:Dot(e.up - e.out) < 0 then -n else n, grid[k][j][3])
		end
		if last then
			for j = 1, m - 1 do
				quad(s, last[j], last[j + 1], row[j + 1], row[j])
			end
		end
		last = row
	end
	-- What broke out of the crown lies in a heap below the gap; elsewhere a lump here and there
	local GAP = 0.8
	local a, b = marks(s0, s1, GAP)
	for k = a, b do
		local d = k * GAP + lot(k, side + 50) * 0.7
		local h = tall(d)
		if h < 0.8 or d >= s1 or lot(k, side + 52) > (if h > 1.6 and broken(d) then 0.75 else 0.13) then
			continue
		end
		local up = lot(k, side + 51) > 0.8
		local r = (0.12 + lot(k, side + 53) ^ 2 * 0.46) * min(h / 2.4, 1)
		local foot = front(d)
		local out = foot + (if up then 0.8 + 0.17 * h ^ 0.5 + lot(k, side + 54) * 0.7 else 0.08 - lot(k, side + 54) * 0.6)
		clod(s, off(at(d), out, if up then crest(d, h) + 0.02 else 0.05 + r * 0.25), r, k * 7 + side, blend(SNOW, SPLASH, if up then 0.06 else 0.12 + lot(k, side + 56) * 0.45))
	end
	return s
end

-- Snow lying along the top of a rail or a wall.
function Shapes.capping(s: Shape, at: EdgeAt, s0: number, s1: number, side: number, x0: number, x1: number, y: (s: number) -> number, deep: number): Shape
	return Shapes.sweep(s, line(at, s0, s1, 2), function(e)
		-- Gone in places, where wind or a passing sleeve took it
		local n = math.noise(e.s / 7.7, side * 5.3, 6.6)
		local d = deep * math.clamp((n + 0.28) * 3, 0.02, 1) * (1 + math.noise(e.s / 1.3, side, 3) * 0.4)
		local h, w = y(e.s), (x1 - x0)
		return { { x0 + w * 0.06, h - 0.03, ink(SNOW, 0.82) }, { x0 - 0.02, h + d * 0.45, ink(SNOW, 0.95) }, { x0 + w * 0.24, h + d * 0.95, ink(SNOW, 1.02) }, { x0 + w * 0.7, h + d, ink(SNOW, 1.02) }, { x1, h + d * 0.4, ink(SNOW, 0.95) }, { x1, h - 0.03, ink(SNOW, 0.85) } }
	end, true)
end

---------------------------------------------------------------- into Roblox

-- Moves a shape so the middle of its box is the origin, which is where a part's CFrame sits,
-- and turns every face to look the way its normals point. Returns how far it moved and its size.
-- `first` as for `Shapes.bake`; without it, it is all done in one go.
function Shapes.centre(s: Shape, pause: ((first: boolean?) -> ())?, first: boolean?): (Vector3, Vector3)
	local low, high = s.p[1], s.p[1]
	for _, p in s.p do
		low, high = low:Min(p), high:Max(p)
	end
	local mid = (low + high) / 2
	for k, p in s.p do
		s.p[k] = p - mid
	end
	local f = s.f
	for k = 1, #f, 3 do
		local a, b, c = f[k], f[k + 1], f[k + 2]
		if (s.p[b] - s.p[a]):Cross(s.p[c] - s.p[a]):Dot(s.n[a] + s.n[b] + s.n[c]) < 0 then
			f[k + 1], f[k + 2] = c, b
		end
		if pause and k % 768 == 1 then
			pause(first)
		end
	end
	return mid, high - low
end

local MADE = Enum.CreateContentResult.Success
local WEAVE = 1.6 -- how often a material repeats in a stud on sculpted things

-- Gives a mesh the bones its shape names, and each point its share of them.
local function bones(mesh: any, s: Shape, ps: { number }, offset: Vector3)
	local ids: { [number]: number } = {}
	local rig = s.rig :: { any }
	local function bone(i: number): number
		if not ids[i] then
			local r = rig[i]
			ids[i] = mesh:AddBone({ Name = r.name, ParentId = if r.parent then bone(r.parent) else nil, CFrame = r.bind - offset, Virtual = false })
		end
		return ids[i]
	end
	for k, list in s.j :: any do
		local own = table.create(#list)
		for q, i in list do
			own[q] = bone(i)
		end
		mesh:SetVertexBones(ps[k], own)
		mesh:SetVertexBoneWeights(ps[k], (s.w :: any)[k])
		if k % 256 == 0 then
			breathe()
		end
	end
	return ids
end

-- Handing over a mesh point by point costs more than the rest of making it, so points and faces go
-- to the engine in bunches. Should it not take them as described, that shows in the first bunch, and
-- from then on they go one by one.
local BUNCH = 256
local bunched, proven = true, false
local SINGLE = { Vertex = "AddVertex", Normal = "AddNormal", UV = "AddUV", Color = "AddColor" }

local function add(mesh: any, kind: string, list: { any }, first: boolean?): { number }
	local ids = table.create(#list)
	for from = 1, #list, BUNCH do
		local to = math.min(from + BUNCH - 1, #list)
		if bunched and kind ~= "Color" then -- of colours there are few, and each brings a second value
			local some, what = table.move(list, from, to, 1, {}), (Enum :: any).MeshAttribute[kind]
			local got = mesh:BatchAdd(what, some)
			assert(#got == #some, `{#got} ids for {#some} of {kind}`)
			table.move(got, 1, #got, from, ids)
		else
			local one = mesh[SINGLE[kind]]
			for k = from, to do
				ids[k] = if kind == "Color" then one(mesh, list[k], 1) else one(mesh, list[k])
			end
		end
		breathe(first)
	end
	return ids
end

type Corners = { { number } }
-- `corners` holds the points of each face, and each list of `given` what else those corners have.
local function faces(mesh: any, corners: Corners, given: { [string]: Corners }, first: boolean?)
	for from = 1, #corners, BUNCH do
		local to = math.min(from + BUNCH - 1, #corners)
		if bunched then
			local got = mesh:BatchAdd((Enum :: any).MeshAttribute.Face, table.move(corners, from, to, 1, {}))
			assert(#got == to - from + 1, `{#got} ids for {to - from + 1} faces`)
			for _, list in given do
				mesh:BatchSetFaceAttributes(got, table.move(list, from, to, 1, {}))
			end
			if not proven then
				local points, normals = mesh:GetFaceVertices(got[#got]), mesh:GetFaceNormals(got[#got])
				for q = 1, 3 do
					assert(points[q] == corners[to][q] and normals[q] == given.SetFaceNormals[to][q], "a face came out otherwise")
				end
				proven = given.SetFaceColors ~= nil -- only a mesh with shades has tried everything
			end
		else
			for k = from, to do
				local c = corners[k]
				local id = mesh:AddTriangle(c[1], c[2], c[3])
				for set, list in given do
					mesh[set](mesh, id, list[k])
				end
			end
		end
		breathe(first)
	end
end

-- Fills a mesh with a shape that has shades. Cloth is textured from the side each face looks to.
local function shaded(mesh: any, s: Shape, c: { number }, first: boolean?): { number }
	local inks: { Color3 }, tints: { Vector2 } = {}, {}
	local cs, ink: { [number]: number } = {}, {}
	for k, v in c do
		if not ink[v] then
			table.insert(inks, Color3.new(math.min(v // 65536 / 200, 1), math.min(v // 256 % 256 / 200, 1), math.min(v % 256 / 200, 1)))
			ink[v] = #inks
		end
		cs[k] = ink[v]
	end
	local ps, ns, ids = add(mesh, "Vertex", s.p, first), add(mesh, "Normal", s.n, first), add(mesh, "Color", inks, first)
	local uv: { { [number]: number } } = { {}, {}, {} }
	local f, weave = s.f, s.weave or WEAVE
	local given = if s.t and #s.t == #s.p then s.t else nil
	local corners: Corners, normals: Corners, colors: Corners, maps: Corners = {}, {}, {}, {}
	for k = 1, #f, 3 do
		local a, b, d = f[k], f[k + 1], f[k + 2]
		local i = (k + 2) // 3
		corners[i], normals[i] = { ps[a], ps[b], ps[d] }, { ns[a], ns[b], ns[d] }
		colors[i] = { ids[cs[a]], ids[cs[b]], ids[cs[d]] }
		local n = s.n[a] + s.n[b] + s.n[d]
		local x, y, z = math.abs(n.X), math.abs(n.Y), math.abs(n.Z)
		local axis = if y > x and y > z then 2 elseif x > z then 1 else 3
		local own, map = uv[if given then 1 else axis], { a, b, d }
		for q, point_ in map do
			if not own[point_] then
				local p = s.p[point_]
				table.insert(tints, if given then given[point_] elseif axis == 1 then V2(p.Z, p.Y) * weave elseif axis == 2 then V2(p.X, p.Z) * weave else V2(p.X, p.Y) * weave)
				own[point_] = #tints
			end
			map[q] = own[point_]
		end
		maps[i] = map
		if i % BUNCH == 0 then
			breathe(first)
		end
	end
	local ts = add(mesh, "UV", tints, first)
	for _, map in maps do
		map[1], map[2], map[3] = ts[map[1]], ts[map[2]], ts[map[3]]
	end
	faces(mesh, corners, { SetFaceNormals = normals, SetFaceColors = colors, SetFaceUVs = maps }, first)
	return ps
end

-- Puts all of a shape into an empty mesh. Returns the ids of its texture points, and its bones.
local function fill(mesh: any, s: Shape, offset: Vector3, first: boolean?): ({ number }, { [number]: number }?)
	if s.c then
		local ps = shaded(mesh, s, s.c, first)
		return {}, if s.j then bones(mesh, s, ps, offset) else nil
	end
	local ps, ns, ts = add(mesh, "Vertex", s.p, first), add(mesh, "Normal", s.n, first), add(mesh, "UV", s.t, first)
	local corners: Corners, normals: Corners, maps: Corners = {}, {}, {}
	for k = 1, #s.f, 3 do
		local a, b, c = s.f[k], s.f[k + 1], s.f[k + 2]
		table.insert(corners, { ps[a], ps[b], ps[c] })
		table.insert(normals, { ns[a], ns[b], ns[c] })
		table.insert(maps, { ts[a], ts[b], ts[c] })
	end
	faces(mesh, corners, { SetFaceNormals = normals, SetFaceUVs = maps }, first)
	return ts, nil
end

-- Roblox sets aside room for the largest possible mesh each time one is opened for editing, so
-- only a few fit at once. Whoever comes when they are taken waits here for a turn, and gives it
-- back as soon as the mesh is closed again.
local TURNS, PATIENCE = 3, 20
local open, held = 0, 0 -- being filled now, and kept open by whoever asked with `keep`
Shapes.short = -math.huge -- when a mesh last had to wait for room
local urgent, others = 0, 0 -- while any that go first are waiting, everyone else shares one turn

-- The shape as something a part can be made of, and what goes with it. Nil if there is no room.
local function cast(s: Shape, offset: Vector3, keep: boolean?, first: boolean?): (any?, any?, any, any)
	local ok, mesh = pcall(AssetService.CreateEditableMesh, AssetService)
	local deadline = os.clock() + PATIENCE
	while ok and not mesh and os.clock() < deadline do -- the room of the last one is not free at once
		if os.clock() > deadline - PATIENCE + 1 then
			Shapes.short = os.clock()
		end
		task.wait(0.15)
		ok, mesh = pcall(AssetService.CreateEditableMesh, AssetService)
	end
	if not ok then
		Shapes.failed = true
		return nil
	elseif not mesh then
		return nil -- out of budget for now
	end
	local together = bunched
	local filled, ts, skin = pcall(fill, mesh, s, offset, first)
	if not filled then
		mesh:Destroy()
		if not together or proven then -- bunches are known to work, so the shape itself is at fault
			error(ts, 0)
		end
		if bunched then
			bunched = false
			warn("Slopeline: meshes are filled point by point: " .. tostring(ts))
		end
		return cast(s, offset, keep, first)
	end
	local content = Content.fromObject(mesh)
	if keep then
		held += 1
		return content, mesh, ts, skin
	end
	-- A fixed copy, bones and all, needs the mesh no longer. Without one it would hold its place for good.
	local fine, result, cheap = pcall(AssetService.CreateDataModelContentAsync, AssetService, content)
	if not fine or result ~= MADE then
		task.wait(0.5)
		fine, result, cheap = pcall(AssetService.CreateDataModelContentAsync, AssetService, content)
	end
	mesh:Destroy()
	if fine and result == MADE then
		return cheap, nil, nil, skin
	end
	return nil
end

-- Closes a mesh that was made with `keep`, which gives its place back.
function Shapes.close(mesh: any)
	held -= 1
	mesh:Destroy()
end

-- Makes a MeshPart of a shape. Yields. `keep` leaves the mesh editable and returns it with
-- its UV ids, for surfaces that move; `Shapes.close` it when done. `first` goes before most that
-- is not. Nil when Roblox will not allow it.
function Shapes.bake(s: Shape, keep: boolean?, first: boolean?): (MeshPart?, Vector3, any?, { number }?)
	local offset = Shapes.centre(s, breathe, first)
	urgent += if first then 1 else 0
	while open >= math.max(TURNS - held, 1) or urgent > 0 and others > 0 and not first do
		task.wait()
	end
	urgent -= if first then 1 else 0
	if Shapes.failed then
		return nil, offset
	end
	open += 1
	others += if first then 0 else 1
	local fine, content, mesh, ts, skin = pcall(cast, s, offset, keep, first)
	open -= 1
	others -= if first then 0 else 1
	if not fine then
		error(content, 0)
	elseif not content then
		return nil, offset
	end
	local function make(): MeshPart
		return AssetService:CreateMeshPartAsync(content, { CollisionFidelity = Enum.CollisionFidelity.Box, RenderFidelity = Enum.RenderFidelity.Precise })
	end
	local made, part = pcall(make)
	if not made then -- once more, before a whole stretch of road is thrown away for one part of it
		task.wait(1)
		made, part = pcall(make)
	end
	if not made then
		if mesh then
			Shapes.close(mesh)
		end
		return nil, offset
	end
	if skin then
		local fine_, bends = pcall(function()
			return (part :: any).HasSkinnedMesh
		end)
		if not fine_ or not bends then
			Shapes.stiff = true
			part:Destroy()
			if mesh then
				Shapes.close(mesh)
			end
			return nil, offset
		end
		-- The mesh follows Bone instances that carry the names of its bones
		local made_: { [number]: Bone } = {}
		local function bone(i: number): Bone
			if not made_[i] then
				local r = (s.rig :: any)[i]
				local b = Instance.new("Bone")
				b.Name = r.name
				b.CFrame = if r.parent then (s.rig :: any)[r.parent].bind:ToObjectSpace(r.bind) else r.bind - offset
				b.Parent = if r.parent then bone(r.parent) else part
				made_[i] = b
			end
			return made_[i]
		end
		for i in skin do
			bone(i)
		end
	end
	part.Anchored = true
	part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
	part.DoubleSided = s.c ~= nil -- one looks up sleeves and into hoods
	return part, offset, if keep then mesh else nil, if keep then ts else nil
end

return Shapes

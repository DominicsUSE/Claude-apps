--!nonstrict
--!optimize 2
-- Meshes built by code: trees, rocks, plants and strips of road. The shape functions are
-- plain geometry and know nothing of Roblox; `Shapes.bake` turns one into a MeshPart.

local AssetService = game:GetService("AssetService")

local Shapes = {}

local V, V2 = Vector3.new, Vector2.new
local sin, cos, pi = math.sin, math.cos, math.pi

-- f: three indices a face. c: a shade for every point, 0xRRGGBB with 200 as plain, and then the
-- texture coordinates in t may be left out: they are then worked out from where each face looks,
-- `weave` repeats to a stud.
export type Shape = { p: { Vector3 }, n: { Vector3 }, t: { Vector2 }, f: { number }, c: { number }?, weave: number?, j: { { number } }?, w: { { number } }?, rig: { any }? }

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

---------------------------------------------------------------- into Roblox

-- Moves a shape so the middle of its box is the origin, which is where a part's CFrame sits,
-- and turns every face to look the way its normals point. Returns how far it moved and its size.
function Shapes.centre(s: Shape): (Vector3, Vector3)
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
	end
	return mid, high - low
end

local MADE = Enum.CreateContentResult.Success
local WEAVE = 1.6 -- how often a material repeats in a stud on sculpted things

-- Lets the game draw a frame when filling a big mesh takes too long. Bakers all run in threads.
local since = 0
local function breathe()
	if os.clock() - since > 0.005 then
		task.wait()
		since = os.clock()
	end
end

-- Gives a mesh the bones its shape names, and each point its share of them.
local function bones(mesh: any, s: Shape, ps: { number }, offset: Vector3)
	local ids: { [number]: number } = {}
	local rig = s.rig :: { any }
	local function bone(i: number): number
		if not ids[i] then
			local r = rig[i]
			ids[i] = mesh:AddBone({ Name = r.name, ParentId = if r.parent then bone(r.parent) else nil, CFrame = r.bind - offset })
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

-- Fills a mesh with a shape that has shades. Cloth is textured from the side each face looks to.
local function shaded(mesh: any, s: Shape, c: { number }): { number }
	local ps, ns, cs = {}, {}, {}
	local ink: { [number]: number } = {}
	for k, p in s.p do
		ps[k], ns[k] = mesh:AddVertex(p), mesh:AddNormal(s.n[k])
		local v = c[k]
		local id = ink[v]
		if not id then
			id = mesh:AddColor(Color3.new(math.min(v // 65536 / 200, 1), math.min(v // 256 % 256 / 200, 1), math.min(v % 256 / 200, 1)), 1)
			ink[v] = id
		end
		cs[k] = id
		if k % 256 == 0 then
			breathe()
		end
	end
	local uv: { { [number]: number } } = { {}, {}, {} }
	local f, weave = s.f, s.weave or WEAVE
	local given = if s.t and #s.t == #s.p then s.t else nil
	for k = 1, #f, 3 do
		local a, b, d = f[k], f[k + 1], f[k + 2]
		local id = mesh:AddTriangle(ps[a], ps[b], ps[d])
		mesh:SetFaceNormals(id, { ns[a], ns[b], ns[d] })
		mesh:SetFaceColors(id, { cs[a], cs[b], cs[d] })
		local n = s.n[a] + s.n[b] + s.n[d]
		local x, y, z = math.abs(n.X), math.abs(n.Y), math.abs(n.Z)
		local axis = if y > x and y > z then 2 elseif x > z then 1 else 3
		local own, ids = uv[if given then 1 else axis], { a, b, d }
		for q, point_ in ids do
			local t = own[point_]
			if not t then
				local p = s.p[point_]
				t = mesh:AddUV(if given then given[point_] elseif axis == 1 then V2(p.Z, p.Y) * weave elseif axis == 2 then V2(p.X, p.Z) * weave else V2(p.X, p.Y) * weave)
				own[point_] = t
			end
			ids[q] = t
		end
		mesh:SetFaceUVs(id, ids)
		if k % 256 == 1 then
			breathe()
		end
	end
	return ps
end

-- Makes a MeshPart of a shape. Yields. `keep` leaves the mesh editable and returns it with
-- its UV ids, for surfaces that move. Nil when Roblox will not allow it.
function Shapes.bake(s: Shape, keep: boolean?): (MeshPart?, Vector3, any?, { number }?)
	local offset = Shapes.centre(s)
	if Shapes.failed then
		return nil, offset
	end
	local ok, mesh = pcall(AssetService.CreateEditableMesh, AssetService)
	if not ok then
		Shapes.failed = true
		return nil, offset
	elseif not mesh then
		return nil, offset -- out of budget for now
	end
	local ps, ns, ts = {}, {}, {}
	local f = s.f
	local skin = nil
	if s.c then
		ps = shaded(mesh, s, s.c)
		f = {}
		if s.j then
			skin = bones(mesh, s, ps, offset)
		end
	else
		for k, p in s.p do
			ps[k], ns[k], ts[k] = mesh:AddVertex(p), mesh:AddNormal(s.n[k]), mesh:AddUV(s.t[k])
		end
	end
	for k = 1, #f, 3 do
		local a, b, c = f[k], f[k + 1], f[k + 2]
		local id = mesh:AddTriangle(ps[a], ps[b], ps[c])
		mesh:SetFaceNormals(id, { ns[a], ns[b], ns[c] })
		mesh:SetFaceUVs(id, { ts[a], ts[b], ts[c] })
	end
	local content = Content.fromObject(mesh)
	local fixed = false
	if not keep and not skin then -- a baked mesh no longer bends
		local fine, result, cheap = pcall(AssetService.CreateDataModelContentAsync, AssetService, content)
		if fine and result == MADE then
			content, fixed = cheap, true
		end
	end
	local made, part = pcall(AssetService.CreateMeshPartAsync, AssetService, content, { CollisionFidelity = Enum.CollisionFidelity.Box, RenderFidelity = Enum.RenderFidelity.Precise })
	if fixed then
		mesh:Destroy()
	end
	if not made then
		return nil, offset
	end
	if skin then
		local fine, bends = pcall(function()
			return (part :: any).HasSkinnedMesh
		end)
		if not fine or not bends then
			Shapes.stiff = true
			part:Destroy()
			mesh:Destroy()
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

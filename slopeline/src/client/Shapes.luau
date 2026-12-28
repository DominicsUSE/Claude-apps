--!nonstrict
--!optimize 2
-- Meshes built by code: trees, rocks, plants and strips of road. The shape functions are
-- plain geometry and know nothing of Roblox; `Shapes.bake` turns one into a MeshPart.

local AssetService = game:GetService("AssetService")

local Shapes = {}

local V, V2 = Vector3.new, Vector2.new
local sin, cos, pi = math.sin, math.cos, math.pi

export type Shape = { p: { Vector3 }, n: { Vector3 }, t: { Vector2 }, f: { number } } -- f: three indices a face

Shapes.failed = false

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
	for k, p in s.p do
		ps[k], ns[k], ts[k] = mesh:AddVertex(p), mesh:AddNormal(s.n[k]), mesh:AddUV(s.t[k])
	end
	local f = s.f
	for k = 1, #f, 3 do
		local a, b, c = f[k], f[k + 1], f[k + 2]
		local id = mesh:AddTriangle(ps[a], ps[b], ps[c])
		mesh:SetFaceNormals(id, { ns[a], ns[b], ns[c] })
		mesh:SetFaceUVs(id, { ts[a], ts[b], ts[c] })
	end
	local content = Content.fromObject(mesh)
	local fixed = false
	if not keep then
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
	part.Anchored = true
	part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
	return part, offset, if keep then mesh else nil, if keep then ts else nil
end

return Shapes

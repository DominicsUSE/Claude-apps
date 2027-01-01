--!nonstrict
--!native
--!optimize 2
-- The country round the Alpine road: ranges, valleys, lakes and woods, worn into shape by
-- simulated water and packed as a grid of heights. The server lays it as terrain where riders
-- come near, and each client draws the rest. Both read it from here, so they always agree.

local EncodingService = game:GetService("EncodingService")

local Noise = require(script.Parent.Noise)
local Atlas = require(script.Atlas)

local Realm = {}
Realm.atlas = Atlas

local X0, Z0, G, NX, NZ = Atlas.x0, Atlas.z0, Atlas.grid, Atlas.nx, Atlas.nz
local COUNT = NX * NZ
local heights: buffer, waters: buffer, woods: buffer = nil :: any, nil :: any, nil :: any

Realm.low = Vector3.new(X0, 0, Z0)
Realm.high = Vector3.new(X0 + NX * G, 0, Z0 + NZ * G)

-- Unpacks the grid. Takes a moment, so ask once from a thread.
function Realm.load()
	if heights then
		return
	end
	local text = table.create(Atlas.parts)
	for k = 1, Atlas.parts do
		text[k] = require(script:FindFirstChild("Land" .. k) :: any)
	end
	local raw = EncodingService:DecompressBuffer(EncodingService:Base64Decode(buffer.fromstring(table.concat(text))), Enum.CompressionAlgorithm.Zstd)
	assert(buffer.len(raw) == Atlas.packed, "the land is not the size it should be")
	local out = buffer.create(COUNT * 4)
	local whole = buffer.create(COUNT * 4)
	for j = 0, NZ - 1 do
		for i = 0, NX - 1 do
			local k = j * NX + i
			local w = buffer.readu8(raw, k) + buffer.readu8(raw, COUNT + k) * 256
			local d = if w % 2 == 0 then w // 2 else -(w + 1) // 2
			local left = if i > 0 then buffer.readi32(whole, (k - 1) * 4) else 0
			local up = if j > 0 then buffer.readi32(whole, (k - NX) * 4) else 0
			local both = if i > 0 and j > 0 then buffer.readi32(whole, (k - NX - 1) * 4) else 0
			local q = d + left + up - both
			buffer.writei32(whole, k * 4, q)
			buffer.writef32(out, k * 4, Atlas.base + q * Atlas.step)
		end
	end
	waters, woods = buffer.create(COUNT), buffer.create(COUNT)
	buffer.copy(waters, 0, raw, COUNT * 2, COUNT)
	buffer.copy(woods, 0, raw, COUNT * 3, COUNT)
	heights = out
end

-- The grid itself, for whoever walks it cell by cell.
function Realm.grids(): (buffer, buffer, buffer)
	return heights, waters, woods
end

local function at(i: number, j: number): number
	return buffer.readf32(heights, (math.clamp(j, 0, NZ - 1) * NX + math.clamp(i, 0, NX - 1)) * 4)
end

-- The lie of the land, rounded between samples.
function Realm.height(x: number, z: number): number
	local u, w = (x - X0) / G, (z - Z0) / G
	local i, j = math.floor(u), math.floor(w)
	local a, b = u - i, w - j
	local a0, a1, a2 = 0.5 * (1 - a) ^ 2, 0.5 + a * (1 - a), 0.5 * a * a
	local b0, b1, b2 = 0.5 * (1 - b) ^ 2, 0.5 + b * (1 - b), 0.5 * b * b
	return (at(i - 1, j - 1) * a0 + at(i, j - 1) * a1 + at(i + 1, j - 1) * a2) * b0
		+ (at(i - 1, j) * a0 + at(i, j) * a1 + at(i + 1, j) * a2) * b1
		+ (at(i - 1, j + 1) * a0 + at(i, j + 1) * a1 + at(i + 1, j + 1) * a2) * b2
end

-- What water and frost did between the samples: ribs down the steep faces, ledges where a
-- hard layer stands proud, small swells on the meadows.
function Realm.rough(x: number, z: number, h: number, slope: number): number
	local steep = math.clamp((slope - 0.55) / 0.7, 0, 1)
	local swell = math.noise(x / 46, z / 46, 3.3) * 2.2
	if steep <= 0 then
		return h + swell
	end
	local bent = h + math.noise(x / 110, z / 110, 8.8) * 26
	local ledge = bent / 21 % 1
	ledge = (ledge * ledge * (3 - 2 * ledge) - ledge) * 21 * 0.7
	return h + swell + steep * (ledge + (Noise.ridge(x / 58, z / 58, 6.1, 3) - 0.35) * 15)
end

local function cell(x: number, z: number): number
	return math.clamp((z - Z0) // G, 0, NZ - 1) * NX + math.clamp((x - X0) // G, 0, NX - 1)
end

-- How thick the woods stand, 0 to 1, and how much riders see of the place, 0 to 1.
function Realm.wood(x: number, z: number): (number, number)
	local v = buffer.readu8(woods, cell(x, z))
	return v % 16 / 15, v // 16 / 15
end

-- The level of the lake that covers a place, if one does.
function Realm.lake(x: number, z: number): number?
	local id = buffer.readu8(waters, cell(x, z))
	return if id > 0 then Atlas.levels[id] else nil
end

-- The road and its side roads as points, 16 studs apart: what the far land must stay under.
function Realm.lanes(course: any): { Vector3 }
	local list = {}
	local function add(path: any)
		for i = 1, #path.P, 4 do
			table.insert(list, path.P[i])
		end
	end
	add(course.main)
	for _, path in course.branches do
		add(path)
	end
	return list
end

-- The roadside keeps its own ground up to EDGE studs from the road. Over the next JOIN studs one
-- becomes the other.
Realm.EDGE, Realm.JOIN = 230, 40

-- The land as the server lays it, given the roadside's own ground there and how far the road is.
function Realm.join(x: number, z: number, g: number, e: number): number
	if e < Realm.EDGE then
		return g
	end
	local h = Realm.height(x, z)
	if e < Realm.EDGE + Realm.JOIN then
		local t = (e - Realm.EDGE) / Realm.JOIN
		h = g + (h - g) * t * t * (3 - 2 * t)
	end
	return h
end

function Realm.lie(x: number, z: number, ground: (number, number) -> (number, number)): number
	return Realm.join(x, z, ground(x, z))
end

local SINK = 11 -- the far land lies this far under the near terrain it continues
local NEAR = 900 -- that terrain reaches a little further than this

-- The height of a corner of the far land, drawn in squares of `step` studs that are cut from corner 0, 0 to
-- corner 1, 1. `lanes` are the points of the road near by, `ground` is the roadside's own. Such squares know
-- nothing of ditches, tunnels and cuttings, so where real terrain covers them each of their edges lies under
-- all of the ground it runs over, and below the road wherever they touch that. No lower, though: from afar,
-- where that terrain is not there, they are what the woods stand on. `memo` keeps heights for the next corner.
local SIDES = { { 1, 0 }, { 1, 1 }, { 0, 1 }, { -1, 0 }, { -1, -1 }, { 0, -1 } }
function Realm.far(x: number, z: number, step: number, lanes: { Vector3 }, ground: (number, number) -> (number, number), memo: { [number]: number }): number
	local lake = Realm.lake(x, z)
	local reach, best, low = (38 + step * 1.42) ^ 2, math.huge, math.huge
	for _, p in lanes do
		local d = (p.X - x) ^ 2 + (p.Z - z) ^ 2
		best = math.min(best, d)
		if d < reach then
			low = math.min(low, p.Y - 10)
		end
	end
	if lake or best > NEAR ^ 2 then
		local y = Realm.height(x, z)
		return math.min(if lake and y < lake + 0.5 then lake - 0.7 else y - SINK, low)
	end
	local beside = best < (Realm.EDGE + Realm.JOIN + 40 + step * 2) ^ 2
	local function lie(a: number, b: number): number
		local key = a * 65536 + b
		local h = memo[key]
		if not h then
			h = if beside then Realm.lie(a, b, ground) else Realm.height(a, b)
			memo[key] = h
		end
		return h
	end
	local y, deep = lie(x, z), 0
	local n = if step > 32 and beside then 4 else 2
	for _, way in SIDES do
		local dx, dz = way[1] * step / n, way[2] * step / n
		local over = lie(x + dx * n, z + dz * n) - y
		for k = 1, n - 1 do
			deep = math.max(deep, y + over * k / n - lie(x + dx * k, z + dz * k))
		end
	end
	return math.min(y - deep - SINK, low)
end

-- The same country seen from the summit village, which has real ground of its own as far as CROWN
-- studs from the middle. Near that edge the ground dives under the far land, which itself lies low
-- until there: so one runs into the other without a step. Told how far out a place is, this
-- answers how far each of the two is lowered there: the far land, the village's ground.
Realm.CROWN = 420
function Realm.hem(d: number): (number, number)
	local a, b = math.clamp((d - 330) / 70, 0, 1), math.clamp((d - 350) / 60, 0, 1)
	-- Further in the village has cut into the hill, so there the far land lies deeper still.
	return 16 * (1 - a * a * (3 - 2 * a)) + math.clamp((290 - d) / 90, 0, 1) * 60, 12 * b * b * (3 - 2 * b)
end

-- Snow lies above this height; the line wanders as the near terrain's does.
function Realm.snowline(x: number, z: number): number
	return 910 - Noise.fbm(x / 70, z / 70, 1.7, 2) * 170
end

return Realm

--!nonstrict
--!native
--!optimize 2
-- Rock and snow of the far mountains. Shared/Realm knows the land to 16 studs only; this adds what
-- frost and avalanches make of a wall: ribs with snow gullies between them, ledges along the beds of
-- the rock, a broken crest. The same lie of the land shapes the mesh and paints its skin, so snow lies
-- where a wall is flat enough to hold it. Client/Country decides what is drawn and when.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Realm = require(Shared.Realm)

local Crags = {}

local noise, sqrt = math.noise, math.sqrt
local Atlas = Realm.atlas
local X0, Z0, G, NX, NZ = Atlas.x0, Atlas.z0, Atlas.grid, Atlas.nx, Atlas.nz

local breathe: () -> () = function() end
local grid: buffer, waters: buffer, woods: buffer = nil :: any, nil :: any, nil :: any

---------------------------------------------------------------- where the rock is

-- How broken the land is, 0 to 1, to 32 studs: 1 on and just around steep faces. Nothing where trees, water, houses or
-- their fields are: those stand on the land as Realm has it.
local W2, H2 = NX // 2, NZ // 2
local broken: buffer = nil :: any
local rugged: buffer = nil :: any -- the same for the skins, which may show bare rock beside a house and between a few trees as well

-- Spreads it a little, so that a crest between two walls is as broken as they are.
local function eased(raw: buffer): buffer
	local out = buffer.create(W2 * H2 * 4)
	for j = 0, H2 - 1 do
		local up, down = math.max(j - 1, 0) * W2, math.min(j + 1, H2 - 1) * W2
		local mid = j * W2
		local a = buffer.readf32(raw, up * 4) + buffer.readf32(raw, mid * 4) * 2 + buffer.readf32(raw, down * 4)
		local b = a
		for i = 0, W2 - 1 do
			local n = math.min(i + 1, W2 - 1)
			local c = buffer.readf32(raw, (up + n) * 4) + buffer.readf32(raw, (mid + n) * 4) * 2 + buffer.readf32(raw, (down + n) * 4)
			buffer.writef32(out, (mid + i) * 4, math.clamp((a + b * 2 + c) / 16 * 1.25 - 0.06, 0, 1))
			a, b = b, c
		end
		if j % 8 == 0 then
			breathe()
		end
	end
	return out
end

local function survey(calm: { { number } })
	local raw, bare = buffer.create(W2 * H2 * 4), buffer.create(W2 * H2 * 4)
	local function still(x: number, z: number, r: number)
		table.insert(calm, { x, z, r })
	end
	for _, site in Atlas.sites do
		still(site.x, site.z, site.r + (if site.kind == "village" then 150 else 40)) -- a village has its fields round it
	end
	for _, f in Atlas.falls do
		still(f.x, f.z, f.half + 45)
	end
	for j = 0, H2 - 1 do
		for i = 0, W2 - 1 do
			local k = (j * 2 * NX + i * 2) * 4
			local e, s = if i < W2 - 1 then 8 else 4, if j < H2 - 1 then NX * 8 else NX * 4
			local a, b, c = buffer.readf32(grid, k), buffer.readf32(grid, k + e), buffer.readf32(grid, k + s)
			local slope = math.sqrt((b - a) ^ 2 / (e * e * 16) + (c - a) ^ 2 / (if s == NX * 8 then 1024 else 256))
			local v = math.clamp((slope - 0.62) * 1.7, 0, 1)
			local open = v
			if v > 0 then
				local q = j * 2 * NX + i * 2
				local w = math.max(buffer.readu8(woods, q) % 16, buffer.readu8(woods, q + 1) % 16, buffer.readu8(woods, q + NX) % 16, buffer.readu8(woods, q + NX + 1) % 16)
				local lake = buffer.readu8(waters, q) > 0
				v, open = if lake then -1 elseif w > 1 then -0.6 else v, if lake then -1 elseif w > 5 then -0.6 else v
			end
			buffer.writef32(raw, (j * W2 + i) * 4, v)
			buffer.writef32(bare, (j * W2 + i) * 4, open)
		end
		if j % 8 == 0 then
			breathe()
		end
	end
	rugged = eased(bare)
	for _, c in calm do
		local r = c[3] // 32 + 1
		local ci, cj = (c[1] - X0) // 32, (c[2] - Z0) // 32
		for j = math.max(cj - r, 0), math.min(cj + r, H2 - 1) do
			for i = math.max(ci - r, 0), math.min(ci + r, W2 - 1) do
				if (X0 + (i + 0.5) * 32 - c[1]) ^ 2 + (Z0 + (j + 0.5) * 32 - c[2]) ^ 2 < c[3] ^ 2 then
					buffer.writef32(raw, (j * W2 + i) * 4, -1)
				end
			end
		end
	end
	broken = eased(raw)
end

---------------------------------------------------------------- the lie of the land in one row

-- Everything about the land along one line of equal z, cell by cell, to be read off at any x.
type Row = { h: { number }, d: { number }, r: { number }, i0: number, k0: number }

local function row(z: number, x0: number, x1: number, out: Row, field: buffer): Row
	local w = (z - Z0) / G
	local j = math.floor(w)
	local b = w - j
	local b0, b1, b2 = 0.5 * (1 - b) ^ 2, 0.5 + b * (1 - b), 0.5 * b * b
	local d0, d1, d2 = -(1 - b) / G, (1 - 2 * b) / G, b / G
	local r0, r1, r2 = math.clamp(j - 1, 0, NZ - 1) * NX, math.clamp(j, 0, NZ - 1) * NX, math.clamp(j + 1, 0, NZ - 1) * NX
	local i0, i1 = math.floor((x0 - X0) / G) - 2, math.floor((x1 - X0) / G) + 2
	local h, d, r = out.h, out.d, out.r
	for i = i0, i1 do
		local q = math.clamp(i, 0, NX - 1)
		local a, m, c = buffer.readf32(grid, (r0 + q) * 4), buffer.readf32(grid, (r1 + q) * 4), buffer.readf32(grid, (r2 + q) * 4)
		h[i - i0 + 1] = a * b0 + m * b1 + c * b2
		d[i - i0 + 1] = a * d0 + m * d1 + c * d2
	end
	local v = (z - Z0) / 32 - 0.5
	local jj = math.floor(v)
	v -= jj
	local s0, s1 = math.clamp(jj, 0, H2 - 1) * W2, math.clamp(jj + 1, 0, H2 - 1) * W2
	local k0, k1 = math.floor((x0 - X0) / 32 - 0.5), math.floor((x1 - X0) / 32 - 0.5) + 1
	for k = k0, k1 do
		local q = math.clamp(k, 0, W2 - 1)
		r[k - k0 + 1] = buffer.readf32(field, (s0 + q) * 4) * (1 - v) + buffer.readf32(field, (s1 + q) * 4) * v
	end
	out.i0, out.k0 = i0, k0
	return out
end

local function fresh(): Row
	return { h = {}, d = {}, r = {}, i0 = 0, k0 = 0 }
end

-- Height, slope along x and along z, and how broken it is.
local function read(line: Row, x: number): (number, number, number, number)
	local u = (x - X0) / G
	local i = u // 1
	local a = u - i
	local q = i - line.i0 + 1
	local h, d = line.h, line.d
	local p, m, n = h[q - 1], h[q], h[q + 1]
	local a0, a2 = 0.5 * (1 - a) * (1 - a), 0.5 * a * a
	local v = (x - X0) / 32 - 0.5
	local k = v // 1
	local r = line.r
	local o = r[k - line.k0 + 1]
	return p * a0 + m * (1 - a0 - a2) + n * a2, ((m - p) * (1 - a) + (n - m) * a) / G, d[q - 1] * a0 + d[q] * (1 - a0 - a2) + d[q + 1] * a2, o + (r[k - line.k0 + 2] - o) * (v - k)
end

---------------------------------------------------------------- what frost makes of it

-- The beds of the rock, one over the other: how far a face is pushed out or drawn in at each stud of
-- height, and how light its stone is. Hard beds stand as steps, with a ledge on top: many slope outward and hold
-- no snow, and a few are great ones that run on through gully and rib.
local BEDS = 1024
local step, stone, turn = table.create(BEDS + 2, 0), table.create(BEDS + 2, 1), table.create(BEDS + 2, 0)
do
	local rng = Random.new(41)
	local at = 0
	while at < BEDS do
		local kind = rng:NextNumber()
		local plain, great = kind < 0.5, kind > 0.88 -- a change of stone and no more
		local thick = if plain then rng:NextInteger(6, 34) elseif great then rng:NextInteger(60, 120) else rng:NextInteger(16, 80)
		thick = if BEDS - at - thick < 10 then BEDS - at else thick
		local ledge = if plain then 0.02 else math.min((if great then rng:NextNumber(12, 20) else rng:NextNumber(3, 9)) / thick, 0.4)
		local fall = if great or rng:NextNumber() < 0.5 then 0.16 else 0.8 -- of the ledge, outward
		local shade, side = rng:NextNumber(0.72, 1.24), if great then 0.5 else rng:NextInteger(0, 1)
		for k = 0, thick - 1 do
			local t = (k + 0.5) / thick
			local up = if t < 1 - ledge then t / (1 - ledge) * (1 - ledge * fall) else 1 - (1 - t) * fall
			step[at + k + 1] = (up - t) * thick
			turn[at + k + 1] = side
			stone[at + k + 1] = shade * (if t > 1 - ledge then 1.05 elseif t < 0.1 then 0.84 else 1)
		end
		at += thick
	end
	step[BEDS + 1], step[BEDS + 2], stone[BEDS + 1], stone[BEDS + 2], turn[BEDS + 1] = step[1], step[2], stone[1], stone[2], turn[1]
end

-- What changes slowly over a face: how its beds dip and how much of a step they make here, then its ribs, large and
-- small, along z and along x, as waves with an edge wherever they pass 0. For the skins these are worked out once a cell.
local function sway(x: number, z: number, h: number): (number, number, number, number, number, number)
	local lean = noise(h / 170, (x + z) / 420, 5.1) * 0.9
	local might = 0.34 + noise(x / 340, h / 210, z / 340) * 3
	-- the last of these draws the beds together in one place and apart in another
	local dip = x * 0.11 - z * 0.07 + noise(x / 230, z / 230, 3.7) * 40 + noise(x / 1300, z / 1300, 8.8) * 420 + noise(x / 640, h / 250, z / 640) * 80
	return dip, if might < 0 then 0 elseif might > 1.1 then 1.1 else might, noise(z / 142 + lean, h / 640, 1.3) * 2.6, noise(z / 47 - lean, h / 230, 7.9) * 2.6, noise(x / 142 + lean, h / 640, 2.6) * 2.6, noise(x / 47 - lean, h / 230, 9.4) * 2.6
end

-- How far a spot is raised over the plain lie of the land, how far out on a rib it is (0 in the gully to 1 on
-- its edge), its height among the beds, and the grain of the stone. `fine` is how much of the smallest detail to give.
-- Written without math.abs and its like: this runs for every pixel of the skins.
local function carve(x: number, z: number, h: number, gx: number, gz: number, much: number, fine: number, dip: number, might: number, za: number, zb: number, xa: number, xb: number): (number, number, number, number)
	local xx, zz = gx * gx + 0.04, gz * gz + 0.04
	local side = xx / (xx + zz) * 1.8 - 0.4 -- 1 where the face looks along x
	side = if side < 0 then 0 elseif side > 1 then 1 else side
	za, zb = if za < 0 then 1 + za else 1 - za, if zb < 0 then 1 + zb else 1 - zb
	xa, xb = if xa < 0 then 1 + xa else 1 - xa, if xb < 0 then 1 + xb else 1 - xb
	local rib = (if za > 0 then za * side else 0) + (if xa > 0 then xa * (1 - side) else 0)
	local small = (if zb > 0 then zb * side else 0) + (if xb > 0 then xb * (1 - side) else 0)
	local up = (rib - 0.5) * 58 + (small - 0.5) * (10 + rib * 12)
	local bed = h + up * 0.5 + dip
	local k = bed % BEDS
	local q = k // 1
	local a, part = step[q + 1], turn[q + 1] -- which of the small ribs a bed stands out on, so that no ledge runs all the way
	part = 0.1 + (small * part + (1 - small) * (1 - part)) * 1.7
	up += (a + (step[q + 2] - a) * (k - q)) * might * part
	local grain = 0
	if fine > 0 then
		grain = noise(x / 9, h / 6, z / 9) * fine
		up += noise(x / 27, h / 23, z / 27) * 5 * fine + grain * 1.5
	end
	return up * much, rib * 0.68 + small * 0.32, bed, grain
end

---------------------------------------------------------------- its colours

-- What changes slowly in its colour: how steep it may be for snow to stay (some faces are swept bare, some plastered
-- white), how much water runs down it, and how rusty it is.
local function stain(x: number, z: number, h: number): (number, number, number)
	local rust = noise(x / 150, h / 60, z / 150 + 3.1) * 1.6 + 0.1
	-- The wind piles it up here and blows it off there, whatever the ledges are like
	return 1.02 + noise(x / 520, h / 400, z / 520) * 0.7 + noise(x / 105, h / 75, z / 105) * 1.1, noise(x / 38, h / 260, z / 38), if rust < 0 then 0 elseif rust > 0.5 then 0.5 else rust
end

-- Bare stone: dark, in beds, darker still in cracks and where water runs down it, here and there rusty.
local function rock(slope: number, rib: number, bed: number, grain: number, wet: number, rust: number): (number, number, number)
	local lit = 80 * stone[bed % BEDS // 1 + 1] * (0.72 + rib * 0.46 + grain * 0.5 + wet * 0.55) * (if slope > 4 then 0.84 else 1.12 - slope * 0.07)
	return lit * (1.02 + rust * 0.2), lit * (1 + rust * 0.03), lit * (1.02 - rust * 0.12)
end

-- What changes slowly over a meadow or a wood: how lush it is, and how much larch and birch stands in the wood.
local function lush(x: number, z: number, h: number): (number, number)
	local broad = noise(x / 210, z / 210, 1.9)
	local dry, young = (h - 420) / 700 + broad * 0.35, if h < 960 then (broad + noise(x / 95, z / 95, 7.7)) * 1.6 - 0.25 else 0
	return if dry < 0 then 0 elseif dry > 1 then 1 else dry, if young < 0 then 0 elseif young > 1 then 1 else young
end

-- The colour of a spot. `slope` is how steep it is in all its detail, `rise` how steep the land is there at large, `hold` how
-- steep it may be for snow to stay; `line` is the height where snow begins.
local function dress(h: number, slope: number, rise: number, hold: number, much: number, rib: number, bed: number, grain: number, wood: number, level: number, line: number, dry: number, young: number, wet: number, rust: number): (number, number, number)
	if h < level + 7 then
		if h < level + 0.5 then
			local deep = (level - h) / 26
			deep = if deep > 1 then 1 else deep
			return 74 - deep * 44, 136 - deep * 58, 142 - deep * 44
		end
		return 178, 164, 128
	end
	-- Snow stays longer in a gully, where the slides go, and less on a windy edge.
	local k = (hold + grain * 0.16 + (0.42 - rib) * 1.7 * much - slope) * 5 + 0.5
	k = if k < 0 or h < line - 45 then 0 elseif k > 1 then 1 else k
	if h < line + 45 then
		k *= (h - line) / 90 + 0.5
	end
	local r, g, b = 0, 0, 0
	if k < 1 then
		local bare = (slope - 0.95 - grain * 0.25) * 3.4
		if bare < 1 then
			r, g, b = 98 + dry * 36 + grain * 14, 120 - dry * 8 + grain * 12, 52 + dry * 22 + grain * 6
			-- Scree at the foot of the walls, and up where no grass grows.
			local q, high = (rise - 0.62) * 4, (h - line) / 90 + 0.6
			q = if high > q then high else q
			if q > 0 then
				q = if q > 1 then 1 else q
				r += (118 + grain * 24 - r) * q
				g += (114 + grain * 24 - g) * q
				b += (108 + grain * 22 - b) * q
			end
		end
		if bare > 0 then
			bare = if bare > 1 then 1 else bare
			local r1, g1, b1 = rock(slope, rib, bed, grain, wet, rust)
			r += (r1 - r) * bare
			g += (g1 - g) * bare
			b += (b1 - b) * bare
		end
	end
	if k > 0 then
		local lit = 0.99 - (if slope > 1.6 then 0.112 else slope * 0.07) - (1 - rib) * 0.06 * much
		r += (232 * lit - r) * k
		g += (239 * lit - g) * k
		b += (249 * lit - b) * k
	end
	if wood > 0.03 then -- a closed wood on green land; between trees that stand in snow the snow shows
		local q = (wood * 1.25 + grain * 0.55 - 0.3) * 3
		q = if q < 0 then 0 elseif q > 1 then 1 else q
		local open = 0.45 + grain * 0.9
		q *= 1 - k * (1 - (if open < 0.2 then 0.2 elseif open > 0.75 then 0.75 else open))
		r += (44 + young * 34 + grain * 12 - r) * q
		g += (62 + young * 28 + grain * 14 - g) * q
		b += (48 + young * 8 + grain * 10 - b) * q
	end
	return r, g, b
end

---------------------------------------------------------------- the skins

-- One stretch of land on a page of skins. The land is not laid on it straight from above: a steep face gets as much
-- room as it is long, and what nobody can look at gets little.
export type Patch = {
	x: number, z: number, sx: number, sz: number, -- the land it covers
	n: number, -- pixels across
	page: number, u: number, v: number, -- where it lies, in pixels
	down: { number }, -- for each row of cells, how far down the patch it starts, 0 to 1
	along: { { number } }, -- and on each such line, how far along the patch every cell starts
}

-- Small pages: the first is done soon, and the menu has something to show.
Crags.PAGE = 512

local INSET = 1.75 -- the outermost pixels of a patch only repeat the ones before them

-- Where on its page a place lies, 0 to 1.
local function spot(p: Patch, x: number, z: number): (number, number)
	local a = math.clamp((z - p.z) / G, 0, #p.down - 1.001)
	local j = a // 1
	a -= j
	local v = p.down[j + 1] + (p.down[j + 2] - p.down[j + 1]) * a
	local one, two = p.along[j + 1], p.along[j + 2]
	local b = math.clamp((x - p.x) / G, 0, #one - 1.001)
	local i = b // 1
	b -= i
	local e, f = one[i + 1] + (one[i + 2] - one[i + 1]) * b, two[i + 1] + (two[i + 2] - two[i + 1]) * b
	-- in from the edge, so that no neighbour shines through, from afar either
	return (p.u + INSET + (e + (f - e) * a) * (p.n - INSET * 2)) / Crags.PAGE, (p.v + INSET + v * (p.n - INSET * 2)) / Crags.PAGE
end
Crags.spot = spot

-- Works out how the land of a patch is spread over it. `worth` tells how much a place is looked at, 0 to 1.
local function spread(p: Patch, worth: (number, number) -> number)
	local nx, nz = p.sx // G, p.sz // G
	local i0, j0 = (p.x - X0) // G, (p.z - Z0) // G
	local function h(i: number, j: number): number
		return buffer.readf32(grid, (math.clamp(j0 + j, 0, NZ - 1) * NX + math.clamp(i0 + i, 0, NX - 1)) * 4)
	end
	local EVERY = 4 -- lines worked out; those between are drawn between them, so that straight things come out straight
	local tall, coarse = table.create(nz, 0), {}
	for j = 0, nz, EVERY do
		local list = table.create(nx + 1, 0)
		local z = p.z + j * G
		local sum, up = 0, 0
		for i = 0, nx - 1 do
			local at = h(i, j)
			local across, along = (h(i + 1, j) - h(i - 1, j)) / (2 * G), (h(i, j + EVERY) - at) / (EVERY * G)
			local w = 0.16 + 0.84 * worth(p.x + (i + 0.5) * G, z)
			across, along = across * across, along * along
			sum += w * math.sqrt(1 + (if across > 16 then 16 else across))
			up += w * math.sqrt(1 + (if along > 16 then 16 else along))
			list[i + 2] = sum
		end
		for i = 1, nx do -- never less than a quarter of an even share
			list[i + 1] = list[i + 1] / sum * 0.75 + i / nx * 0.25
		end
		table.insert(coarse, list)
		for k = j + 1, math.min(j + EVERY, nz) do
			tall[k] = up
		end
		breathe()
	end
	local lines = table.create(nz + 1)
	for j = 0, nz do
		local k = j // EVERY + 1
		local part = j % EVERY / EVERY
		local one, two = coarse[k], coarse[k + 1] or coarse[k]
		if part == 0 then
			lines[j + 1] = one
		else
			local list = table.create(nx + 1, 0)
			for i = 1, nx + 1 do
				list[i] = one[i] + (two[i] - one[i]) * part
			end
			lines[j + 1] = list
		end
	end
	local sum, down = 0, table.create(nz + 1, 0)
	for j = 1, nz do
		sum += tall[j]
		down[j + 1] = sum
	end
	for j = 1, nz do
		down[j + 1] = down[j + 1] / sum * 0.75 + j / nz * 0.25
	end
	p.along, p.down = lines, down
end
Crags.spread = spread

-- Paints one patch into the pixels of its page. The land along a row is a curve in each cell of the grid; what it
-- takes to know is worked out once a cell.
function Crags.paint(p: Patch, pixels: buffer)
	local n, page = p.n - 2, Crags.PAGE
	local write, byte = buffer.writeu32, buffer.readu8
	local levels = Atlas.levels
	local line = fresh()
	local last, where = table.create(n, 0), table.create(n, p.x) -- heights and places of the row above
	local before = p.z
	local inner = n - 1.5
	-- What changes slowly is worked out at the ends of stretches of several cells where a pixel is wide.
	local stride = math.clamp(math.ceil(p.sx / G * 3 / n), 1, 4)
	stride = if stride == 3 then 4 else stride
	local long = stride * G
	local j = 0
	for y = -1, n - 1 do
		local v = math.clamp((y - 0.25) / inner, 0, 1)
		while j < #p.down - 2 and p.down[j + 2] < v do
			j += 1
		end
		local down = math.clamp((v - p.down[j + 1]) / (p.down[j + 2] - p.down[j + 1]), 0, 1)
		local z = if y < 0 then p.z - p.sz / n else p.z + (j + down) * G
		row(z, p.x, p.x + p.sx, line, rugged)
		local hs, ds, rs = line.h, line.d, line.r
		local one, two = p.along[j + 1], p.along[j + 2]
		local cells = #one - 1
		local dz = if z - before < 0.01 then 0.01 else z - before
		local at = ((p.v + 1 + y) * page + p.u + 1) * 4
		local jj = math.clamp((z - Z0) // G, 0, NZ - 1) * NX
		local i0 = (p.x - X0) // G
		local rows = math.clamp((z - Z0) // G - (if (z - Z0) % G < G / 2 then 1 else 0), 0, NZ - 2)
		local deep = math.clamp((z - Z0) / G - 0.5 - rows, 0, 1)
		rows *= NX
		local function trees(i: number): number
			i = rows + (if i < 0 then 0 elseif i > NX - 1 then NX - 1 else i)
			return (byte(woods, i) % 16 * (1 - deep) + byte(woods, i + NX) % 16 * deep) / 15
		end
		local high, back = 0, p.x - p.sx / n
		local e, f = 0, one[2] + (two[2] - one[2]) * down
		local cell = -1
		local cx, h0, h1, h2, d0, d1, r0, r1 = 0, 0, 0, 0, 0, 0, 0, 0
		local stretch, rocky, stony, green, grown = -2, false, false, false, false
		local dip0, might0, za0, zb0, xa0, xb0, dip1, might1, za1, zb1, xa1, xb1 = 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
		local hold0, wet0, rust0, hold1, wet1, rust1 = 0, 0, 0, 0, 0, 0
		local wood, t0, t1, t2 = 0, 0, 0, 0
		local level, snow0, snow1, alpine = -1e9, 0, 0, false
		local dry0, dry1, young0, young1 = 0, 0, 0, 0
		local on = 0
		for x = 1, n do
			local u = (x - 1.25) / inner
			while u > f and on < cells - 1 do
				on += 1
				e, f = f, one[on + 2] + (two[on + 2] - one[on + 2]) * down
			end
			if on ~= cell then
				local whole = on == cell + 1 and cell >= 0
				cell = on
				cx = p.x + cell * G
				local q = i0 + cell - line.i0 + 1
				local a, m, c = hs[q - 1], hs[q], hs[q + 1]
				h0, h1, h2 = (a + m) * 0.5, m - a, (a - m * 2 + c) * 0.5
				d0, d1 = (ds[q - 1] + ds[q]) * 0.5, (ds[q + 1] - ds[q - 1]) * 0.5
				local k = (cx - X0) / 32 - 0.5
				local kk = k // 1
				local o = rs[kk - line.k0 + 1]
				r0, r1 = o + (rs[kk - line.k0 + 2] - o) * (k - kk), (rs[kk - line.k0 + 2] - o) * 0.5
				if cell // stride ~= stretch then
					local beside = cell // stride == stretch + 1 -- what is known of its far side is known of this one's near side
					stretch = cell // stride
					rocky, stony, green, grown = false, beside and rocky, false, beside and green
				end
				alpine = byte(waters, jj + (if i0 + cell > NX - 1 then NX - 1 else i0 + cell)) == 0 and h0 > 1215
				if not rocky and (r0 > 0.02 or r0 + r1 > 0.02) then
					local edge = p.x + stretch * long
					if stony then
						dip0, might0, za0, zb0, xa0, xb0, hold0, wet0, rust0 = dip1, might1, za1, zb1, xa1, xb1, hold1, wet1, rust1
					else
						q = i0 + stretch * stride - line.i0 + 1
						local near = (hs[q - 1] + hs[q]) * 0.5
						dip0, might0, za0, zb0, xa0, xb0 = sway(edge, z, near)
						hold0, wet0, rust0 = stain(edge, z, near)
					end
					q = i0 + (stretch + 1) * stride - line.i0 + 1
					local far = (hs[q - 1] + hs[q]) * 0.5
					dip1, might1, za1, zb1, xa1, xb1 = sway(edge + long, z, far)
					hold1, wet1, rust1 = stain(edge + long, z, far)
					rocky = true
				end
				if alpine then
					level = -1e9
				else
					local id = byte(waters, jj + (if i0 + cell > NX - 1 then NX - 1 else i0 + cell))
					level = if id > 0 then levels[id] else -1e9
					if not green then
						local edge = p.x + stretch * long
						if grown then
							dry0, young0, snow0 = dry1, young1, snow1
						else
							dry0, young0 = lush(edge, z, h0)
							snow0 = Realm.snowline(edge, z)
						end
						dry1, young1 = lush(edge + long, z, h0)
						snow1 = Realm.snowline(edge + long, z)
						green = true
					end
				end
				if whole then
					t0, t1 = t1, t2
				else
					t0, t1 = trees(i0 + cell - 1), trees(i0 + cell)
				end
				local after = rows + (if i0 + cell + 1 > NX - 1 then NX - 1 else i0 + cell + 1)
				t2 = (byte(woods, after) % 16 * (1 - deep) + byte(woods, after + NX) % 16 * deep) / 15
				wood = if t0 > t1 then t0 else t1
				wood = if t2 > wood then t2 else wood
			end
			local a = (u - e) / (f - e)
			a = if a < 0 then 0 elseif a > 1 then 1 else a
			local px = cx + a * G
			local o = (cell - stretch * stride + a) / stride
			local h = h0 + a * (h1 + a * h2)
			local gx, gz, much = (h1 + 2 * h2 * a) / G, d0 + d1 * a, r0 + r1 * a
			local r, g, b
			if much > 0.02 then
				local dx = px - back
				dx = if dx < 0.05 then 0.05 else dx
				local wide = if dx < dz then dz else dx
				local fine = 1.9 - wide / 6
				local hold = hold0 + (hold1 - hold0) * o
				local up, rib, bed, grain = carve(px, z, h, gx, gz, much, if fine > 1 then 1 else fine, dip0 + (dip1 - dip0) * o, might0 + (might1 - might0) * o, za0 + (za1 - za0) * o, zb0 + (zb1 - zb0) * o, xa0 + (xa1 - xa0) * o, xb0 + (xb1 - xb0) * o)
				local wet, rust = wet0 + (wet1 - wet0) * o, rust0 + (rust1 - rust0) * o
				if wide < 2.6 then -- cracks and chips, on the rock one could nearly touch
					local chip = noise(px / 3.1, h / 2.3, z / 3.1)
					grain += (chip + noise(px / 7, h / 19, z / 7)) * (2.6 - wide) * 0.55
				end
				up += h
				local sx = if x > 1 then (up - high) / dx else gx
				local sz = (up - last[x] - sx * (px - where[x])) / dz
				local slope = sqrt(sx * sx + sz * sz)
				last[x], high = up, up
				if alpine then -- as `dress` has it, but up here there is no grass, no scree and no wood
					local k = (hold + grain * 0.16 + (0.42 - rib) * 1.7 * much - slope) * 5 + 0.5
					if k < 1 then
						r, g, b = rock(slope, rib, bed, grain, wet, rust)
					else
						r, g, b = 0, 0, 0
					end
					if k > 0 then
						k = if k > 1 then 1 else k
						local lit = 0.99 - (if slope > 1.6 then 0.112 else slope * 0.07) - (1 - rib) * 0.06 * much
						r += (232 * lit - r) * k
						g += (239 * lit - g) * k
						b += (249 * lit - b) * k
					end
				else
					local rise = sqrt(gx * gx + gz * gz)
					r, g, b = dress(h, slope, rise, hold, much, rib, bed, grain, wood, level, snow0 + (snow1 - snow0) * o, dry0 + (dry1 - dry0) * o, young0 + (young1 - young0) * o, wet, rust)
				end
			else
				last[x], high = h, h
				local slope = sqrt(gx * gx + gz * gz)
				if alpine and slope < 0.9 and wood < 0.1 then
					local lit = 0.99 - slope * 0.07
					r, g, b = 232 * lit, 239 * lit, 249 * lit
				else
					local w = if wood > 0 then (if a < 0.5 then t0 + (t1 - t0) * (a + 0.5) else t1 + (t2 - t1) * (a - 0.5)) else 0
					local fine = 1.9 - (if px - back < dz then dz else px - back) / 4
					local grain = if fine > 0 then noise(px / 7, z / 7, 4.7) * (if fine > 1 then 1 else fine) else 0
					r, g, b = dress(h, slope, slope, 1.13, 0, 0.42, h, grain, w, level, snow0 + (snow1 - snow0) * o, dry0 + (dry1 - dry0) * o, young0 + (young1 - young0) * o, 0, 0)
				end
			end
			where[x], back = px, px
			if y >= 0 then
				write(pixels, at + (x - 1) * 4, 0xFF000000 + r // 1 + g // 1 * 256 + b // 1 * 65536)
			end
		end
		if y >= 0 then
			buffer.copy(pixels, at - 4, pixels, at, 4)
			buffer.copy(pixels, at + n * 4, pixels, at + (n - 1) * 4, 4)
		end
		before = z
		breathe()
	end
	local top = (p.v * page + p.u) * 4
	buffer.copy(pixels, top, pixels, top + page * 4, p.n * 4)
	buffer.copy(pixels, top + (p.n - 1) * page * 4, pixels, top + (p.n - 2) * page * 4, p.n * 4)
end

---------------------------------------------------------------- the mesh

-- The heights of a square, as they are drawn, with one more all round for its slopes. `lift` changes a height last of all.
-- `tints` takes the colour of every corner, as a packed number, for land that has no skin yet.
function Crags.sheet(x0: number, z0: number, n: number, size: number, lift: (number, number, number, number) -> number, place: (number, number) -> (number, number), tints: { number }?): buffer
	local cell = size / n
	local w = n + 3
	local out = buffer.create(w * w * 4)
	local line = fresh()
	local xs, a, b = table.create(w, 0), math.huge, -math.huge
	for i = -1, n + 1 do
		local x = place(x0 + i * cell, z0)
		xs[i + 2] = x
		a, b = math.min(a, x), math.max(b, x)
	end
	local before = table.create(w, 0)
	for j = -1, n + 1 do
		local _, z = place(x0, z0 + j * cell)
		row(z, a, b, line, broken)
		local beside = 0
		for i = 1, w do
			local x = xs[i]
			local h, gx, gz, much = read(line, x)
			local up, rib, bed = 0, 0.42, h
			if much > 0.02 then
				up, rib, bed = carve(x, z, h, gx, gz, much, 0, sway(x, z, h))
			end
			buffer.writef32(out, ((j + 1) * w + i - 1) * 4, lift(x, z, h, up))
			if tints then
				local top = h + up
				if j >= 0 and j <= n and i > 1 and i < w then
					local slope = sqrt((top - beside) ^ 2 + (top - before[i]) ^ 2) / cell
					local hold, wet, rust = stain(x, z, h)
					local dry, young = lush(x, z, h)
					local r, g, b_ = dress(h, slope, sqrt(gx * gx + gz * gz), hold, much, rib, bed, 0, (Realm.wood(x, z)), Realm.lake(x, z) or -1e9, Realm.snowline(x, z), dry, young, wet, rust)
					-- For client/Shapes 200 is plain, and it likes few colours better than many. Without its cracks bare rock
					-- would come out too light.
					local deep = if r < 140 then 2.8 else 4
					tints[j * (n + 1) + i - 1] = r // 5 * deep // 1 * 65536 + g // 5 * deep // 1 * 256 + b_ // 5 * deep // 1
				end
				beside, before[i] = top, top
			end
		end
		breathe()
	end
	return out
end

-- Cuts a square into as few triangles as will do: small ones where the land folds, large ones where it is even. `weigh`
-- answers how much an error of one stud matters at a place. Hands every triangle to `take` as corners 0 to n; no
-- corner lies on another's edge, so there are no cracks.
function Crags.cut(n: number, sheet: buffer, weigh: (number, number) -> number, step: number, take: (number, number, number, number, number, number) -> ())
	local w = n + 3
	local m = n + 1
	local wrong = buffer.create(m * m * 4)
	local function h(i: number, j: number): number
		return buffer.readf32(sheet, ((j + 1) * w + i + 1) * 4)
	end
	local function matter(i: number, j: number): number -- a steep face is off by less than its heights are
		local a, b = (h(i + 1, j) - h(i - 1, j)) / (2 * step), (h(i, j + 1) - h(i, j - 1)) / (2 * step)
		return weigh(i, j) / math.sqrt(1 + a * a + b * b)
	end
	local function lost(i: number, j: number): number
		return if i < 0 or j < 0 or i > n or j > n then 0 else buffer.readf32(wrong, (j * m + i) * 4)
	end
	-- From the finest squares up: what is lost by leaving a corner out, or any that hang on it.
	local d = 2
	while d <= n do
		local half, quarter = d // 2, d // 4
		for j = 0, n, half do
			local odd = j // half % 2 == 1
			for i = if odd then 0 else half, n, d do -- the middle of every side
				local e = if odd then (h(i, j - half) + h(i, j + half)) / 2 - h(i, j) else (h(i - half, j) + h(i + half, j)) / 2 - h(i, j)
				e = math.abs(e) * matter(i, j)
				if quarter > 0 then
					e = math.max(e, lost(i - quarter, j - quarter), lost(i + quarter, j - quarter), lost(i - quarter, j + quarter), lost(i + quarter, j + quarter))
				end
				buffer.writef32(wrong, (j * m + i) * 4, e)
			end
			if j % 8 == 0 then
				breathe()
			end
		end
		for j = half, n, d do -- the middle of every square, which lies on the longest side of two triangles
			for i = half, n, d do
				local even = ((i - half) // d + (j - half) // d) % 2 == 0
				local e = if even then (h(i - half, j - half) + h(i + half, j + half)) / 2 else (h(i + half, j - half) + h(i - half, j + half)) / 2
				e = math.abs(e - h(i, j)) * matter(i, j)
				e = math.max(e, lost(i - half, j), lost(i + half, j), lost(i, j - half), lost(i, j + half))
				buffer.writef32(wrong, (j * m + i) * 4, e)
			end
			if j % 8 == half then
				breathe()
			end
		end
		breathe()
		d *= 2
	end
	local function split(ax: number, ay: number, bx: number, by: number, cx: number, cy: number)
		local mx, my = (ax + bx) / 2, (ay + by) / 2
		if math.abs(ax - cx) + math.abs(ay - cy) > 1 and buffer.readf32(wrong, (my * m + mx) * 4) > 1 then
			split(cx, cy, ax, ay, mx, my)
			split(bx, by, cx, cy, mx, my)
		else
			take(ax, ay, bx, by, cx, cy)
		end
	end
	split(0, 0, n, n, n, 0)
	split(n, n, 0, 0, 0, n)
end

---------------------------------------------------------------- who looks where

-- What is seen from the places somebody can stand, for every square of 64 studs: how large a stud looks, in pixels, and
-- how much of the picture the square fills. Nothing where a nearer ridge hides it.
export type Sight = { stud: buffer, area: buffer }
local SW, SH = math.ceil(NX / 4), math.ceil(NZ / 4)
function Crags.sight(): Sight
	return { stud = buffer.create(SW * SH * 4), area = buffer.create(SW * SH * 4) }
end

-- Looks round from one place. `from` is how far off the land starts that this draws, `lens` how many pixels a stud at
-- one stud has in a direction, `share` what this place counts for among the others.
function Crags.look(into: Sight, eye: Vector3, from: number, reach: number, rays: number, share: number, lens: (number, number) -> number)
	local stud, area = into.stud, into.area
	for k = 0, rays - 1 do
		local a = k / rays * math.pi * 2
		local dx, dz = math.cos(a), math.sin(a)
		local zoom = lens(dx, dz)
		local wide = zoom * zoom * math.pi * 2 / rays * share
		local top, r = -0.8, 130
		while r < reach do
			local i, j = (eye.X + dx * r - X0) // G, (eye.Z + dz * r - Z0) // G
			if i < 0 or j < 0 or i >= NX or j >= NZ then
				break
			end
			local up = (buffer.readf32(grid, (j * NX + i) * 4) - eye.Y) / r
			if up > top - 30 / r then
				if r > from then
					local q = (j // 4 * SW + i // 4) * 4
					local was, now = buffer.readf32(stud, q), zoom / r
					if now > was then
						buffer.writef32(stud, q, now)
					end
					if up > top then
						buffer.writef32(area, q, buffer.readf32(area, q) + wide * (up - top))
					end
				end
				if up > top then
					top = up
				end
			end
			r += if r < 1300 then 18 else r * 0.014
		end
		if k % 4 == 0 then
			breathe()
		end
	end
end

-- Lets every square have the most of those around it: a ridge hides less than the measure thinks.
function Crags.widen(sight: Sight)
	local b = sight.stud
	local was = buffer.create(buffer.len(b))
	buffer.copy(was, 0, b)
	for j = 0, SH - 1 do
		for i = 0, SW - 1 do
			local best = 0
			for a = math.max(i - 1, 0), math.min(i + 1, SW - 1) do
				for c = math.max(j - 1, 0), math.min(j + 1, SH - 1) do
					best = math.max(best, buffer.readf32(was, (c * SW + a) * 4))
				end
			end
			buffer.writef32(b, (j * SW + i) * 4, best)
		end
		breathe()
	end
end

function Crags.seen(from: Sight, x: number, z: number): (number, number)
	local i, j = (x - X0) // 64, (z - Z0) // 64
	if i < 0 or j < 0 or i >= SW or j >= SH then
		return 0, 0
	end
	local q = (j * SW + i) * 4
	return buffer.readf32(from.stud, q), buffer.readf32(from.area, q)
end

----------------------------------------------------------------

-- One spot by itself: how far it is raised over the lie of the land, how high that is, how steep and how broken, and
-- where among the ribs and beds it lies.
local lone = fresh()
local function pick(x: number, z: number): (number, number, number, number, number, number)
	row(z, x, x, lone, broken)
	local h, gx, gz, much = read(lone, x)
	local up, rib, bed = 0, 0.5, h
	if much > 0.02 then
		up, rib, bed = carve(x, z, h, gx, gz, much, 0, sway(x, z, h))
	end
	return up, h, math.sqrt(gx * gx + gz * gz), much, rib, bed
end

-- For what stands on the land as it is drawn.
function Crags.up(x: number, z: number): number
	return (pick(x, z))
end

-- The colour of a large flat piece, which knows nothing of ribs and beds.
function Crags.plain(x: number, z: number, h: number, slope: number): (number, number, number)
	local dry, young = lush(x, z, h)
	return dress(h, slope, slope, 1.13, 0, 0.5, h, 0, (Realm.wood(x, z)), Realm.lake(x, z) or -1e9, Realm.snowline(x, z), dry, young, 0, 0)
end

-- `calm` are places that stay as Realm has them: x, z and how far round.
function Crags.load(pause: () -> (), calm: { { number } })
	breathe = pause
	grid, waters, woods = Realm.grids()
	survey(calm)
end

return Crags

--!nonstrict
-- Towns, ruins and small living things for the far country, each one mesh with its colours in
-- its corners. They are only seen from across a valley, so walls and roofs carry them.

local Hamlets = {}

local V = Vector3.new
local rgb = Color3.fromRGB
local pi = math.pi

local function ink(c: Color3): number
	return math.floor(c.R * 200) * 65536 + math.floor(c.G * 200) * 256 + math.floor(c.B * 200)
end

local function new(): any
	return { p = {}, n = {}, t = {}, f = {}, c = {} }
end

-- A flat face. Corners go round it; which way does not matter, the baker turns it to its normal.
local function face(s: any, n: Vector3, c: number, ...: Vector3)
	local base = #s.p
	local list = { ... }
	for k, p in list do
		s.p[base + k], s.n[base + k], s.c[base + k] = p, n, c
	end
	for k = 2, #list - 1 do
		local m = #s.f
		s.f[m + 1], s.f[m + 2], s.f[m + 3] = base + 1, base + k, base + k + 1
	end
end

local function box(s: any, cf: CFrame, size: Vector3, c: Color3, top: Color3?)
	local x, y, z = size.X / 2, size.Y / 2, size.Z / 2
	local function at(a: number, b: number, d: number): Vector3
		return cf * V(a * x, b * y, d * z)
	end
	local col, lid = ink(c), ink(top or c)
	face(s, cf.RightVector, col, at(1, -1, -1), at(1, 1, -1), at(1, 1, 1), at(1, -1, 1))
	face(s, -cf.RightVector, col, at(-1, -1, -1), at(-1, 1, -1), at(-1, 1, 1), at(-1, -1, 1))
	face(s, -cf.LookVector, col, at(-1, -1, 1), at(-1, 1, 1), at(1, 1, 1), at(1, -1, 1))
	face(s, cf.LookVector, col, at(-1, -1, -1), at(-1, 1, -1), at(1, 1, -1), at(1, -1, -1))
	face(s, cf.UpVector, lid, at(-1, 1, -1), at(1, 1, -1), at(1, 1, 1), at(-1, 1, 1))
end

-- A gabled roof whose ridge runs along Z, on eaves at the middle of `cf`.
local function gable(s: any, cf: CFrame, wide: number, tall: number, long: number, c: Color3, wall: Color3)
	local x, z = wide / 2, long / 2
	local function at(a: number, b: number, d: number): Vector3
		return cf * V(a * x, b * tall, d * z)
	end
	local col = ink(c)
	local up = V(tall, x, 0).Unit
	face(s, cf:VectorToWorldSpace(up), col, at(1.12, -0.12, -1.06), at(0, 1, -1.06), at(0, 1, 1.06), at(1.12, -0.12, 1.06))
	face(s, cf:VectorToWorldSpace(V(-up.X, up.Y, 0)), col, at(-1.12, -0.12, -1.06), at(0, 1, -1.06), at(0, 1, 1.06), at(-1.12, -0.12, 1.06))
	face(s, -cf.LookVector, ink(wall), at(-1, 0, 1), at(0, 1, 1), at(1, 0, 1))
	face(s, cf.LookVector, ink(wall), at(-1, 0, -1), at(0, 1, -1), at(1, 0, -1))
end

-- A round or many-sided shaft, with a cone on it if `cap` is given.
local function shaft(s: any, at: Vector3, r: number, tall: number, sides: number, c: Color3, cap: number?, roof: Color3?, taper: number?)
	local col = ink(c)
	local r2 = r * (taper or 1)
	for k = 1, sides do
		local a, b = (k - 0.5) / sides * pi * 2, (k + 0.5) / sides * pi * 2
		local d, e, n = V(math.cos(a), 0, math.sin(a)), V(math.cos(b), 0, math.sin(b)), V(math.cos((a + b) / 2), 0, math.sin((a + b) / 2))
		face(s, n, col, at + d * r, at + d * r2 + V(0, tall, 0), at + e * r2 + V(0, tall, 0), at + e * r)
		if cap then
			face(s, (n + V(0, 0.5, 0)).Unit, ink(roof or c), at + d * r2 * 1.18 + V(0, tall - 0.6, 0), at + V(0, tall + cap, 0), at + e * r2 * 1.18 + V(0, tall - 0.6, 0))
		else
			face(s, Vector3.yAxis, col, at + V(0, tall, 0), at + d * r2 + V(0, tall, 0), at + e * r2 + V(0, tall, 0))
		end
	end
end

local STONE, OLD, PALE = rgb(158, 154, 146), rgb(132, 130, 124), rgb(206, 200, 188)
local MOSS, SNOW = rgb(98, 116, 74), rgb(236, 240, 246)
local PLASTER = { rgb(226, 214, 190), rgb(214, 196, 166), rgb(232, 226, 212), rgb(204, 178, 146), rgb(190, 164, 132) }
local TILES = { rgb(150, 78, 56), rgb(136, 68, 52), rgb(164, 92, 62), rgb(120, 72, 60) }
local SLATES = { rgb(82, 90, 104), rgb(70, 78, 90), rgb(94, 100, 110) }
local LAMP = rgb(255, 206, 132)

local function windows(glow: any, cf: CFrame, w: number, h: number, d: number, rng: Random)
	for _, side in { -1, 1 } do
		for k = 1, math.max(1, math.floor(d / 6)) do
			if rng:NextNumber() < 0.6 then
				local at = cf * CFrame.new(side * (w / 2 + 0.12), rng:NextNumber(-0.1, 0.25) * h, (k - 0.5) * 6 - d / 2)
				local u, v = at.UpVector * 1.1, at.LookVector * 0.8
				face(glow, cf.RightVector * side, ink(LAMP), at.Position - u - v, at.Position + u - v, at.Position + u + v, at.Position - u + v)
			end
		end
	end
end

local function house(s: any, glow: any, at: Vector3, yaw: number, rng: Random, snowy: boolean, tiles: { Color3 }, big: number)
	local w, d, h = rng:NextNumber(9, 13) * big, rng:NextNumber(12, 19) * big, rng:NextNumber(8, 14) * big
	local cf = CFrame.new(at) * CFrame.Angles(0, yaw, 0)
	local wall = PLASTER[rng:NextInteger(1, #PLASTER)]
	box(s, cf * CFrame.new(0, h / 2 - 7, 0), V(w, h + 14, d), wall)
	local roof = tiles[rng:NextInteger(1, #tiles)]
	gable(s, cf * CFrame.new(0, h, 0), w, w * rng:NextNumber(0.55, 0.8), d, if snowy then roof:Lerp(SNOW, 0.82) else roof, wall)
	box(s, cf * CFrame.new(w * 0.22, h + w * 0.5, d * 0.24), V(1.8, 7, 1.8), OLD)
	windows(glow, cf * CFrame.new(0, h * 0.45, 0), w, h, d, rng)
	return cf * V(w * 0.22, h + w * 0.5 + 4, d * 0.24)
end

local function church(s: any, glow: any, at: Vector3, yaw: number, big: number, roof: Color3)
	local cf = CFrame.new(at) * CFrame.Angles(0, yaw, 0)
	box(s, cf * CFrame.new(0, 7 * big - 7, 0), V(15 * big, 14 * big + 14, 34 * big), PALE)
	gable(s, cf * CFrame.new(0, 14 * big, 0), 15 * big, 12 * big, 34 * big, roof, PALE)
	local tower = cf * CFrame.new(0, 0, -21 * big)
	box(s, tower * CFrame.new(0, 17 * big - 7, 0), V(10 * big, 34 * big + 14, 10 * big), PALE)
	shaft(s, tower * V(0, 34 * big, 0), 6.4 * big, 1, 8, PALE, 30 * big, roof)
	windows(glow, cf * CFrame.new(0, 7 * big, 0), 15 * big, 10 * big, 30 * big, Random.new(3))
end

-- A wall that follows the ground, with teeth, broken where `ruin` says so.
local function wall(s: any, ground: (number, number) -> number, a: Vector3, b: Vector3, tall: number, thick: number, c: Color3, rng: Random, ruin: number)
	local way = b - a
	local long = way.Magnitude
	local n = math.max(1, math.floor(long / 11))
	for k = 1, n do
		local mid = a + way * ((k - 0.5) / n)
		local h = tall * (if rng:NextNumber() < ruin then rng:NextNumber(0.15, 0.75) else 1)
		local y = math.max(ground(mid.X, mid.Z), mid.Y - 18)
		local cf = CFrame.lookAt(V(mid.X, y, mid.Z), V(mid.X + way.X, y, mid.Z + way.Z))
		box(s, cf * CFrame.new(0, h / 2 - 8, 0), V(thick, h + 16, long / n + 0.6), c, if ruin > 0 then c:Lerp(MOSS, 0.45) else c)
		if h == tall then
			for q = -1, 1, 2 do
				box(s, cf * CFrame.new(thick * 0.3, h + 1.2, q * long / n / 4), V(thick * 0.4, 2.6, long / n / 4), c)
			end
		end
	end
end

-- Meadows round a village, each shut in by dry-stone walls that neighbours share, low and laid along
-- the ground. None where it is steep, wooded or under water; and each has its gateway toward the houses.
local function fields(s: any, site: any, realm: any, rng: Random, snowy: boolean)
	local COUNT = 11
	local side, top = if snowy then STONE:Lerp(SNOW, 0.3) else STONE, if snowy then SNOW else STONE:Lerp(MOSS, 0.5)
	local function spot(a: number, d: number): Vector3
		local x, z = site.x + math.cos(a) * d, site.z + math.sin(a) * d
		return V(x, realm.drawn(x, z), z)
	end
	local function dike(from: { number }, to: { number }, gap: number?)
		local n = math.ceil((spot(from[1], from[2]) - spot(to[1], to[2])).Magnitude / 13)
		local last = spot(from[1], from[2])
		for k = 1, n do
			local t = k / n
			local at = spot(from[1] + (to[1] - from[1]) * t, from[2] + (to[2] - from[2]) * t)
			if k ~= gap then
				local out = ((at - last) * V(1, 0, 1)).Unit:Cross(Vector3.yAxis)
				local up, down, half = V(0, 2.3, 0), V(0, -2, 0), out * 0.8
				face(s, out, ink(side), last + down + half, at + down + half, at + up + half, last + up + half)
				face(s, -out, ink(side), last + down - half, at + down - half, at + up - half, last + up - half)
				face(s, Vector3.yAxis, ink(top), last + up + half, at + up + half, at + up - half, last + up - half)
			end
			last = at
		end
	end
	local function mown(a: number, d: number): boolean
		local p, q, r = spot(a, d), spot(a, d + 12), spot(a + 12 / d, d)
		return (q.Y - p.Y) ^ 2 + (r.Y - p.Y) ^ 2 < 9 ^ 2 and realm.wood(p.X, p.Z) < 0.35 and not realm.lake(p.X, p.Z)
	end
	-- The bounds that run out from the houses go on for as long as there is grass.
	local lines: { any } = {}
	for k = 1, COUNT do
		local a, near = (k + rng:NextNumber(-0.28, 0.28)) / COUNT * pi * 2, site.r + rng:NextNumber(32, 42)
		local far, most = near, near + rng:NextNumber(48, 96)
		while far < most and mown(a, far) do
			far += 8
		end
		lines[k] = { a = a, near = near, far = far }
	end
	local good = {}
	for k, l in lines do
		local m = lines[k % COUNT + 1]
		local turn = if k == COUNT then pi * 2 else 0
		good[k] = l.far - l.near > 20 and m.far - m.near > 20
		for u = 0.25, 0.75, 0.25 do
			for v = 0, 1, 0.5 do
				good[k] = good[k] and mown(l.a + (m.a + turn - l.a) * u, (l.near + (m.near - l.near) * u) * (1 - v) + (l.far + (m.far - l.far) * u) * v)
			end
		end
	end
	for k, l in lines do
		local m = lines[k % COUNT + 1]
		local turn = if k == COUNT then pi * 2 else 0
		if good[k] or good[(k - 2) % COUNT + 1] then
			dike({ l.a, l.near }, { l.a, l.far })
		end
		if good[k] then
			dike({ l.a, l.near }, { m.a + turn, m.near }, 3)
			dike({ l.a, l.far }, { m.a + turn, m.far })
		end
	end
end

local KINDS: { [string]: any } = {}

function KINDS.village(s, glow, puffs, site, ground, rng, realm)
	local snowy = site.y > 900
	church(s, glow, V(site.x, ground(site.x, site.z), site.z), rng:NextNumber(0, 6.28), 0.8, if snowy then SNOW else SLATES[1])
	for k = 1, 30 do
		local a, d = k * 2.39996, site.r * math.sqrt(k / 30) * 0.98 + 18
		local x, z = site.x + math.cos(a) * d, site.z + math.sin(a) * d
		-- Neither dug in to its roof on the uphill side nor clear of the land as it is drawn on the other
		local y = (realm.drawn(x, z))
		local low, high = y, y
		for c = 0, 3 do
			local h = (realm.drawn(x + (c % 2 * 2 - 1) * 7, z + (c // 2 * 2 - 1) * 7))
			low, high = math.min(low, h), math.max(high, h)
		end
		if high - low > 11 then -- too steep to build on
			continue
		end
		y = math.min(math.max(y, high - 2.5), low + 6.5)
		local top = house(s, glow, V(x, y, z), a + rng:NextNumber(-0.3, 0.3) + (if k % 2 == 0 then pi / 2 else 0), rng, snowy, if site.y > 700 then SLATES else TILES, 1)
		if k % 9 == 2 then
			table.insert(puffs, top)
		end
	end
	fields(s, site, realm, rng, snowy)
end

function KINDS.town(s, glow, puffs, site, ground, rng)
	local c = V(site.x, 0, site.z)
	local R = site.r * 0.86
	-- the keep on its mound, the cathedral on the square
	local kx, kz = site.x + R * 0.42, site.z + R * 0.3
	local ky = ground(kx, kz)
	box(s, CFrame.new(kx, ky + 22, kz), V(46, 64, 46), STONE)
	for _, d in { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } } do
		shaft(s, V(kx + d[1] * 24, ky - 8, kz + d[2] * 24), 9, 78, 8, STONE, 26, SLATES[1])
	end
	shaft(s, V(kx, ky + 40, kz), 12, 56, 8, PALE, 40, SLATES[2])
	church(s, glow, V(site.x - 18, ground(site.x, site.z), site.z - 14), 0.6, 1.9, SLATES[1])
	-- streets: rings of houses, cut by eight ways to the gates
	local count = 0
	for ring = 1, 5 do
		local r = R * (0.24 + ring * 0.138)
		local n = math.floor(r * pi * 2 / 19)
		for k = 1, n do
			local a = k / n * pi * 2 + ring * 0.13
			local gate = a % (pi / 4)
			if math.min(gate, pi / 4 - gate) * r > 8 then
				local x, z = c.X + math.cos(a) * r, c.Z + math.sin(a) * r
				if (x - kx) ^ 2 + (z - kz) ^ 2 > 46 ^ 2 and ground(x, z) > 299 then
					local top = house(s, glow, V(x, ground(x, z), z), -a + (if rng:NextNumber() < 0.75 then pi / 2 else 0), rng, false, TILES, 1.05)
					count += 1
					if count % 26 == 7 then
						table.insert(puffs, top)
					end
				end
			end
		end
	end
	-- the walls and their towers
	local last = nil
	for k = 0, 16 do
		local a = k / 16 * pi * 2 + pi / 16
		local x, z = c.X + math.cos(a) * site.r, c.Z + math.sin(a) * site.r
		local at = V(x, math.max(ground(x, z), 297), z)
		if last then
			wall(s, ground, last, at, 22, 7, STONE, rng, 0)
		end
		if k < 16 then
			shaft(s, at - V(0, 10, 0), 9, 46, 8, STONE, if k % 4 == 0 then 20 else nil, TILES[1], 0.94)
		end
		last = at
	end
	-- piers and moored boats on the lake side
	for k = -3, 3 do
		local x = site.x + k * 38
		for z = site.z - site.r - 10, site.z - site.r - 260, -12 do
			if ground(x, z) < 296 then
				box(s, CFrame.new(x, 297.4, z - 34), V(6, 1.2, 70), rgb(112, 88, 64))
				for q = 1, 3 do
					Hamlets.boat(k * 7 + q, s, CFrame.new(x + (if q % 2 == 0 then 9 else -9), 296, z - 14 - q * 14) * CFrame.Angles(0, rng:NextNumber(-0.2, 0.2), 0))
				end
				break
			end
		end
	end
end

function KINDS.castle(s, glow, _, site, ground, rng)
	local base = V(site.x, site.y, site.z)
	local last, first = nil, nil
	for k = 1, 7 do
		local a = k / 7 * pi * 2 + 0.3
		local at = base + V(math.cos(a), 0, math.sin(a)) * site.r * rng:NextNumber(0.82, 0.98)
		at = V(at.X, ground(at.X, at.Z), at.Z)
		first = first or at
		if last then
			wall(s, ground, last, at, 26, 6, OLD, rng, 0.42)
		end
		local whole = k % 3 ~= 0
		shaft(s, at - V(0, 12, 0), 10, if whole then 58 else 32, 9, OLD, if k == 4 then 22 else nil, SLATES[2], 0.93)
		last = at
	end
	wall(s, ground, last :: any, first :: any, 26, 6, OLD, rng, 0.6)
	-- the keep: one corner has come down
	box(s, CFrame.new(base + V(0, 24, 0)), V(36, 72, 30), STONE, MOSS)
	box(s, CFrame.new(base + V(-9, 66, -5)), V(18, 14, 20), STONE, MOSS)
	box(s, CFrame.new(base + V(13, 64, 10)), V(6, 10, 6), STONE)
	shaft(s, base + V(24, -8, -16), 11, 104, 10, STONE, nil, nil, 0.9)
	for k = 1, 7 do
		local a = k / 7 * pi * 2
		if k ~= 3 and k ~= 4 then
			box(s, CFrame.new(base + V(24 + math.cos(a) * 8.6, 98, -16 + math.sin(a) * 8.6)), V(3, 6, 3), STONE)
		end
	end
	windows(glow, CFrame.new(base + V(0, 30, 0)), 36, 30, 30, Random.new(2))
	for _ = 1, 14 do
		local a, d = rng:NextNumber(0, 6.28), rng:NextNumber(20, site.r)
		local x, z = site.x + math.cos(a) * d, site.z + math.sin(a) * d
		box(s, CFrame.new(x, ground(x, z), z) * CFrame.Angles(rng:NextNumber(-0.6, 0.6), a, rng:NextNumber(-0.5, 0.5)), V(1, 0.7, 1.2) * rng:NextNumber(4, 9), OLD, MOSS)
	end
end

function KINDS.fort(s, glow, _, site, ground, rng)
	local base = V(site.x, site.y, site.z)
	local corners = {}
	for k = 1, 5 do
		local a = k / 5 * pi * 2
		local x, z = site.x + math.cos(a) * site.r, site.z + math.sin(a) * site.r
		corners[k] = V(x, ground(x, z), z)
	end
	for k, at in corners do
		wall(s, ground, at, corners[k % 5 + 1], 34, 10, STONE, rng, 0.2)
		shaft(s, at - V(0, 14, 0), 15, 62, 6, STONE, nil, nil, 0.86)
	end
	-- twin gate towers with an arch between, two banners long since torn
	for _, d in { -1, 1 } do
		shaft(s, base + V(d * 22, -8, 0), 13, 104, 8, OLD, 34, SLATES[2], 0.92)
		box(s, CFrame.new(base + V(d * 22, 70, -13.4)), V(6, 34, 0.6), rgb(128, 40, 44))
	end
	box(s, CFrame.new(base + V(0, 66, 0)), V(36, 16, 14), OLD)
	box(s, CFrame.new(base + V(0, 12, 26)), V(54, 38, 22), STONE, MOSS)
	windows(glow, CFrame.new(base + V(0, 66, 0)) * CFrame.Angles(0, pi / 2, 0), 14, 8, 30, Random.new(5))
end

function KINDS.abbey(s, glow, puffs, site, ground, rng)
	local at = V(site.x, site.y, site.z)
	for k = 0, 2 do -- terraces down the rock
		box(s, CFrame.new(at + V(0, -12 - k * 15, 0)), V(78 + k * 20, 24, 60 + k * 18), STONE, SNOW)
	end
	church(s, glow, at, pi / 2, 1.25, SLATES[1])
	for _, d in { { -30, -20, 0 }, { -30, 20, 0 }, { 28, 22, pi / 2 }, { 4, 25, pi / 2 } } do
		house(s, glow, at + V(d[1], 0, d[2]), d[3], rng, true, SLATES, 1.25)
	end
	shaft(s, at + V(32, 0, -20), 7, 40, 8, PALE, 18, SLATES[1])
	table.insert(puffs, at + V(-30, 24, 20))
end

function KINDS.temple(s, _, _, site, ground, rng)
	local at = V(site.x, site.y, site.z)
	local OLDER = PALE:Lerp(MOSS, 0.25)
	for k = 0, 3 do
		box(s, CFrame.new(at + V(0, k * 3 - 5, 0)), V(92 - k * 9, 10, 64 - k * 9), OLDER, OLDER:Lerp(MOSS, 0.3))
	end
	local floor = at.Y + 9
	for _, side in { -1, 1 } do
		for k = 0, 6 do
			local whole = rng:NextNumber() > 0.32
			local p = V(at.X - 27 + k * 9, floor, at.Z + side * 14)
			shaft(s, p, 2, if whole then 26 else rng:NextNumber(5, 17), 8, PALE)
			if whole then
				box(s, CFrame.new(p + V(0, 27, 0)), V(9.2, 2.6, 5), PALE, MOSS)
			else -- its drums lie where they rolled
				for q = 1, 3 do
					local x, z = p.X + rng:NextNumber(-8, 8), p.Z + side * rng:NextNumber(12, 26)
					box(s, CFrame.new(x, ground(x, z) + 1, z) * CFrame.Angles(rng:NextNumber(0, 3), q, 0.4), V(3.6, 4.6, 3.6), PALE, MOSS)
				end
			end
		end
	end
	shaft(s, V(at.X, floor, at.Z), 8, 6, 12, STONE)
	shaft(s, V(at.X, floor + 6, at.Z), 5.4, 1.2, 12, rgb(214, 172, 84))
	for _, side in { -1, 1 } do -- roots and ivy over the steps
		box(s, CFrame.new(at + V(side * 40, 2, 18)) * CFrame.Angles(0.2, 0.4, side * 0.3), V(14, 7, 20), MOSS)
	end
end

function KINDS.tower(s, glow, _, site, _, _)
	local at = V(site.x, site.y - 10, site.z)
	shaft(s, at, 11, 64, 9, OLD, nil, nil, 0.8)
	shaft(s, at + V(0, 62, 0), 11, 5, 9, STONE)
	for k = 1, 9 do
		local a = k / 9 * pi * 2
		box(s, CFrame.new(at + V(math.cos(a) * 9.6, 69, math.sin(a) * 9.6)), V(3, 5, 3), STONE)
	end
	shaft(glow, at + V(0, 67, 0), 3.4, 3, 7, rgb(255, 150, 60), 8, rgb(255, 176, 84))
end

function KINDS.light(s, glow, _, site, _, _)
	local at = V(site.x, math.max(site.y, 299) - 12, site.z)
	shaft(s, at, 22, 14, 10, OLD)
	for k = 0, 4 do
		shaft(s, at + V(0, 13 + k * 13, 0), 9 - k, 13, 10, if k % 2 == 0 then PALE else rgb(168, 62, 50), nil, nil, 1 - 1 / (9 - k))
	end
	shaft(glow, at + V(0, 78, 0), 3.4, 7, 10, rgb(255, 232, 170))
	shaft(s, at + V(0, 85, 0), 4.6, 0.6, 10, SLATES[2], 6, SLATES[2])
end

-- Everything for one place: its walls, its lit windows, and where smoke rises. `realm.height` is the lie of the land, into
-- which large things are built deep; what only stands on it goes by `realm.drawn`, the land as one sees it.
function Hamlets.build(site: any, realm: any): any
	local solid, glow, puffs = new(), new(), {}
	KINDS[site.kind](solid, glow, puffs, site, realm.height, Random.new(#site.name * 91 + site.r), realm)
	return { solid = solid, glow = glow, smoke = puffs }
end

-- A lake boat with one tall sail, its waterline at the origin; or added to `into` at `cf`, sail down.
function Hamlets.boat(k: number, into: any?, cf: CFrame?): any
	local s = into or new()
	local at = cf or CFrame.new()
	local hull = ink(({ rgb(120, 78, 52), rgb(66, 84, 104), rgb(150, 62, 48) })[k % 3 + 1])
	local bow, stern, l, r = at * V(0, 3.2, -11), at * V(0, 2.8, 9), at * V(-3.4, 2.4, 0), at * V(3.4, 2.4, 0)
	local keel = at * V(0, -2, 0)
	for _, e in { { bow, l }, { l, stern }, { stern, r }, { r, bow } } do
		local n = (e[1] - keel):Cross(e[2] - keel).Unit
		face(s, if n:Dot((e[1] + e[2]) / 2 - keel) > 0 then n else -n, hull, e[1], e[2], keel)
	end
	face(s, Vector3.yAxis, ink(rgb(156, 122, 84)), bow, l, stern, r)
	box(s, at * CFrame.new(0, 11, -1), V(0.6, 18, 0.6), rgb(96, 74, 54))
	if not into then
		local n = at.RightVector
		local c = ink(({ rgb(236, 226, 204), rgb(186, 74, 56), rgb(222, 180, 104) })[k % 3 + 1])
		face(s, n, c, at * V(0.4, 20, -1), at * V(1.6, 4.6, 8.5), at * V(0.4, 4.2, -1))
		face(s, n, c, at * V(0.4, 18, -1.4), at * V(1, 4, -9.5), at * V(0.4, 4.2, -1.4))
	end
	return s
end

function Hamlets.bird(): any
	local s = new()
	local c, d = ink(rgb(52, 50, 54)), ink(rgb(74, 72, 78))
	face(s, Vector3.yAxis, c, V(0, 0, -1.6), V(0.5, 0, 0), V(0, 0, 2), V(-0.5, 0, 0))
	for _, side in { -1, 1 } do
		face(s, V(side * -0.3, 1, 0).Unit, d, V(side * 0.4, 0, -0.7), V(side * 2.4, 0.8, -0.3), V(side * 4.6, 0.3, 0.9), V(side * 0.4, 0, 0.6))
	end
	return s
end

function Hamlets.herd(x: number, z: number, count: number, kind: string, realm: any): any
	local s = new()
	local rng = Random.new(x + z)
	for _ = 1, count do
		local a, b = x + rng:NextNumber(-60, 60), z + rng:NextNumber(-60, 60)
		local cf = CFrame.new(a, realm.drawn(a, b), b) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
		if kind == "sheep" then
			box(s, cf * CFrame.new(0, 2.6, 0), V(2.2, 2.2, 3.6), rgb(232, 228, 216))
			box(s, cf * CFrame.new(0, 2.8, -2.3), V(1, 1.2, 1.4), rgb(58, 54, 52))
			box(s, cf * CFrame.new(0, 0.8, 0), V(1.4, 1.8, 2.6), rgb(58, 54, 52))
		else
			box(s, cf * CFrame.new(0, 4.4, 0), V(1.8, 2.2, 5), rgb(142, 98, 62))
			box(s, cf * CFrame.new(0, 6.2, -2.8) * CFrame.Angles(0.5, 0, 0), V(0.9, 3.4, 1), rgb(142, 98, 62))
			box(s, cf * CFrame.new(0, 7.9, -3.6), V(0.9, 1, 2), rgb(120, 82, 54))
			for _, d in { -1, 1 } do
				box(s, cf * CFrame.new(d * 0.9, 9.6, -3.2) * CFrame.Angles(0, 0, -d * 0.5), V(0.25, 3, 0.25), rgb(214, 198, 170))
				box(s, cf * CFrame.new(d * 0.6, 1.8, -1.9), V(0.45, 3.6, 0.45), rgb(110, 76, 50))
				box(s, cf * CFrame.new(d * 0.6, 1.8, 1.9), V(0.45, 3.6, 0.45), rgb(110, 76, 50))
			end
		end
	end
	return s
end

return Hamlets

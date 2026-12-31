--!nonstrict
--!native
--!optimize 2
-- The shape of the land beside each road, as a pure function of (x, z). The server
-- builds terrain from it and the client plants on it, and neither has to raycast.

local Track = require(script.Parent.Track)
local Noise = require(script.Parent.Noise)

local Land = {}

local SNOW, ROCK, GRASS, GROUND = Enum.Material.Snow, Enum.Material.Rock, Enum.Material.Grass, Enum.Material.Ground
local LEAFY, SAND, SANDSTONE = Enum.Material.LeafyGrass, Enum.Material.Sand, Enum.Material.Sandstone
local SLATE, LIMESTONE, BASALT, MUD = Enum.Material.Slate, Enum.Material.Limestone, Enum.Material.Basalt, Enum.Material.Mud
local noise = math.noise

-- Height, distance from the road edge, where a tunnel runs beneath the road's own height, and
-- how much loose stone lies there, 0 to 1.
export type Ground = (x: number, z: number) -> (number, number, number?, number?)

local made: { [string]: Ground } = {} -- the last land made for each theme, for its painter

-- Spreads a list of { distance, value } over the road's samples.
local function along(n: number, list: { { number } }): { number }
	local out, k = table.create(n, 0), 1
	for i = 1, n do
		while k < #list - 1 and i * 4 > list[k + 1][1] do
			k += 1
		end
		local a, b = list[k], list[k + 1]
		out[i] = a[2] + (b[2] - a[2]) * Track.smooth((i * 4 - a[1]) / (b[1] - a[1]))
	end
	return out
end

-- Water works downhill, away from or towards the road, so the ribs and gullies of a mountainside
-- are laid out along it. Every so often a gully is cut deeper, and drops its stones in a fan at
-- the foot of the slope. Returns how high the rib stands, how deep in a gully this is and how far
-- into a fan, each 0 to 1.
local GULLY = 118
local function drainage(x: number, z: number, s: number, d: number, side: number): (number, number, number)
	local wander = noise(x / 120, z / 120, 12.4) * 0.5
	local rib = Noise.ridge(s / 96 + wander + side * 31.7, d / 340, 8.8, 3)
	local u = s / GULLY + side * 0.37
	local cut, fan = 0, 0
	for k = math.floor(u - 0.5), math.floor(u - 0.5) + 1 do
		local strong = math.clamp(0.55 + noise(k * 0.739, side * 3.3, 6.1) * 1.9, 0, 1)
		if strong > 0 then
			local off = math.abs((u - k - 0.5 - noise(k * 1.31, side * 5.7, 2.6) * 0.5) * GULLY + noise(d / 46, k * 1.7, 4.1) * math.min(d * 0.2, 16))
			local v = 1 - off / (6 + d * 0.13)
			if v > 0 then
				cut = math.max(cut, v * (0.5 + v * 0.5) * strong)
			end
			local spread = 1 - off / (7 + math.max(58 - d, 0) * 0.62)
			if spread > 0 and d < 74 then
				fan = math.max(fan, Track.smooth(spread * 1.4) * strong)
			end
		end
	end
	return rib, cut, fan
end

-- Beds of rock stand out as ledges with steep risers between them, dipping gently to one side.
local function bedded(h: number, x: number, z: number, thick: number): number
	local t = (h + x * 0.12 - z * 0.08 + noise(x / 75, z / 75, 21.7) * 15) / thick
	local f = t % 1
	return h + ((if f < 0.64 then f * 0.3 else 0.192 + (f - 0.64) * 2.2444) - f) * thick
end

-- Height function for a course: a road-hugging shoulder, then a valley on one
-- side and a mountainside on the other, trading places as the road descends.
function Land.forCourse(course: any, style: any): (Ground, { [number]: { number } })
	local STEP = 8
	local anchors: { { path: any, i: number, x: number, z: number } } = {}
	local cells: { [number]: { number } } = {}
	local chunks: { [number]: { number } } = {}
	local reach = style.reach
	local floor = if style.sea then course.bottom - 24 else -math.huge -- the sea bed
	for _, path in course.paths do
		for i = path.i0, path.i1, STEP do
			local p = path.P[i]
			table.insert(anchors, { path = path, i = i, x = p.X, z = p.Z })
			local index = #anchors
			local cx, cz = math.floor(p.X / 64), math.floor(p.Z / 64)
			local r = math.ceil((reach + 70) / 64)
			for a = -r, r do
				for b = -r, r do
					local key = (cx + a) * 65536 + cz + b
					local list = cells[key]
					if not list then
						list = {}
						cells[key] = list
						chunks[key] = { cx + a, cz + b }
					end
					table.insert(list, index)
				end
			end
		end
	end

	-- What the set dressing asks of the ground at each sample.
	local drop, wall = table.create(course.n, 0), table.create(course.n, 0)
	local level, sheer = table.create(course.n, 0), table.create(course.n, 0) -- building land; cliff
	local cover = table.create(course.n, 0) -- hill standing over a tunnel, in studs
	local stone, soft = nil :: any, nil :: any
	if style.stone then
		stone, soft = along(course.n, style.stone), along(course.n, style.soft)
	end
	for _, zone in course.zones do
		for i = math.max(1, math.floor(zone.s0 / 4)), math.min(course.n, math.floor(zone.s1 / 4)) do
			local x = (i * 4 - zone.s0) / (zone.s1 - zone.s0)
			local ease = Track.smooth(math.min(x, 1 - x) / 0.16)
			if zone.kind == "bridge" then
				drop[i] = ease
			elseif zone.kind == "gallery" then
				wall[i] = -zone.side * ease
			elseif zone.kind == "town" then
				-- The start and finish run off the ends of the road, so they stay level there.
				local a, b = if zone.s0 < 40 then 1 else x / 0.16, if zone.s1 > course.length - 40 then 1 else (1 - x) / 0.16
				level[i] = Track.smooth(math.min(a, b))
			elseif zone.kind == "tunnel" then
				local s = math.min(i * 4 - zone.s0, zone.s1 - i * 4) - 6
				cover[i] = if s > 0 then 47 + 34 * Track.smooth(s / 90) else 0
			elseif zone.kind == "switchback" then
				local bend = math.clamp(course.curvature[i] * 420, -1, 1)
				wall[i] = bend * ease
				sheer[i] = math.abs(bend) * ease
			end
		end
	end

	-- A hillside of rolling ground: the whole of the coast, and in the Alps the strip along the road.
	local function rolling(x: number, z: number, d: number, rise: number, road: number, i: number): number
		local curve = if rise > 0 then d ^ 1.18 * 0.62 else d ^ 1.08 * 0.8
		local h = road - 1.6 + rise * curve
		if sheer[i] > 0 and rise > 0 then -- a rock face, starting just past the ditch
			-- Ledges and gullies, so it breaks up the light instead of standing like a dam.
			local jag = noise(x / 23, z / 23, 3.3) * 11 + noise(x / 9, z / 9, 5.1) * 5
			local tall = 30 + noise(x / 47, z / 47, 7.7) * 26
			h += sheer[i] * (tall * Track.smooth((d - 14 + math.max(jag, -9)) / 15) + math.clamp((d - 10) / 12, 0, 1) * noise(x / 6, z / 6, 1.9) * 5)
		end
		-- Nothing within 10 studs of the road, full strength further out.
		local wild = math.clamp((d - 10) / 90, 0, 1)
		-- Land past the drawn edge is only ever asked for its slope, so it can stay plain.
		if wild > 0 and d < style.reach + 12 then
			local wx, wz = Noise.warp(x, z, 150, 40)
			h += Noise.fbm(wx / 105, wz / 105, 3.1, 4) * style.hills * wild
			local crest = Noise.ridge(wx / 230, wz / 230, style.phase, 4) - 0.4
			h += crest * style.ridges * Track.smooth((d - 25) / 130) * (if rise > 0 then 1 else 0.4)
		end
		if level[i] > 0 then
			-- Room for houses: a shelf beside the road that eases back into the hillside.
			h += (road - 1.6 - h) * level[i] * (1 - Track.smooth((d - 58) / 90))
		end
		return h
	end

	-- A slope in the Alps, from the verge up or down to where the horizon's mountains take over.
	local function slope(x: number, z: number, s: number, d: number, side: number, rise: number, road: number, i: number, tall: number): (number, number)
		local up, rock = rise > 0, stone[i]
		local out = Track.smooth((d - 8) / 42)
		-- Spurs and coves: the mountainside comes and goes along the road.
		rise *= 1 + (soft[i] * (1 + noise(s / 205, side * 4.7, 9.6) * 0.8) - 1) * out
		local curve = if up then d ^ 1.13 * 0.66 else d ^ 1.08 * 0.8
		if not up then -- a verge wide enough to stand on before it falls away
			curve *= 1 - 0.62 * Track.smooth((d - 8) / 8) * (1 - Track.smooth((d - 20) / 26))
		end
		local h = road - 1.6 + rise * curve
		if d <= 8 then
			return h, 0
		end
		local steep = math.min(math.abs(rise) * 1.25, 1.2)
		local wild = math.clamp((d - 10) / 80, 0, 1)
		local rib, cut, fan = drainage(x, z, s, d, side)
		h += (Noise.fbm(x / 175, z / 175, 3.1, 2) * 24 + noise(x / 47, z / 47, 6.2) * 7) * wild * (0.35 + soft[i] * 0.65)
		h += (rib - 0.34) * (16 + 34 * rock) * wild * (0.12 + steep)
		h -= cut * (4 + (10 + 16 * rock) * wild) * math.min(steep + 0.1, 1) * Track.smooth((d - 12) / 20)
		local loose = 0
		local face = if up then sheer[i] * tall else 0
		if face > 0 then
			-- A cliff beside the road: it stands back where a couloir comes down.
			local from = 13 + cut * 26 + (1 - rib) * 9 + math.max(noise(x / 11, z / 11, 5.1) * 7, -4)
			h += face * (34 + noise(x / 47, z / 47, 7.7) * 26 + rib * 26 - cut * 12) * Track.smooth((d - from) / 13)
		end
		local fall = math.abs(rise) * 0.746 * d ^ 0.13
		if level[i] > 0 then
			-- Room for houses: a shelf beside the road that eases back into the hillside.
			local u = math.clamp((d - 58) / 150, 0, 1)
			local flat = level[i] * (1 - u * u * (3 - 2 * u))
			local over = h - road + 1.6
			fall = fall * (1 - flat) + math.abs(over) * level[i] * u * (1 - u) * 0.04
			h -= over * flat
			rock = math.max(rock, 0.6) * (1 - flat)
			wild *= 1 - flat
		end
		-- Beds show wherever the slope is too steep for soil.
		local bare = math.clamp(0.5 + noise(x / 90, z / 90, 15.2) * 1.7 + (rib - 0.4) * 0.7, 0, 1) * Track.smooth((fall - 0.3) / 0.5)
		bare = math.max(bare * rock, face * 0.85) * Track.smooth((d - 13) / 16) * (1 - 0.8 * Track.smooth((d - 185) / 40))
		if bare > 0 then
			h += (bedded(bedded(h, x, z, 37), x + 400, z, 13) - h) * bare
		end
		h += (noise(x / 13, z / 13, 1.9) * (1.2 + 3 * rock) + noise(x / 6.3, z / 6.3, 5.7) * 1.6 * rock) * wild * (1 - 0.6 * Track.smooth((d - 185) / 40))
		if up and fan > 0 then
			-- Rubble at the foot of a gully lies at its own angle, whatever is under it.
			local heap = road - 1.6 + (d - 9) * 0.58 * fan
			if face > 0 then
				h = math.max(h, heap * face + h * (1 - face))
			else
				h += fan * 5 * steep * Track.smooth((d - 11) / 16) * (1 - Track.smooth((d - 40) / 30))
			end
			loose = fan * (0.3 + rock * 0.7) * Track.smooth((d - 10) / 6) * (1 - Track.smooth((d - 46) / 26))
		end
		return h, math.max(loose, cut * rock * 1.2 - 0.25)
	end

	local huge = math.huge
	local function ground(x: number, z: number): (number, number, number?, number?)
		local list = cells[math.floor(x / 64) * 65536 + math.floor(z / 64)]
		if not list then
			return -huge, huge
		end
		local best, bestD = nil :: any, huge
		local branch, branchD = nil :: any, huge
		for _, index in list do
			local a = anchors[index]
			local d = (a.x - x) ^ 2 + (a.z - z) ^ 2
			if a.path == course.main then
				if d < bestD then
					best, bestD = a, d
				end
			elseif d < branchD then
				branch, branchD = a, d
			end
		end
		local function probe(a: any): (number, number, number, number, number)
			local path = a.path
			local t = path.T[a.i]
			local along = (x - a.x) * t.X + (z - a.z) * t.Z
			local i = math.clamp(math.floor(a.i + along / 4 + 0.5), path.i0, path.i1)
			local p, r = path.P[i], path.R[i]
			local flat = math.sqrt(r.X * r.X + r.Z * r.Z)
			local lat = ((x - p.X) * r.X + (z - p.Z) * r.Z) / flat
			local on = ((x - p.X) * r.Z - (z - p.Z) * r.X) / flat
			local rest = math.abs(on)
			-- Past either end of a path, distance counts too.
			local edge = math.sqrt(math.max(math.abs(lat) - path.half[i], 0) ^ 2 + math.max(rest - 6, 0) ^ 2)
			if math.abs(lat) <= path.half[i] and rest <= 6 then
				edge = math.abs(lat) - path.half[i]
			end
			local road = p.Y + math.clamp(lat, -path.half[i], path.half[i]) / flat * r.Y
			return edge, lat, road, i, on
		end
		if not best then
			best, branch = branch, nil -- only a shortcut is near enough to matter
		end
		local edge, lat, road, i, on = probe(best)
		local side = if lat >= 0 then 1 else -1
		local d = math.max(edge, 0)
		-- Which side is mountain wanders slowly; galleries force their wall side.
		local s = i * 4
		local lean = math.sin(s / 780 + style.phase) * 0.9 + noise(s / 500, style.phase) * 0.6
		local across, hold = 1, 0
		if wall[i] ~= 0 then
			-- Strong by the road, faint far off: out there one stud of road is many of hillside.
			hold = math.abs(wall[i]) * (1 - 0.85 * Track.smooth((d - 50) / 130))
			if stone and lean * side < 0 and wall[i] * side > 0 then
				across = 1 - 0.55 * Track.smooth(-lean * side * 2.5) -- only a low spur, cut through, on the valley side
			end
		end
		local force = if wall[i] > 0 then 1.6 else -1.6
		local h = 0
		local loose = 0
		local be, bRoad, bi = huge, 0, 0
		if branch then
			local _
			be, _, bRoad, bi = probe(branch)
		end
		-- How far this belongs to the strip along a road, which the road itself was fitted to.
		local strip = if stone then math.max(1 - Track.smooth((d - 8) / 6), 1 - Track.smooth((be - 8) / 18)) else 1
		if strip < 1 then
			-- Between two samples of the road; they fan out or close up away from it in a bend.
			local between = on / math.max(1 - (course.curvature[i] or 0) * lat, 0.2)
			local rise = style.base + style.lean * (lean + (force * across - lean) * hold) * side
			h, loose = slope(x, z, s + math.clamp(between, -2.5, 2.5), d, side, rise, road, i, across)
		end
		if strip > 0 then
			local tilt = style.lean * (lean + (force - lean) * hold) * side
			local plain = rolling(x, z, d, style.base + tilt, road, i)
			if style.sea and (i == 1 or i == course.n) and math.abs(on) > math.max(math.abs(lat), 6) then
				-- Past either end of the road the high side and the low side run into each other.
				local other = rolling(x, z, d, style.base - tilt, road, i)
				plain += (other - plain) * 0.5 * (1 - Track.smooth(math.abs(lat / on)))
			end
			h = if strip == 1 then plain else h + (plain - h) * strip
		end
		local under: number? = nil
		if cover[i] > 0 then
			local lump = noise(x / 34, z / 34, 9.1) * 7 + noise(x / 90, z / 90, 4.4) * 16
			local top = road + cover[i] + lump - math.max(d - 34, 0) * 0.55
			h += (math.max(top, h) - h) * (1 - Track.smooth((d - 90) / 110))
			if edge < 9 then
				under = road
			end
		end
		if drop[i] > 0 then
			h -= drop[i] * (30 + style.drop * Track.smooth((d + 24) / 60))
		end
		if edge < 5 and not under then
			h = math.min(h, road - 4.6 + math.max(edge, 0) * 0.55)
		end
		if branch then
			local path = branch.path
			if be < 26 then
				local gap = path.gap0 and math.abs(bi * 4 - (path.gap0 + path.gap1) / 2) < (path.gap1 - path.gap0) / 2 + 16
				if gap then
					h = math.min(h, bRoad - 46 + math.max(be, 0) * 1.6)
				elseif be < 5 then
					h = math.min(h, bRoad - 4.6 + math.max(be, 0) * 0.55)
					h = math.max(h, bRoad - 12)
				else
					-- Shoulder blends back into the hillside.
					h += (bRoad - 2 - h) * (1 - Track.smooth((be - 5) / 21))
				end
			end
			if edge < 5 and not under then
				h = math.min(h, road - 4.6 + math.max(edge, 0) * 0.55)
			end
			edge = math.min(edge, be)
		end
		if h < floor then
			h = floor + (h - floor) * 0.12
		end
		if style.sea and edge > style.shore then
			-- The coast runs out: over a crest and down a rock face to the sea bed. The lower the
			-- road has come, the lower the face, until it is a slope with a beach at its foot. Buttresses
			-- and gullies move it in and out.
			local out = edge - style.shore
			local foot = floor - 16
			out += (Noise.ridge(x / 130, z / 130, 17.3, 3) - 0.35) * 44 * Track.smooth(out / 60)
			h = foot + (h - foot) * (1 - Track.smooth(out / (reach - style.shore - 20)))
		end
		if style.open and best.path == course.main and i >= course.n - 1 then
			-- The Alpine road ends on a balcony: past it the land drops to the great lake.
			local p, t = course.main.P[course.n], course.main.T[course.n]
			local past = ((x - p.X) * t.X + (z - p.Z) * t.Z) / math.sqrt(t.X * t.X + t.Z * t.Z)
			if past > 12 then
				h = math.min(h, p.Y - 3 - 118 * Track.smooth((past - 12) / 200) + noise(x / 60, z / 60, 2.2) * 6)
			end
		end
		return h, edge, under, loose
	end
	made[course.def.theme] = ground
	return ground, chunks
end

-- Is it white up here? Above this the shoulders of the road are snow, below it earth and grass.
function Land.snowy(course: any, y: number): boolean
	return course.def.theme == "Alpine" and (y - course.bottom) / (course.top - course.bottom) > 0.4
end

-- The top of the sea, on a voxel boundary so its surface is level.
function Land.seaLevel(course: any): number
	return (course.bottom - 24) // 4 * 4
end

Land.Styles = {
	Alpine = {
		reach = 230, phase = 0.4, base = 0.1, lean = 0.85, drop = 85, hills = 26, ridges = 105, open = true,
		-- How much bare rock there is, and how steep the land lies, at distances down the road.
		stone = { { 0, 0.4 }, { 700, 0.35 }, { 1700, 0.6 }, { 2300, 0.35 }, { 3000, 0.45 }, { 3260, 1 }, { 6350, 0.9 }, { 6700, 0.15 }, { 7450, 0.2 }, { 7620, 0.7 }, { 8380, 0.5 }, { 9720, 0.25 } },
		soft = { { 0, 1 }, { 6300, 1 }, { 6700, 0.7 }, { 7450, 0.7 }, { 7700, 1 }, { 9720, 1 } },
	},
	-- Past `shore` the land goes down to the sea; everything stands nearer to the road than that.
	Coastal = { reach = 376, shore = 212, phase = 2.2, base = 0.02, lean = 0.7, drop = 60, hills = 30, ridges = 48, sea = true },
} :: { [string]: any }

-- Layers of rock laid down flat, then bent. Kept tens of studs thick: a cliff climbs
-- several voxels per column, and thinner layers would break up into a checkerboard.
local function strata(x: number, y: number, z: number, thickness: number): boolean
	return (y / thickness + Noise.fbm(x / 170, z / 170, 23.5, 2) * 1.6) % 1 < 0.4
end

-- How much snow lies, 0 to 1. `high` is the height as a share of the course, `dx` and `dz` how
-- the land climbs, `hollow` how many studs it lies below what is round it. It goes first from
-- slopes that face the morning sun and from ribs in the wind, lasts longest in hollows and
-- shade, and never holds on steep rock.
local function lying(x: number, z: number, high: number, dx: number, dz: number, hollow: number): number
	local steep = math.sqrt(dx * dx + dz * dz)
	local sunny = -(dx * 0.94 + dz * 0.34) / math.sqrt(1 + steep * steep)
	local season = high + Noise.fbm(x / 95, z / 95, 1.7, 3) * 0.11 - sunny * 0.15 + math.clamp(hollow * 0.045, -0.05, 0.13) + noise(x / 17, z / 17, 8.3) * 0.05
	return Track.smooth((season - 0.35) / 0.13) * (1 - Track.smooth((steep - 0.85 - math.clamp(hollow * 0.12, -0.2, 0.3)) / 0.5))
end

-- The lie of the land round a point, from its height and those 8 studs to the east, west, south and
-- north of it: how it climbs to the east and the south, and how far below its surroundings it is.
-- Taken any closer, every step of a cliff would count as flat and get a speck of snow of its own.
function Land.tilt(h: number, east: number, west: number, south: number, north: number): (number, number, number)
	return (east - west) / 16, (south - north) / 16, ((east + west + south + north) / 4 - h) * 0.35
end

local function lie(ground: Ground, x: number, z: number, h: number): (number, number, number)
	return Land.tilt(h, (ground(x + 8, z)), (ground(x - 8, z)), (ground(x, z + 8)), (ground(x, z - 8)))
end

-- How much snow lies at a place on a course, 0 to 1. `normalY` is how far up its surface faces,
-- for a thing that stands on the land and has a slope of its own.
function Land.snow(course: any, x: number, y: number, z: number, normalY: number?): number
	local ground = made[course.def.theme]
	if course.def.theme ~= "Alpine" then
		return 0
	end
	local dx, dz, hollow = 0, 0, 0
	if ground then
		local h = (ground(x, z))
		if h > -1e6 then
			dx, dz, hollow = lie(ground, x, z, h)
		end
	end
	if normalY then
		-- The way it faces is the land's, the steepness its own.
		local was, is = math.sqrt(dx * dx + dz * dz), math.sqrt(math.max(1 / math.max(normalY, 0.05) ^ 2 - 1, 0))
		local k = if was > 0.02 then is / was else 0
		dx, dz = dx * k, dz * k
	end
	return lying(x, z, (y - course.bottom) / (course.top - course.bottom), dx, dz, math.clamp(hollow, -3, 3))
end

export type Painter = (x: number, y: number, z: number, slope: number, edge: number, dx: number?, dz: number?, hollow: number?, loose: number?) -> Enum.Material

-- What the land is made of at a point. The lie of the land may be passed in by one who has it
-- (Terrain.fill); otherwise it is worked out here.
function Land.painter(theme: string, top: number, bottom: number): Painter
	if theme == "Alpine" then
		return function(x, y, z, slope, edge, dx, dz, hollow, loose)
			if not dx or not dz or not hollow then
				local ground = made[theme]
				local h, _, _, rubble = ground(x, z)
				dx, dz, hollow = lie(ground, x, z, h)
				loose = rubble
			end
			local high = (y - bottom) / (top - bottom)
			local grain = Noise.fbm(x / 34, z / 34, 11.7, 2)
			if edge < 4 then
				return if high + Noise.fbm(x / 70, z / 70, 1.7, 3) * 0.2 > 0.42 then SNOW else GROUND
			end
			local steep = math.sqrt(dx * dx + dz * dz)
			if steep > 1.02 + grain * 0.35 then
				-- The beds are the ones that stand out as ledges in `bedded`.
				local bed = noise((y + x * 0.12 - z * 0.08 + noise(x / 75, z / 75, 21.7) * 15) // 37 * 0.77 + 0.31, 4.4)
				return if bed > 0.14 then SLATE elseif bed < -0.2 then BASALT else ROCK
			elseif lying(x, z, high, dx, dz, hollow) > 0.5 then
				return SNOW
			elseif (loose or 0) > 0.36 + grain * 0.3 then
				return if noise(x / 9, z / 9, 14.2) > 0.18 then SLATE else GROUND
			elseif steep > 0.7 + grain * 0.3 then
				return if grain > 0.14 or high > 0.5 then ROCK else GRASS -- no green slopes in the snow
			elseif hollow > 1.1 and steep < 0.45 and high < 0.5 then
				return MUD
			end
			-- Turf: lush where it is damp or shaded, pale and dry on the backs and where it faces the sun.
			local sunny = -(dx * 0.94 + dz * 0.34) / math.sqrt(1 + steep * steep)
			local turf = Noise.fbm(x / 120, z / 120, 27.3, 2) + math.clamp(hollow * 0.12, -0.2, 0.25) - high * 0.5 - sunny * 0.55
			return if turf + grain * 0.4 > -0.12 then LEAFY else GRASS
		end
	end
	return function(x, y, z, slope, edge)
		local mix = Noise.fbm(x / 60, z / 60, 5.1, 3) * 24
		if y < bottom + 16 + mix * 0.3 then
			return SAND
		elseif slope > 1 then
			return if strata(x, y, z, 95) then LIMESTONE else SANDSTONE
		elseif edge < 4 then
			return GROUND
		end
		return if mix > 2 then LEAFY else GRASS
	end
end

return Land

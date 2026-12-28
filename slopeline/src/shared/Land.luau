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
local SLATE, LIMESTONE = Enum.Material.Slate, Enum.Material.Limestone
local noise = math.noise

-- Height, distance from the road edge, and where a tunnel runs beneath, the road's own height.
export type Ground = (x: number, z: number) -> (number, number, number?)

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

	local huge = math.huge
	local function ground(x: number, z: number): (number, number)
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
			local rest = math.abs((x - p.X) * -r.Z + (z - p.Z) * r.X) / flat
			-- Past either end of a path, distance counts too.
			local edge = math.sqrt(math.max(math.abs(lat) - path.half[i], 0) ^ 2 + math.max(rest - 6, 0) ^ 2)
			if math.abs(lat) <= path.half[i] and rest <= 6 then
				edge = math.abs(lat) - path.half[i]
			end
			local road = p.Y + math.clamp(lat, -path.half[i], path.half[i]) / flat * r.Y
			return edge, lat, road, i, path.half[i]
		end
		if not best then
			best, branch = branch, nil -- only a shortcut is near enough to matter
		end
		local edge, lat, road, i = probe(best)
		local side = if lat >= 0 then 1 else -1
		local d = math.max(edge, 0)
		-- Which side is mountain wanders slowly; galleries force their wall side.
		local s = i * 4
		local lean = math.sin(s / 780 + style.phase) * 0.9 + noise(s / 500, style.phase) * 0.6
		if wall[i] ~= 0 then
			-- Strong by the road, faint far off: out there one stud of road is many of hillside.
			local hold = math.abs(wall[i]) * (1 - 0.85 * Track.smooth((d - 50) / 130))
			lean += ((if wall[i] > 0 then 1.6 else -1.6) - lean) * hold
		end
		local rise = style.base + style.lean * lean * side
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
			local be, _, bRoad, bi = probe(branch)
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
		return h, edge, under
	end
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
	Alpine = { reach = 230, phase = 0.4, base = 0.1, lean = 0.85, drop = 85, hills = 26, ridges = 105 },
	Coastal = { reach = 230, phase = 2.2, base = 0.02, lean = 0.7, drop = 60, hills = 30, ridges = 48, sea = true },
} :: { [string]: any }

-- Layers of rock laid down flat, then bent. Kept tens of studs thick: a cliff climbs
-- several voxels per column, and thinner layers would break up into a checkerboard.
local function strata(x: number, y: number, z: number, thickness: number): boolean
	return (y / thickness + Noise.fbm(x / 170, z / 170, 23.5, 2) * 1.6) % 1 < 0.4
end

function Land.painter(theme: string, top: number, bottom: number): (number, number, number, number, number) -> Enum.Material
	if theme == "Alpine" then
		return function(x, y, z, slope, edge)
			local mix = Noise.fbm(x / 70, z / 70, 1.7, 3) * 0.2
			local high = (y - bottom) / (top - bottom) + mix
			if slope > 1.15 then
				return if strata(x, y, z, 80) then SLATE else ROCK
			elseif high > 0.42 then
				return SNOW
			elseif edge < 4 then
				return GROUND
			end
			-- Bare earth shows through the meadow in patches.
			return if mix > 0.13 then GROUND elseif high > 0.3 then GRASS else LEAFY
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

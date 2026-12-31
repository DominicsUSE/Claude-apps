--!nonstrict
--!native
--!optimize 2
-- Lays the country beyond the Alpine roadside as real terrain: every place a rider can see
-- within about a thousand studs. It runs after the courses are ready, a little each frame.
-- Heights, lakes and rivers come from Shared/Realm.

local Shared = game:GetService("ReplicatedStorage").Shared
local Land = require(Shared.Land)
local Realm = require(Shared.Realm)

local Highlands = {}

local M = Enum.Material
local AIR, WATER, SAND, MUD, ROCK = M.Air, M.Water, M.Sand, M.Ground, M.Rock
local REACH = 1000 -- studs from the road
local EDGE, JOIN = Realm.EDGE, Realm.JOIN

Highlands.chunks = 0

-- Each stretch of river, listed by the squares it touches.
local function streams(): { [number]: { { number } } }
	local list = {}
	for _, r in Realm.atlas.rivers do
		for k = 1, #r - 7, 4 do
			local x1, z1, y1, w1, x2, z2, y2, w2 = r[k], r[k + 1], r[k + 2], r[k + 3], r[k + 4], r[k + 5], r[k + 6], r[k + 7]
			local out = math.max(w1, w2) * 1.6 + 24
			local s = { x1, z1, y1, w1, x2, z2, y2, w2 }
			for cx = (math.min(x1, x2) - out) // 64, (math.max(x1, x2) + out) // 64 do
				for cz = (math.min(z1, z2) - out) // 64, (math.max(z1, z2) + out) // 64 do
					local key = cx * 65536 + cz
					list[key] = list[key] or {}
					table.insert(list[key], s)
				end
			end
		end
	end
	return list
end

function Highlands.build(course: any, ground: Land.Ground)
	Realm.load()
	local terrain = workspace.Terrain
	local paint = Land.painter("Alpine", course.top, course.bottom)
	local water = streams()

	-- The squares to lay, nearest the road first.
	local best: { [number]: number } = {}
	for i = 1, course.n, 12 do
		local p = course.main.P[i]
		local n = math.ceil(REACH / 64)
		for a = -n, n do
			for b = -n, n do
				local d = math.sqrt(a * a + b * b) * 64
				if d <= REACH then
					local key = (p.X // 64 + a) * 65536 + (p.Z // 64 + b)
					best[key] = math.min(best[key] or math.huge, d)
				end
			end
		end
	end
	local queue = {}
	for key, d in best do
		local cz = (key + 32768) % 65536 - 32768
		local cx = (key - cz) // 65536
		local seen = 0
		for a = 0, 3 do
			for b = 0, 3 do
				local _, s = Realm.wood(cx * 64 + a * 16 + 8, cz * 64 + b * 16 + 8)
				seen = math.max(seen, s)
			end
		end
		if d > 120 and seen > 0.1 then
			table.insert(queue, { cx, cz, d, key })
		end
	end
	table.sort(queue, function(a, b)
		return a[3] < b[3]
	end)

	local started = os.clock()
	-- One column more on every side, to tell how the land lies.
	local hs, es, ws, wet = table.create(324, 0), table.create(324, 0), table.create(324, false), table.create(324, false)
	for _, chunk in queue do
		local ox, oz = chunk[1] * 64, chunk[2] * 64
		local near = water[chunk[4]]
		local low, high, fresh, any = math.huge, -math.huge, true, false
		for a = -1, 16 do
			for b = -1, 16 do
				local x, z = ox + a * 4 + 2, oz + b * 4 + 2
				local k = a * 18 + b + 20
				local g, e = 0, math.huge
				if chunk[3] < EDGE + JOIN + 160 then
					g, e = ground(x, z)
				end
				es[k] = e
				local level: number? = nil
				local bed = false
				local h
				if e < EDGE then
					h = g
					if a >= 0 and a < 16 and b >= 0 and b < 16 then
						fresh = false
					end
				else
					h = Realm.height(x, z)
					local slope = math.max(math.abs(Realm.height(x + 6, z) - h), math.abs(Realm.height(x, z + 6) - h)) / 6
					local lake = Realm.lake(x, z)
					if lake and h < lake + 6 then
						level = lake
					else
						h = Realm.rough(x, z, h, slope)
						for _, s in near or {} do
							local dx, dz = s[5] - s[1], s[6] - s[2]
							local t = math.clamp(((x - s[1]) * dx + (z - s[2]) * dz) / math.max(dx * dx + dz * dz, 0.01), 0, 1)
							local d = math.sqrt((x - s[1] - dx * t) ^ 2 + (z - s[2] - dz * t) ^ 2)
							local w, y = s[4] + (s[8] - s[4]) * t, s[3] + (s[7] - s[3]) * t
							if d < w then
								h = math.min(h, y - 3 - 4 * (1 - (d / w) ^ 2))
								bed = true
								if math.abs(s[7] - s[3]) < 0.6 * math.sqrt(dx * dx + dz * dz) then
									level = math.min(level or math.huge, y)
								end
							elseif d < w + 22 then
								h = math.clamp(h, y + 0.6, math.max(y + 1 + (d - w) * 0.7, y + 0.6))
							end
						end
					end
					if e < EDGE + JOIN then
						local t = (e - EDGE) / JOIN
						h = g + (h - g) * t * t * (3 - 2 * t)
						level = nil
					end
				end
				hs[k], ws[k], wet[k] = h, level or false, bed
				low = math.min(low, h) -- the next square too: a cliff on the border goes down to it
				if e >= EDGE and a >= 0 and a < 16 and b >= 0 and b < 16 then
					any = true
					high = math.max(high, h, level or h)
				end
			end
		end
		if any then
			local y0 = math.floor((low - 16) / 4)
			local ny = math.floor(high / 4) + 2 - y0
			local region = Region3.new(Vector3.new(ox, y0 * 4, oz), Vector3.new(ox + 64, (y0 + ny) * 4, oz + 64))
			local mats: any, occs: any
			if fresh then
				mats, occs = table.create(16), table.create(16)
				for a = 1, 16 do
					mats[a], occs[a] = table.create(ny), table.create(ny)
					for y = 1, ny do
						mats[a][y], occs[a][y] = table.create(16, AIR), table.create(16, 0)
					end
				end
			else -- shares the square with the roadside: leave what is there
				mats, occs = terrain:ReadVoxels(region, 4)
			end
			for a = 0, 15 do
				local mx, ox2 = mats[a + 1], occs[a + 1]
				for b = 0, 15 do
					local k = a * 18 + b + 20
					if es[k] >= EDGE then
						local h, level = hs[k], ws[k]
						local dx, dz = (hs[k + 18] - h) / 4, (hs[k + 1] - h) / 4
						local slope = math.max(math.abs(dx), math.abs(dz))
						local mat = if wet[k] then (if slope > 0.8 then ROCK else MUD) elseif level and h < level + 1.5 then SAND else paint(ox + a * 4, h, oz + b * 4, slope, 99, dx, dz, 0, 0)
						local cells = h / 4 - y0
						-- Solid down past the lowest land beside it, hollow below that.
						local drop = h - math.min(h, hs[k + 18], hs[k - 18], hs[k + 1], hs[k - 1])
						for y = math.max(1, math.floor(cells) - 5 - math.ceil(drop / 4)), math.min(ny, math.ceil(cells)) do
							mx[y][b + 1] = mat
							ox2[y][b + 1] = math.clamp(cells - (y - 1), 0, 1)
						end
						if level then
							local top = level / 4 - y0
							for y = math.max(1, math.ceil(cells) + (if cells % 1 > 0.5 then 1 else 0)), math.min(ny, math.ceil(top)) do
								mx[y][b + 1] = WATER
								ox2[y][b + 1] = math.clamp(top - (y - 1), 0, 1)
							end
						end
					end
				end
			end
			terrain:WriteVoxels(region, 4, mats, occs)
			Highlands.chunks += 1
		end
		if os.clock() - started > 0.012 then
			task.wait()
			started = os.clock()
		end
	end
end

return Highlands

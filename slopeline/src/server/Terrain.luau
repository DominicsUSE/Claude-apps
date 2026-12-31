--!nonstrict
--!native
--!optimize 2
-- Turns a height function (see Shared/Land) into smooth voxel terrain.

local Land = require(game:GetService("ReplicatedStorage").Shared.Land)

local Terrain = {}

local AIR, WATER = Enum.Material.Air, Enum.Material.Water

-- Slate comes green and basalt black. Only the alpine course has them, as darker beds in grey rock.
workspace.Terrain:SetMaterialColor(Enum.Material.Slate, Color3.fromRGB(103, 106, 111))
workspace.Terrain:SetMaterialColor(Enum.Material.Basalt, Color3.fromRGB(92, 95, 100))

-- Pours the sea around a course: tiles of water one or two cells deep, near enough to see waves on.
function Terrain.flood(road: { Vector3 }, level: number)
	local terrain = workspace.Terrain
	local done: { [string]: boolean } = {}
	local TILE = 256
	for i = 1, #road, 24 do
		local cx, cz = road[i].X // TILE, road[i].Z // TILE
		for a = -4, 4 do
			for b = -4, 4 do
				local key = `{cx + a},{cz + b}`
				if a * a + b * b <= 17 and not done[key] then
					done[key] = true
					terrain:FillBlock(CFrame.new((cx + a + 0.5) * TILE, level - 4, (cz + b + 0.5) * TILE), Vector3.new(TILE, 8, TILE), WATER)
				end
			end
		end
		task.wait()
	end
end

-- Fills the chunks listed in `chunks` (keyed cx * 65536 + cz) from a height function.
function Terrain.fill(chunks: { [number]: { number } }, ground: Land.Ground, paint: Land.Painter, limit: number, sea: number?)
	local terrain = workspace.Terrain
	local started = os.clock()
	local count = 0
	-- The cliffs of the coast are hundreds of studs high, and in narrow boxes there is less air to fill.
	local wide = if sea then 4 else 16
	for _, chunk in chunks do
		local ox, oz = chunk[1] * 64, chunk[2] * 64
		if sea and select(2, ground(ox + 32, oz + 32)) > limit + 80 then
			continue -- all of it out at sea
		end
		-- Two columns more on every side, to tell how the land lies.
		local heights, edges, roads, rubble = table.create(400), table.create(400), {}, {}
		for a = -2, 17 do
			for b = -2, 17 do
				local h, e, under, loose = ground(ox + a * 4 + 2, oz + b * 4 + 2)
				local k = a * 20 + b + 43
				heights[k], edges[k], roads[k], rubble[k] = h, e, under, loose or 0
			end
		end
		for first = 0, 15, wide do
			local low, high = math.huge, -math.huge
			for a = first - 1, first + wide do
				for b = -1, 16 do
					local k = a * 20 + b + 43
					if edges[k] < limit then
						low = math.min(low, heights[k]) -- the next box too: a cliff on the border goes down to it
						if a >= first and a < first + wide and b >= 0 and b < 16 then
							high = math.max(high, heights[k])
						end
					end
				end
			end
			if low > high then
				continue
			end
			local y0 = math.floor((low - 14) / 4)
			local ny = math.floor(high / 4) + 2 - y0
			local mats, occs = table.create(wide), table.create(wide)
			for a = first, first + wide - 1 do
				local mx, ox2 = table.create(ny), table.create(ny)
				for y = 1, ny do
					mx[y], ox2[y] = table.create(16, AIR), table.create(16, 0)
				end
				for b = 0, 15 do
					local k = a * 20 + b + 43
					local h, e = heights[k], edges[k]
					-- Land overwrites every cell of its box, so keep the sea in the ones above it.
					if sea then
						for y = math.max(1, if e < limit then math.ceil(h / 4 - y0) else sea // 4 - y0 - 1), math.min(ny, sea // 4 - y0) do
							mx[y][b + 1], ox2[y][b + 1] = WATER, 1
						end
					end
					if e < limit then
						local slope = math.max(math.abs(heights[k + 20] - h), math.abs(heights[k + 1] - h)) / 4
						local east, west, south, north = heights[k + 40], heights[k - 40], heights[k + 2], heights[k - 2]
						local dx, dz, hollow = Land.tilt(h, east, west, south, north)
						local mat = paint(ox + a * 4, h, oz + b * 4, slope, e, dx, dz, hollow, rubble[k])
						local cells = h / 4 - y0
						local road = roads[k]
						-- Hollow far below the lowest land beside it: nobody sees it and it halves the work.
						local drop = h - math.min(h, heights[k + 20], heights[k - 20], heights[k + 1], heights[k - 1])
						for y = math.max(1, math.floor(cells) - 5 - math.ceil(drop / 4)), math.min(ny, math.ceil(cells)) do
							local at = (y0 + y) * 4
							if road and at > road - 5 and at < road + 36 then
								continue -- the bore of a tunnel
							end
							mx[y][b + 1] = mat
							ox2[y][b + 1] = math.clamp(cells - (y - 1), 0, 1)
						end
					end
				end
				mats[a - first + 1], occs[a - first + 1] = mx, ox2
			end
			local from = Vector3.new(ox + first * 4, y0 * 4, oz)
			terrain:WriteVoxels(Region3.new(from, from + Vector3.new(wide * 4, ny * 4, 64)), 4, mats, occs)
		end
		count += 1
		if os.clock() - started > 0.02 then
			task.wait()
			started = os.clock()
		end
	end
	return count
end

return Terrain

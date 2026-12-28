--!nonstrict
--!native
--!optimize 2
-- Turns a height function (see Shared/Land) into smooth voxel terrain.

local Land = require(game:GetService("ReplicatedStorage").Shared.Land)

local Terrain = {}

local AIR, WATER = Enum.Material.Air, Enum.Material.Water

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
function Terrain.fill(chunks: { [number]: { number } }, ground: Land.Ground, paint: (x: number, y: number, z: number, slope: number, edge: number) -> Enum.Material, limit: number, sea: number?)
	local terrain = workspace.Terrain
	local started = os.clock()
	local count = 0
	for _, chunk in chunks do
		local ox, oz = chunk[1] * 64, chunk[2] * 64
		local heights, edges, roads = table.create(289), table.create(289), {}
		local low, high = math.huge, -math.huge
		for a = 0, 16 do
			for b = 0, 16 do
				local h, e, under = ground(ox + a * 4 + 2, oz + b * 4 + 2)
				heights[a * 17 + b + 1], edges[a * 17 + b + 1], roads[a * 17 + b + 1] = h, e, under
				if e < limit then
					low, high = math.min(low, h), math.max(high, h)
				end
			end
		end
		if low <= high then
			local y0 = math.floor((low - 14) / 4)
			local ny = math.floor(high / 4) + 2 - y0
			local mats, occs = table.create(16), table.create(16)
			for a = 0, 15 do
				local mx, ox2 = table.create(ny), table.create(ny)
				for y = 1, ny do
					mx[y], ox2[y] = table.create(16, AIR), table.create(16, 0)
				end
				for b = 0, 15 do
					local k = a * 17 + b + 1
					local h, e = heights[k], edges[k]
					-- Land overwrites every cell of its box, so keep the sea in the ones above it.
					if sea then
						for y = math.max(1, if e < limit then math.ceil(h / 4 - y0) else sea // 4 - y0 - 1), math.min(ny, sea // 4 - y0) do
							mx[y][b + 1], ox2[y][b + 1] = WATER, 1
						end
					end
					if e < limit then
						local slope = math.max(math.abs(heights[k + 17] - h), math.abs(heights[k + 1] - h)) / 4
						local mat = paint(ox + a * 4, h, oz + b * 4, slope, e)
						local cells = h / 4 - y0
					local road = roads[k]
						-- Hollow far below the surface: nobody sees it and it halves the work.
						for y = math.max(1, math.floor(cells) - 5 - math.ceil(slope)), math.min(ny, math.ceil(cells)) do
							local at = (y0 + y) * 4
							if road and at > road - 5 and at < road + 36 then
								continue -- the bore of a tunnel
							end
							mx[y][b + 1] = mat
							ox2[y][b + 1] = math.clamp(cells - (y - 1), 0, 1)
						end
					end
				end
				mats[a + 1], occs[a + 1] = mx, ox2
			end
			local from = Vector3.new(ox, y0 * 4, oz)
			terrain:WriteVoxels(Region3.new(from, from + Vector3.new(64, ny * 4, 64)), 4, mats, occs)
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

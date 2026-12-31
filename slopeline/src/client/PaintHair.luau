--!nonstrict
--!optimize 2
-- The map of hair strands. It is laid along each lock of a sculpted hairstyle: across the map runs
-- a hand's width of strands, down it a length of them. The dye shows through, and strand by strand the
-- map darkens it or adds a little warm light, which works for every colour: on blond the dark strands
-- show, on black the light ones. Where it hides least it is dark, so that colour and alpha averaged
-- apart, as they are from afar, come to nearly the shade that is seen close by.

return function(blocks: any, RECIPES: any)
	-- Hair that coils: springs of every size lying across one another, seen from outside. For curls as
	-- fine as the ones between and under those that are modelled, and for hair too tight to model at all.
	function RECIPES.over_coils(size, rng, pause)
		local floor, cos, sin, sqrt = math.floor, math.cos, math.sin, math.sqrt
		local readf, writef = buffer.readf32, buffer.writef32
		local height = blocks.each(size, pause, function()
			return 0
		end)
		local top = blocks.each(size, pause, function()
			return 0
		end)
		local edge = blocks.each(size, pause, function()
			return 0
		end)
		-- A round cord from one point to the next, over whatever lies lower
		local function cord(x0, y0, z0, x1, y1, z1, w, grain)
			local dx, dy = x1 - x0, y1 - y0
			local len2 = math.max(dx * dx + dy * dy, 1e-6)
			local len = sqrt(len2)
			for y = floor(math.min(y0, y1) - w), floor(math.max(y0, y1) + w) + 1 do
				for x = floor(math.min(x0, x1) - w), floor(math.max(x0, x1) + w) + 1 do
					local t = math.clamp(((x - x0) * dx + (y - y0) * dy) / len2, 0, 1)
					local ex, ey = x - x0 - dx * t, y - y0 - dy * t
					local d = (ex * ex + ey * ey) / (w * w)
					if d < 1 then
						local round = sqrt(1 - d)
						local h = z0 + (z1 - z0) * t + round * w
						local at = ((y % size) * size + x % size) * 4
						if h > readf(top, at) then
							local side = (ex * dy - ey * dx) / (len * w)
							writef(top, at, h)
							writef(edge, at, 1 - round)
							writef(height, at, h + sin(side * 11 + grain) * round * w * 0.12)
						end
					end
				end
			end
		end
		local cell, many = size / 7, 140
		for k = 1, many do
			-- Of a few places the emptiest one
			local x, y, least = 0, 0, math.huge
			for _ = 1, 8 do
				local qx, qy, sum = rng:NextNumber(0, size), rng:NextNumber(0, size), 0
				for j = -1, 1 do
					for i = -1, 1 do
						sum += readf(top, (floor(qy + cell * 0.12 * j) % size * size + floor(qx + cell * 0.12 * i) % size) * 4)
					end
				end
				if sum < least then
					x, y, least = qx, qy, sum
				end
			end
			local r = cell * rng:NextNumber(0.28, 0.5) -- how wide the spring is
			local along, turns = rng:NextNumber(0, 6.28), rng:NextNumber(1.3, 2.6)
			local ax, ay = cos(along), sin(along)
			local pitch, bend, from = r * rng:NextNumber(0.6, 1), rng:NextNumber(-0.25, 0.25), rng:NextNumber(0, 6.28)
			local low, w = cell * (0.35 + 0.5 * k / many), r * rng:NextNumber(0.26, 0.36)
			local px, py, pz
			local steps = floor(turns * 13)
			for i = 0, steps do
				local u = i / steps
				local a = u * turns * 6.283 + from
				local thin = math.min(1, 0.35 + u * 4, 0.15 + (1 - u) * 3)
				local s, c = (u - 0.5) * turns * pitch, cos(a) * r * (0.45 + 0.55 * thin)
				c += bend * s * s / r
				s += sin(a) * r * 0.4
				local qx, qy, qz = x + ax * s - ay * c, y + ay * s + ax * c, low + sin(a) * r * 0.7
				if px then
					cord(px, py, pz, qx, qy, qz, w * thin, k)
				end
				px, py, pz = qx, qy, qz
			end
			if k % 4 == 0 then
				pause()
			end
		end
		local full = cell * 1.25
		local color = blocks.each(size, pause, function(at)
			local deep = math.clamp(1 - readf(top, at) / full, 0, 1)
			return blocks.pack(0.1, 0.06, 0.04, 0.02 + deep ^ 1.4 * 0.75 + readf(edge, at) * 0.3)
		end)
		local rough = blocks.each(size, pause, function(at)
			return blocks.grey(0.9 - 0.16 * math.clamp(readf(top, at) / full, 0, 1))
		end)
		return { ColorMap = color, NormalMap = blocks.normals(height, size, 0.75, pause), RoughnessMap = rough }
	end
	function RECIPES.over_strands(size, rng, pause)
		local floor, readf, writef = math.floor, buffer.readf32, buffer.writef32
		local k = size / 256 -- all widths below are for a map of 256
		-- Where strands draw together and part again, and which of them are lighter as a group
		local sway = blocks.noise(size, 3, 2, 2, rng, pause)
		local group = blocks.noise(size, 7, 3, 1, rng, pause)
		local shade = blocks.each(size, pause, function() -- from -1, dark, to 1, light
			return 0
		end)
		local height = blocks.each(size, pause, function()
			return 0
		end)
		for at = 0, size * size * 4 - 4, 4 do
			writef(shade, at, -0.5)
		end
		-- One strand laid over what is there: round, darker at its sides, thin at both ends
		local function strand(x0: number, y0: number, long: number, wide: number, tone: number, high: number)
			local lean = rng:NextNumber(-0.05, 0.05)
			for j = 0, long do
				local v = j / long
				local thin = math.min(1, v * 5, (1 - v) * 5)
				local y = (y0 + j) % size
				local x = x0 + readf(sway, (y * size + x0 % size) * 4) * 34 * k + (j - long / 2) * lean
				local half = math.max(wide * (0.35 + 0.65 * thin) / 2, 0.6)
				for i = floor(x - half), floor(x + half) + 1 do
					local d = (i - x) / half
					if d > -1 and d < 1 then
						local round = 1 - d * d
						local cover = math.min(round * 2, 1) * math.min(thin * 1.6, 1)
						local at = (y * size + i % size) * 4
						local old, h = readf(shade, at), readf(height, at)
						writef(shade, at, old + (tone - (1 - round) * 0.5 - old) * cover)
						writef(height, at, h + ((high + round) * wide / k * 0.1 - h) * cover)
					end
				end
			end
		end
		local many = 420
		for n = 1, many do
			local u = n / many
			local x0, y0 = rng:NextInteger(0, size - 1), rng:NextInteger(0, size - 1)
			local wide = (12 - 9.4 * u ^ 0.6) * k * rng:NextNumber(0.75, 1.3)
			local tone = readf(group, (y0 * size + x0) * 4) * 0.9 + rng:NextNumber(-0.8, 0.9)
			strand(x0, y0, floor(size * rng:NextNumber(0.3, 0.9)), wide, math.clamp(tone, -1, 1), u * 2)
			if n % 8 == 0 then
				pause()
			end
		end
		-- Dark ones take away from the dye, light ones add a little warm light to it, which shows on dark hair
		local color = blocks.each(size, pause, function(at)
			local s = readf(shade, at)
			if s > 0 then
				local w = math.min(s * 2.5, 1)
				return blocks.pack(0.06 + 0.62 * w, 0.045 + 0.455 * w, 0.04 + 0.3 * w, s * 0.17)
			end
			return blocks.pack(0.06, 0.045, 0.04, -s * 0.6)
		end)
		local rough = blocks.each(size, pause, function(at)
			return blocks.grey(0.68 - readf(shade, at) * 0.12)
		end)
		return { ColorMap = color, NormalMap = blocks.normals(height, size, 1.6, pause), RoughnessMap = rough }
	end

	-- Clipped hair is seen end on: specks, short along the way it grows, with the scalp light between them.
	-- Down the map its first quarter goes from bare skin to full: that lies along the hairline.
	function RECIPES.over_stubble(size, rng, pause)
		local hair = blocks.noise(size, 230, 150, 1, rng, pause)
		local fine = blocks.noise(size, 340, 250, 1, rng, pause)
		local patch = blocks.noise(size, 26, 22, 2, rng, pause)
		local height = blocks.each(size, pause, function()
			return 0
		end)
		local readf, writef, smooth = buffer.readf32, buffer.writef32, blocks.smooth
		local color = blocks.each(size, pause, function(at, _, y)
			local v = y / size
			local bare = 1 - smooth(0.01, 0.2, v) * smooth(1, 0.97, v)
			local h = readf(hair, at) + readf(fine, at) * 0.6 + readf(patch, at) * 0.25 - bare * 0.55
			writef(height, at, h * (1 - bare))
			return blocks.pack(0.1, 0.06, 0.045, smooth(-0.25, 0.45, h) * 0.34)
		end)
		local rough = blocks.each(size, pause, function()
			return blocks.grey(0.96)
		end)
		return { ColorMap = color, NormalMap = blocks.normals(height, size, 0.7, pause), RoughnessMap = rough }
	end
end

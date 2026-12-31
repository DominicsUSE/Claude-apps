--!nonstrict
--!optimize 2
-- Maps for things that grow: needles, leaves, bark, blades.
-- Each recipe takes a size and returns ColorMap, NormalMap and RoughnessMap pixels, tiling, like
-- those in `Paint`. A name that starts with "over_" is laid over the part's own colour by its alpha.

return function(blocks: any, RECIPES: any)
	local noise, stroke, normals, each, smooth, pack, grey = blocks.noise, blocks.stroke, blocks.normals, blocks.each, blocks.smooth, blocks.pack, blocks.grey
	local cos, sin, sqrt, floor, max, min = math.cos, math.sin, math.sqrt, math.floor, math.max, math.min
	local readf = buffer.readf32

	-- A twig from (x, y): it sets off at angle `a`, ends at angle `b`, and carries needles on both
	-- sides. How strongly a needle is drawn is also how light it will be.
	local function twig(ink: buffer, s: number, x: number, y: number, a: number, b: number, long: number, needle: number, light: number, rng: Random)
		local STEP = s * 0.0088
		local n = max(floor(long / STEP), 2)
		for k = 0, n do
			local t = k / n
			local way = a + (b - a) * t
			local grown = light * (0.72 + 0.28 * t) -- last year's shoots are the palest
			for side = -1, 1, 2 do
				local c = way + side * rng:NextNumber(0.5, 1)
				local l = needle * rng:NextNumber(0.75, 1.15) * (1 - t * 0.4)
				stroke(ink, s, x, y, x + cos(c) * l, y + sin(c) * l, s / 460, s / 900, grown * rng:NextNumber(0.72, 1))
			end
			x += cos(way) * STEP
			y += sin(way) * STEP
		end
	end

	-- One half of a spruce bough, seen from the side: the bough runs along the top from left to
	-- right and its twigs hang from it like a fringe. Two different ones, one above the other.
	local function curtain(s: number, rng: Random, pause: () -> ()): buffer
		local ink = buffer.create(s * s * 4)
		for row = 0, 1 do
			local top, tall = s * (row * 0.5 + 0.035), s * 0.43
			for layer = 0, 1 do -- the ones behind first, darker
				for k = 0, 15 do
					local t = (k + rng:NextNumber(0.2, 0.8)) / 16
					local x, y = s * (0.02 + t * 0.9), top + s * 0.006 * rng:NextNumber()
					local long = tall * (0.24 + 0.76 * sin(math.pi * min(t * 0.92 + 0.24, 1)) ^ 0.8) * rng:NextNumber(0.62, 1)
					long = min(long, (s * 0.96 - x) * 1.5 + s * 0.02)
					local a, b = rng:NextNumber(0.55, 0.95) - t * 0.35, rng:NextNumber(1.25, 1.6) - t * 0.75
					local c = a + (b - a) * 0.4
					stroke(ink, s, x, y, x + cos(c) * long * 0.7, y + sin(c) * long * 0.7, s * 0.016, s * 0.003, 0.42) -- shade between the needles
					local light = if layer == 0 then rng:NextNumber(0.52, 0.66) else rng:NextNumber(0.74, 1)
					twig(ink, s, x, y, a, b, long, s * 0.024, light, rng)
					-- Side shoots, longest near the bough
					local px, py = x, y
					for j = 1, 5 do
						local u = j / 6
						local way = a + (b - a) * u
						px += cos(way) * long / 6
						py += sin(way) * long / 6
						local side = if j % 2 == 0 then 1 else -1
						twig(ink, s, px, py, way + side * 0.7, way + side * 0.35, long * 0.36 * (1 - u * 0.5), s * 0.02, light * 0.94, rng)
					end
					pause()
				end
			end
			twig(ink, s, s * 0.01, top, 0.03, 0.06, s * 0.93, s * 0.028, 0.95, rng)
		end
		return ink
	end

	-- Whole crowns seen from the side, two next to each other, for trees too far off to count their
	-- boughs. `reach(u)` is how wide the crown is, 0 at its top to 1 at its foot.
	local function crowns(s: number, rng: Random, pause: () -> (), reach: (u: number, k: number) -> number, droop: number, dense: number): buffer
		local ink = buffer.create(s * s * 4)
		for k = 0, 1 do
			local mid, top, tall, foot = s * (k * 0.5 + 0.25), s * 0.04, s * 0.86, s * 0.925
			stroke(ink, s, mid, top, mid, top + tall * 0.9, s * 0.002, s * 0.01, 0.36)
			-- A bough: `out` sideways, lifting again at its end, with twigs hanging from it
			local function limb(x0: number, y0: number, out: number, fall: number, hang: number, light: number)
				local px, py = x0, y0
				for q = 1, 6 do
					local u = q / 6
					local x, y = x0 + out * u, y0 + fall * sin(u * 2.2) / 0.81
					if y > foot then
						return
					end
					stroke(ink, s, px, py, x, y, s * 0.005 * (1.2 - u * 0.6), s * 0.005 * (1.1 - u * 0.6), light)
					for _ = 1, 4 do
						local hx, hy = px + (x - px) * rng:NextNumber(), py + (y - py) * rng:NextNumber()
						local long = min(hang * rng:NextNumber(0.5, 1.4) * (1.2 - u * 0.7), foot + s * 0.01 - hy)
						stroke(ink, s, hx, hy, hx + rng:NextNumber(-0.1, 0.35) * long * math.sign(out), hy + long, s * 0.0048, s * 0.0014, light * rng:NextNumber(0.5, 0.8))
					end
					px, py = x, y
				end
			end
			local y, turn = 0, 0
			while y < 1 do
				local gap = (0.02 + 0.026 * y) / dense
				local wide = reach(y, k) * s * 0.235
				for side = -1, 1, 2 do
					local out = side * wide * rng:NextNumber(0.72, 1.06) * (if rng:NextNumber() < 0.14 then 0.5 else 1)
					local y0 = top + (y + rng:NextNumber(-0.4, 0.4) * gap) * tall
					limb(mid, y0, out, wide * droop * (0.3 + y), gap * tall * 0.7 + wide * 0.13, rng:NextNumber(0.66, 0.92))
				end
				-- Those that come toward us are short and overlap like shingles.
				for _ = 1, if y < 0.08 then 1 else 6 do
					local x = rng:NextNumber(-0.62, 0.62)
					local y0 = top + (y + rng:NextNumber(-0.5, 0.5) * gap) * tall + s * 0.01
					limb(mid + x * wide, y0, (x + rng:NextNumber(-0.3, 0.3)) * wide * 0.5, wide * 0.2, gap * tall * 1.1, rng:NextNumber(0.6, 1) * (1 - math.abs(x) * 0.3))
				end
				y += gap
				if turn % 3 == 0 then
					pause()
				end
				turn += 1
			end
		end
		return ink
	end

	-- The last rows of every map are bark, so that a far tree can be one piece with its trunk.
	local function bark(m: number, light: number): number
		return pack((0.36 + m * 0.1) * light, (0.33 + m * 0.1) * light, (0.3 + m * 0.1) * light, 1)
	end

	local function needled(size: number, ink: buffer, mottle: buffer, pause: () -> (), tone: (v: number, m: number, x: number, y: number) -> (number, number, number), light: number?): { [string]: buffer }
		return {
			ColorMap = each(size, pause, function(at, x, y)
				local v = readf(ink, at)
				if y > size * 0.976 then
					return bark(readf(mottle, at), light or 1)
				end
				local r, g, b = tone(v, readf(mottle, at), x / size, y / size)
				return pack(r, g, b, smooth(0.1, 0.34, math.abs(v)))
			end),
			NormalMap = normals(ink, size, 1.3, pause),
			RoughnessMap = each(size, pause, function(at)
				return grey(0.82 + readf(mottle, at) * 0.2)
			end),
		}
	end

	local function spruce(v: number, m: number): (number, number, number)
		local k = max(v - 0.35, 0) / 0.65 + m * 0.25
		return 0.155 + 0.235 * k, 0.215 + 0.27 * k, 0.165 + 0.165 * k
	end

	function RECIPES.spruce(size, rng, pause)
		return needled(size, curtain(size, rng, pause), noise(size, 9, 9, 3, rng, pause), pause, spruce)
	end

	-- The same with rime on it: thick along the bough, thinning toward the ends of the twigs.
	function RECIPES.spruce_snow(size, rng, pause)
		return needled(size, curtain(size, rng, pause), noise(size, 11, 11, 4, rng, pause), pause, function(v, m, _, y)
			local down = (y * 2) % 1
			local r, g, b = spruce(v, m)
			local snow = smooth(0.1, 0.5, 0.62 - down * 0.85 + m * 0.9 + (v - 0.6) * 0.5) * 0.92
			return r + (0.86 - r) * snow, g + (0.89 - g) * snow, b + (0.93 - b) * snow
		end)
	end

	-- Far trees have no relief to see.
	local function distant(size: number, ink: buffer, mottle: buffer, pause: () -> (), tone: (v: number, m: number, x: number, y: number) -> (number, number, number)): { [string]: buffer }
		return {
			ColorMap = each(size, pause, function(at, x, y)
				local v, m = readf(ink, at), readf(mottle, at)
				if y > size * 0.976 then
					return bark(m, 1)
				end
				local r, g, b = tone(v, m, x / size, y / size)
				return pack(r, g, b, smooth(0.08, 0.3, v))
			end),
			RoughnessMap = each(size, pause, function()
				return grey(0.9)
			end),
		}
	end

	-- Larch: thin hanging twigs beaded with tufts of soft new needles, and sky between them.
	local function beads(s: number, rng: Random, pause: () -> ()): (buffer, buffer)
		local ink, wood = buffer.create(s * s * 4), buffer.create(s * s * 4)
		local function string_(x: number, y: number, a: number, b: number, long: number)
			local STEP = s * 0.021
			local n = max(floor(long / STEP), 2)
			for k = 1, n do
				local way = a + (b - a) * k / n
				local nx, ny = x + cos(way) * STEP, y + sin(way) * STEP
				stroke(wood, s, x, y, nx, ny, s * 0.0024, s * 0.002, 0.8)
				x, y = nx + rng:NextNumber(-0.3, 0.3) * STEP, ny
				local light = rng:NextNumber(0.62, 1)
				for q = 0, 6 do
					local c = q * 0.9 + rng:NextNumber(-0.4, 0.4)
					local l = s * rng:NextNumber(0.011, 0.02)
					stroke(ink, s, x, y, x + cos(c) * l, y + sin(c) * l, s * 0.0034, s * 0.0016, light * rng:NextNumber(0.8, 1))
				end
			end
		end
		for row = 0, 1 do
			local top, tall = s * (row * 0.5 + 0.04), s * 0.42
			stroke(wood, s, s * 0.01, top, s * 0.9, top + s * 0.02, s * 0.009, s * 0.003, 0.9)
			string_(s * 0.3, top + s * 0.005, 0, 0.1, s * 0.62)
			for k = 0, 33 do
				local t = (k + rng:NextNumber()) / 34
				local x = s * (0.03 + t * 0.88)
				local long = tall * (0.3 + 0.7 * sin(math.pi * min(t + 0.2, 1))) * rng:NextNumber(0.35, 1)
				string_(x, top + s * 0.01, rng:NextNumber(0.7, 1.2) - t * 0.5, rng:NextNumber(1.3, 1.7) - t * 0.6, min(long, (s * 0.96 - x) * 1.5 + s * 0.03))
				pause()
			end
		end
		return ink, wood
	end

	local function larch(v: number, m: number): (number, number, number)
		local k = max(v - 0.35, 0) / 0.65 + m * 0.3
		return 0.49 + 0.3 * k, 0.56 + 0.3 * k, 0.3 + 0.19 * k
	end

	-- Where a twig shows between the green.
	local function wooded(ink: buffer, wood: buffer, size: number, pause: () -> (), tone: (v: number, m: number) -> (number, number, number)): ((v: number, m: number, x: number, y: number) -> (number, number, number))
		for at = 0, size * size * 4 - 4, 4 do -- a twig counts as cover too, marked by going below zero
			local w = readf(wood, at)
			if w > 0.15 and readf(ink, at) < 0.3 then
				buffer.writef32(ink, at, -w)
			end
			if at % 65536 == 0 then
				pause()
			end
		end
		return function(v, m, _, _)
			if v < 0 then
				return 0.33 + m * 0.1, 0.27 + m * 0.08, 0.22 + m * 0.07
			end
			return tone(v, m)
		end
	end

	function RECIPES.larch(size, rng, pause)
		local ink, wood = beads(size, rng, pause)
		local tone = wooded(ink, wood, size, pause, larch)
		return needled(size, ink, noise(size, 8, 8, 3, rng, pause), pause, tone)
	end

	function RECIPES.larch_far(size, rng, pause)
		return distant(size, crowns(size, rng, pause, function(u, k)
			return min(u ^ 0.7, 1.25 - u * 0.5) * (0.8 + 0.2 * sin(u * 23 + k * 2))
		end, 0.25, 0.62), noise(size, 9, 9, 3, rng, pause), pause, function(v, m)
			return larch(v * 0.95, m)
		end)
	end

	-- A cushion of pine shoots from above: many short brushes, the outer ones leaning outward.
	function RECIPES.tuft(size, rng, pause)
		local ink = buffer.create(size * size * 4)
		local s = size
		for layer = 0, 2 do
			local count = if layer == 0 then 58 elseif layer == 1 then 48 else 30
			for k = 1, count do
				local a = k * 2.39996 + rng:NextNumber(-0.3, 0.3) + layer
				local d = sqrt((k - 0.5) / count) * s * (0.37 - layer * 0.03) * (0.84 + 0.16 * sin(a * 3 + 2) * sin(a * 5))
				local x, y = s * 0.5 + cos(a) * d, s * 0.5 + sin(a) * d
				local way = a + rng:NextNumber(-0.7, 0.7)
				local long = s * rng:NextNumber(0.055, 0.09) * (0.6 + d / s)
				local light = 0.44 + layer * 0.2 + rng:NextNumber(0, 0.14)
				stroke(ink, s, x, y, x + cos(way) * long, y + sin(way) * long, s * 0.021, s * 0.007, light * 0.72)
				for j = 0, 13 do
					local t = j / 13
					local px, py = x + cos(way) * long * t, y + sin(way) * long * t
					for side = -1, 1, 2 do
						local c = way + side * rng:NextNumber(0.3, 1.25) * (1 - t * 0.55)
						local l = s * 0.042 * rng:NextNumber(0.7, 1.1)
						stroke(ink, s, px, py, px + cos(c) * l, py + sin(c) * l, s / 330, s / 800, light * rng:NextNumber(0.72, 1.05))
					end
				end
				if k % 6 == 0 then
					pause()
				end
			end
		end
		return needled(size, ink, noise(size, 7, 7, 3, rng, pause), pause, function(v, m)
			local k = max(v - 0.35, 0) / 0.65 + m * 0.25
			return 0.17 + 0.25 * k, 0.23 + 0.27 * k, 0.175 + 0.18 * k
		end)
	end

	-- A spray of young leaves. Every broadleaf wears it, tinted by the tones of its mesh.
	function RECIPES.leaves(size, rng, pause)
		local ink, wood = buffer.create(size * size * 4), buffer.create(size * size * 4)
		local s = size
		for k = 1, 7 do
			local a = k / 7 * 6.283 + rng:NextNumber(-0.3, 0.3)
			local x, y = s * 0.5, s * 0.5
			for q = 1, 4 do
				a += rng:NextNumber(-0.35, 0.35)
				local nx, ny = x + cos(a) * s * 0.085, y + sin(a) * s * 0.085
				stroke(wood, s, x, y, nx, ny, s * 0.005 * (1.3 - q * 0.2), s * 0.004 * (1.2 - q * 0.2), 0.8)
				x, y = nx, ny
			end
		end
		for k = 1, 560 do
			local a, d = rng:NextNumber(0, 6.283), sqrt(rng:NextNumber()) * s * 0.42
			d *= 0.8 + 0.2 * sin(a * 5 + 1) * sin(a * 3) -- a ragged outline
			local x, y = s * 0.5 + cos(a) * d, s * 0.5 + sin(a) * d
			local b, l = a + rng:NextNumber(-1.1, 1.1), s * rng:NextNumber(0.034, 0.056)
			local mx, my = x + cos(b) * l * 0.45, y + sin(b) * l * 0.45
			local v = 0.36 + 0.64 * k / 560 * rng:NextNumber(0.6, 1) -- the last ones lie on top and catch the light
			stroke(ink, s, x, y, mx, my, s / 500, s / 66, v)
			stroke(ink, s, mx, my, x + cos(b) * l, y + sin(b) * l, s / 66, s / 700, v)
			if k % 12 == 0 then
				pause()
			end
		end
		local tone = wooded(ink, wood, size, pause, function(v, m)
			local k = 0.42 + v * 0.5 + m * 0.2
			return 0.86 * k, 0.9 * k, 0.66 * k
		end)
		return needled(size, ink, noise(size, 10, 10, 3, rng, pause), pause, tone, 1.8)
	end

	local function spire(u: number, k: number): number
		return if k == 0 then min(u ^ 0.72 * 1.02, 1.5 - u * 0.75) else min(u ^ 0.85, 1.3 - u * 0.42) * (0.86 + 0.14 * sin(u * 17))
	end

	function RECIPES.spruce_far(size, rng, pause)
		return distant(size, crowns(size, rng, pause, spire, 0.42, 1), noise(size, 9, 9, 3, rng, pause), pause, function(v, m)
			return spruce(v * 0.9, m)
		end)
	end

	function RECIPES.spruce_far_snow(size, rng, pause)
		return distant(size, crowns(size, rng, pause, spire, 0.5, 1), noise(size, 9, 18, 4, rng, pause), pause, function(v, m)
			local r, g, b = spruce(v * 0.9, m)
			local snow = smooth(0.46, 0.78, v + m * 0.5) * 0.92
			return r + (0.88 - r) * snow, g + (0.91 - g) * snow, b + (0.95 - b) * snow
		end)
	end
end

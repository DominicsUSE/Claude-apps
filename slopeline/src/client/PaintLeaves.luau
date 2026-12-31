--!nonstrict
--!optimize 2
-- Maps for things that grow: needles, leaves, twigs, bark.
-- Each recipe takes a size and returns ColorMap, NormalMap and RoughnessMap pixels, like those in
-- `Paint`. A tree has one map for all its levels of detail, so near and far it is the same green.
-- From the top down: two rows of a bough's fringe (or one round spray and a hanging strand), four
-- whole crowns seen from the side, and a strip of bark and snow. art/alps/trees.py cuts its cards from them.

return function(blocks: any, RECIPES: any)
	local noise, stroke, normals, each, smooth, pack, grey = blocks.noise, blocks.stroke, blocks.normals, blocks.each, blocks.smooth, blocks.pack, blocks.grey
	local cos, sin, sqrt, floor, max, min, abs, pi = math.cos, math.sin, math.sqrt, math.floor, math.max, math.min, math.abs, math.pi
	local readf, writef = buffer.readf32, buffer.writef32

	local ROW, CROWNS, FOOT = 0.3, 0.615, 0.968 -- shares of the map: how tall a row is, where the crowns begin and end

	-- What is drawn: how light, how solid, and how near the upper side of its bough, where snow lies.
	type Art = { s: number, ink: buffer, cover: buffer, top: buffer }

	local function art(s: number): Art
		return { s = s, ink = buffer.create(s * s * 4), cover = buffer.create(s * s * 4), top = buffer.create(s * s * 4) }
	end

	---------------------------------------------------------------- close by

	-- A twig from (x, y): it sets off at angle `a`, ends at angle `b`, and carries needles on both
	-- sides. How strongly a needle is drawn is also how light it will be.
	local function twig(ink: buffer, s: number, x: number, y: number, a: number, b: number, long: number, needle: number, light: number, rng: Random, thick: number?)
		local STEP = s * 0.0088
		local n = max(floor(long / STEP), 2)
		local w = thick or 1
		for k = 0, n do
			local t = k / n
			local way = a + (b - a) * t
			local grown = light * (0.72 + 0.28 * t) -- last year's shoots are the palest
			for side = -1, 1, 2 do
				local c = way + side * rng:NextNumber(0.5, 1)
				local l = needle * rng:NextNumber(0.75, 1.15) * (1 - t * 0.4)
				stroke(ink, s, x, y, x + cos(c) * l, y + sin(c) * l, s / 460 * w, s / 900 * w, grown * rng:NextNumber(0.72, 1))
			end
			x += cos(way) * STEP
			y += sin(way) * STEP
		end
	end

	-- One half of a spruce bough, seen from the side: the bough runs along the top from left to
	-- right and its twigs hang from it like a fringe. Two different ones, one above the other.
	local function curtain(ink: buffer, s: number, rng: Random, pause: () -> ())
		for row = 0, 1 do
			local top, tall = s * (row * ROW + 0.02), s * 0.262
			for layer = 0, 1 do -- the ones behind first, darker
				for k = 0, 19 do
					local t = (k + rng:NextNumber(0.2, 0.8)) / 20
					local x, y = s * (0.02 + t * 0.9), top + s * 0.006 * rng:NextNumber()
					local long = tall * (0.24 + 0.76 * sin(pi * min(t * 0.92 + 0.24, 1)) ^ 0.8) * rng:NextNumber(0.6, 1)
					long = min(long, (s * 0.96 - x) * 1.5 + s * 0.02)
					local a, b = rng:NextNumber(0.5, 0.9) - t * 0.35, rng:NextNumber(1.2, 1.55) - t * 0.75
					local c = a + (b - a) * 0.4
					stroke(ink, s, x + cos(c) * long * 0.12, y + sin(c) * long * 0.12, x + cos(c) * long * 0.7, y + sin(c) * long * 0.7, s * 0.011, s * 0.003, 0.42) -- shade between the needles
					local light = if layer == 0 then rng:NextNumber(0.52, 0.66) else rng:NextNumber(0.74, 1)
					twig(ink, s, x, y, a, b, long, s * 0.02, light, rng)
					-- Side shoots, longest near the bough
					local px, py = x, y
					for j = 1, 4 do
						local u = j / 5
						local way = a + (b - a) * u
						px += cos(way) * long / 5
						py += sin(way) * long / 5
						local side = if j % 2 == 0 then 1 else -1
						twig(ink, s, px, py, way + side * 0.7, way + side * 0.35, long * 0.36 * (1 - u * 0.5), s * 0.016, light * 0.94, rng)
					end
				end
				pause()
			end
			twig(ink, s, s * 0.01, top, 0.03, 0.06, s * 0.93, s * 0.024, 0.95, rng)
		end
	end

	-- Larch: thin hanging twigs beaded with tufts of soft needles, and sky between them. In winter
	-- the same twigs are bare but for their knots.
	local function beads(ink: buffer, wood: buffer, s: number, rng: Random, pause: () -> (), bare: boolean)
		local function string_(x: number, y: number, a: number, b: number, long: number)
			local STEP = s * 0.017
			local n = max(floor(long / STEP), 2)
			for k = 1, n do
				local way = a + (b - a) * k / n
				local nx, ny = x + cos(way) * STEP, y + sin(way) * STEP
				stroke(wood, s, x, y, nx, ny, s * 0.0021, s * 0.0016, rng:NextNumber(0.6, 1))
				x, y = nx + rng:NextNumber(-0.3, 0.3) * STEP, ny
				if bare then
					local c = way + (if k % 2 == 0 then 1 else -1) * rng:NextNumber(0.6, 1.1)
					local l = s * rng:NextNumber(0.012, 0.034)
					stroke(wood, s, x, y, x + cos(c) * l, y + sin(c) * l, s * 0.0017, s * 0.001, rng:NextNumber(0.6, 1))
				else
					local light = rng:NextNumber(0.62, 1)
					for q = 0, 6 do
						local c = q * 0.9 + rng:NextNumber(-0.4, 0.4)
						local l = s * rng:NextNumber(0.009, 0.0165)
						stroke(ink, s, x, y, x + cos(c) * l, y + sin(c) * l, s * 0.0031, s * 0.0015, light * rng:NextNumber(0.8, 1))
					end
				end
			end
		end
		for row = 0, 1 do
			local top, tall = s * (row * ROW + 0.018), s * 0.26
			stroke(wood, s, s * 0.01, top, s * 0.9, top + s * 0.012, s * 0.008, s * 0.003, 0.9)
			string_(s * 0.3, top + s * 0.005, 0, 0.1, s * 0.62)
			local count = if bare then 27 else 44
			for k = 0, count - 1 do
				local t = (k + rng:NextNumber()) / count
				local x = s * (0.03 + t * 0.88)
				local long = tall * (0.3 + 0.7 * sin(pi * min(t + 0.2, 1))) * rng:NextNumber(0.35, 1)
				string_(x, top + s * 0.008, rng:NextNumber(0.7, 1.2) - t * 0.5, rng:NextNumber(1.3, 1.7) - t * 0.6, min(long, (s * 0.96 - x) * 1.5 + s * 0.03))
				if k % 6 == 0 then
					pause()
				end
			end
		end
	end

	-- Stone pine: the shoots stand up from the bough like brushes, thick with long needles.
	local function brushes(ink: buffer, s: number, rng: Random, pause: () -> ())
		for row = 0, 1 do
			local top, tall = s * (row * ROW + 0.012), s * 0.268
			for layer = 0, 2 do
				local n = 19 - layer * 2
				for k = 0, n - 1 do
					local t = (k + rng:NextNumber(0.1, 0.9)) / n
					local x, y = s * (0.01 + t * 0.9), top + tall * layer * 0.1 * rng:NextNumber()
					local long = tall * (0.5 + 0.5 * sin(pi * min(t * 0.8 + 0.25, 1))) * (0.55 + layer * 0.16) * rng:NextNumber(0.75, 1.1)
					local a = rng:NextNumber(0.75, 1.5) - t * 0.35
					local light = 0.46 + layer * 0.17 + rng:NextNumber(0, 0.16)
					stroke(ink, s, x, y, x + cos(a) * long * 0.8, y + sin(a) * long * 0.8, s * 0.004, s * 0.006, light * 0.6)
					for j = 0, 15 do -- needles in bundles, most of them toward the end of the shoot
						local u = (j / 15) ^ 0.75
						local px, py = x + cos(a) * long * u * 0.86, y + sin(a) * long * u * 0.86
						for side = -1, 1, 2 do
							for _ = 1, 2 do
								local c = a + side * rng:NextNumber(0.1, 1.05) * (1.1 - u * 0.4)
								local l = s * 0.034 * rng:NextNumber(0.7, 1.15)
								stroke(ink, s, px, py, px + cos(c) * l, py + sin(c) * l, s / 360, s / 900, light * rng:NextNumber(0.74, 1.1) * (0.8 + 0.2 * u))
							end
						end
					end
					if k % 4 == 0 then
						pause()
					end
				end
			end
		end
	end

	-- For the broadleaves: four sprays of young leaves, each seen from its end, and beside them two
	-- twigs of a birch that hang. Every one stays clear of its edge, so no card shows where it was cut.
	local SPRAY, TWIG = 0.3, 0.2
	local function sprays(ink: buffer, wood: buffer, s: number, rng: Random, pause: () -> ())
		local function leaf(x: number, y: number, way: number, l: number, v: number, slim: number)
			local mx, my = x + cos(way) * l * 0.42, y + sin(way) * l * 0.42
			stroke(ink, s, x, y, mx, my, s / 800, l * slim, v)
			stroke(ink, s, mx, my, x + cos(way) * l, y + sin(way) * l, l * slim, s / 1000, v)
		end
		for k = 0, 3 do
			local mx, my, r = s * SPRAY * (k % 2 + 0.5), s * SPRAY * (k // 2 + 0.5), s * SPRAY * 0.485
			-- Leaves in the shade behind, close to the middle
			for _ = 1, 110 do
				local a, d = rng:NextNumber(0, 6.283), sqrt(rng:NextNumber()) * r * 0.62
				leaf(mx + cos(a) * d, my + sin(a) * d, rng:NextNumber(0, 6.283), r * rng:NextNumber(0.14, 0.2), rng:NextNumber(0.34, 0.52), 0.26)
			end
			local arms, turn = 6 + k % 2, rng:NextNumber(0, 6.283)
			for arm = 1, arms do
				local a = turn + arm / arms * 6.283 + rng:NextNumber(-0.3, 0.3)
				local long = r * rng:NextNumber(0.5, 0.86)
				local x, y = mx, my
				for q = 1, 7 do
					a += rng:NextNumber(-0.2, 0.2)
					local nx, ny = x + cos(a) * long / 7, y + sin(a) * long / 7
					stroke(wood, s, x, y, nx, ny, s * 0.0024 * (1.2 - q * 0.12), s * 0.002 * (1.2 - q * 0.13), 0.8)
					x, y = nx, ny
					local side = if q % 2 == 0 then 1 else -1
					-- A side twig with leaves of its own, then those on the arm itself
					local b, bx, by = a + side * rng:NextNumber(0.6, 1.1), x, y
					for j = 1, 3 do
						local step = long * 0.13 * (1.1 - q * 0.08)
						bx += cos(b) * step
						by += sin(b) * step
						leaf(bx, by, b + (if j % 2 == 0 then 0.8 else -0.8) * rng:NextNumber(0.4, 1.2), r * rng:NextNumber(0.13, 0.19), rng:NextNumber(0.5, 0.94), 0.25)
						leaf(bx, by, b + rng:NextNumber(-0.7, 0.7), r * rng:NextNumber(0.13, 0.19), rng:NextNumber(0.5, 0.94), 0.25)
					end
					leaf(x, y, a - side * rng:NextNumber(0.5, 1.2), r * rng:NextNumber(0.14, 0.2), rng:NextNumber(0.62, 1), 0.25)
				end
				for j = -1, 1 do -- and a last few at the tip
					leaf(x, y, a + j * 0.75, r * rng:NextNumber(0.12, 0.17), rng:NextNumber(0.7, 1), 0.25)
				end
			end
			pause()
		end
		for k = 0, 1 do
			local mid, head, tall, half = s * (2 * SPRAY + TWIG * (k + 0.5)), s * 0.006, s * 0.575, s * TWIG * 0.46
			local x, y = mid, head
			local n = 44
			for q = 1, n do
				local t = q / n
				local nx, ny = mid + sin(t * 4 + k * 2) * s * 0.006, head + tall * 0.94 * t
				stroke(wood, s, x, y, nx, ny, s * 0.0026 * (1.1 - t * 0.7), s * 0.0024 * (1.1 - t * 0.7), 0.9)
				x, y = nx, ny
				local side = if q % 2 == 0 then 1 else -1
				if t > 0.07 and rng:NextNumber() < 0.72 then
					-- Side twigs leave at an angle and bend down, longest a third of the way along
					local a = pi / 2 - side * rng:NextNumber(0.8, 1.25) * (1 - t * 0.35)
					local long = half * (0.4 + 0.85 * sin(pi * min(t * 0.8 + 0.22, 1))) * rng:NextNumber(0.6, 1.25)
					local bx, by = x, y
					local steps = max(floor(long / (s * 0.017)), 2)
					for j = 1, steps do
						a += (pi / 2 - a) * 0.13
						local ex, ey = bx + cos(a) * long / steps, by + sin(a) * long / steps
						if abs(ex - mid) > half or ey > head + tall then
							break
						end
						stroke(wood, s, bx, by, ex, ey, s * 0.0014, s * 0.0011, 0.8)
						bx, by = ex, ey
						for _ = 1, 2 do
							leaf(bx, by, a + (if j % 2 == 0 then 1 else -1) * rng:NextNumber(0.2, 1.1), s * rng:NextNumber(0.019, 0.027), rng:NextNumber(0.5, 1), 0.3)
						end
					end
				elseif t > 0.12 then
					leaf(x, y, pi / 2 - side * rng:NextNumber(0.4, 1.1), s * rng:NextNumber(0.018, 0.025), rng:NextNumber(0.5, 1), 0.3)
				end
			end
			pause()
		end
	end

	---------------------------------------------------------------- whole crowns
	-- Drawn from the back to the front, each bough or cloud of leaves over those behind it, light
	-- above and dark below. They are what a tree is from afar, and the shade inside a nearer one.

	-- A tapered line that covers what is under it. `v`: how light at its start and end, `t`: the same for `top`.
	local function brush(a: Art, left: number, right: number, x0: number, y0: number, x1: number, y1: number, w0: number, w1: number, v0: number, v1: number, t0: number, t1: number)
		local s = a.s
		local ink, cover, top = a.ink, a.cover, a.top
		local dx, dy = x1 - x0, y1 - y0
		local len2 = max(dx * dx + dy * dy, 1e-6)
		local pad = max(w0, w1) + 1
		for y = max(floor(min(y0, y1) - pad), floor(s * CROWNS)), min(floor(max(y0, y1) + pad) + 1, floor(s * FOOT)) do
			for x = max(floor(min(x0, x1) - pad), left), min(floor(max(x0, x1) + pad) + 1, right) do
				local t = max(0, min(1, ((x - x0) * dx + (y - y0) * dy) / len2))
				local ex, ey = x - x0 - dx * t, y - y0 - dy * t
				local on = min(1, w0 + (w1 - w0) * t + 0.5 - sqrt(ex * ex + ey * ey))
				if on > 0 then
					local at = (y * s + x) * 4
					local was = readf(cover, at)
					if on > 0.45 or on > was then
						writef(ink, at, v0 + (v1 - v0) * t)
						writef(top, at, t0 + (t1 - t0) * t)
					end
					if on > was then
						writef(cover, at, on)
					end
				end
			end
		end
	end

	-- Where crown `k` (0 to 3) is: its middle, its top, half its width, its height, its left and right edge.
	local function plot(s: number, k: number): (number, number, number, number, number, number)
		return s * (k * 0.25 + 0.125), s * (CROWNS + 0.004), s * 0.119, s * (FOOT - CROWNS - 0.006), floor(s * k * 0.25) + 1, floor(s * (k + 1) * 0.25) - 1
	end

	-- `reach(u)`: how wide it is, 0 at its top to 1 at its foot. `storey`: from one ring of boughs to
	-- the next. `each`: boughs in a ring. `hang`: how long the twigs are, as a share of the bough;
	-- below 0 they stand up. `droop`, `lift`: how the bough falls and rises again at its end.
	type Crown = { reach: (u: number) -> number, storey: number, each: number, gaps: number, hang: number, droop: number, lift: number, thin: number?, from: number?, stem: number? }
	local function crown(a: Art, k: number, rng: Random, pause: () -> (), o: Crown)
		local s = a.s
		local mid, head, half, tall, left, right = plot(s, k)
		local boughs = {}
		local y, turn = o.from or 0.004, rng:NextNumber(0, 6)
		while y < 0.94 do
			for j = 1, o.each do
				if rng:NextNumber() > o.gaps then
					local c = turn + (j + rng:NextNumber(-0.25, 0.25)) / o.each * pi * 2
					table.insert(boughs, { y = min(y + rng:NextNumber(-0.4, 0.4) * o.storey, 0.95), x = sin(c), z = cos(c), long = o.reach(y) * rng:NextNumber(0.5, 1.12), light = rng:NextNumber(-0.09, 0.09) })
				end
			end
			turn += rng:NextNumber(0.5, 0.9)
			y += o.storey * (0.62 + 0.45 * y) * rng:NextNumber(0.85, 1.15)
		end
		table.sort(boughs, function(p, q)
			return p.z < q.z
		end)
		if o.stem ~= 0 then
			brush(a, left, right, mid, head + (o.from or 0) * tall, mid, head + tall * 0.9, s * 0.0012, s * 0.0045 * (o.stem or 1), 0.2, 0.2, 0, 0)
		end
		local fine = s * 0.0021 * (o.thin or 1)
		for n, b in boughs do
			local light = 0.36 + 0.4 * (b.z * 0.5 + 0.5) + b.light
			local long = b.long * half
			local px, py = mid, head + b.y * tall
			for q = 1, 7 do
				local u = q / 7
				local nx = mid + b.x * long * u
				local ny = head + b.y * tall + long * (o.droop * u - o.lift * u * u) * (0.4 + 0.6 * b.y)
				-- One that points at us or away shows its twigs, not its length
				for j = 1, 3 do
					local t = rng:NextNumber()
					local hx, hy = px + (nx - px) * t + rng:NextNumber(-0.13, 0.13) * long * (1 - abs(b.x)), py + (ny - py) * t
					local drop = o.hang * long * (0.35 + 0.65 * sin(pi * min(u * 0.8 + 0.18, 1))) * rng:NextNumber(0.55, 1.15)
					local fall = min(hy + drop, head + tall * rng:NextNumber(0.93, 1))
					local off = b.x * abs(drop) * rng:NextNumber(0.05, 0.45)
					if o.hang > 0 then
						brush(a, left, right, hx, hy, hx + off, fall, fine * 1.5, fine * 0.5, light + 0.12, light * 0.5, 1, 0)
					else
						brush(a, left, right, hx, hy, hx + off, max(fall, head), fine * 1.7, fine * 0.9, light * 0.5, light + 0.2, 0, 1)
					end
				end
				if o.hang > 0 then
					brush(a, left, right, px, py, nx, ny, fine * 1.25, fine * 1.1, light + 0.2, light + 0.2, 1, 1)
				end
				px, py = nx, ny
			end
			if n % 16 == 0 then
				pause()
			end
		end
	end

	-- A crown of leaves: clouds of them, `spots` lists { across, down, how wide, how high }. Each is
	-- light on top and dark beneath, which is what tells it from the one behind.
	local function clouds(a: Art, k: number, rng: Random, pause: () -> (), spots: { { number } }, leaf: number, stem: ((a: Art, mid: number, head: number, half: number, tall: number, left: number, right: number) -> ())?)
		local s = a.s
		local mid, head, half, tall, left, right = plot(s, k)
		if stem then
			stem(a, mid, head, half, tall, left, right)
		end
		for n, q in spots do
			local x, y, rx, ry = mid + q[1] * half, head + q[2] * tall, q[3] * half, q[4] * half
			local light = 0.5 + 0.22 * n / #spots + rng:NextNumber(-0.07, 0.07)
			local count = floor(rx * ry / (leaf * s) ^ 2 * 2) + 12
			for j = 1, count do
				local c = rng:NextNumber(0, 6.283)
				local d = sqrt(rng:NextNumber()) * (0.86 + 0.2 * sin(c * 5 + n) * sin(c * 2 + n * 1.7))
				local px, py = x + cos(c) * d * rx, y + sin(c) * d * ry
				local up = 0.5 - sin(c) * d * 0.5 - cos(c) * d * 0.14
				local v = light * (0.24 + 1.24 * up) + rng:NextNumber(-0.07, 0.07)
				local way, l = rng:NextNumber(0, 6.283), leaf * s * rng:NextNumber(0.6, 1.15)
				brush(a, left, right, px, py, px + cos(way) * l, py + sin(way) * l, l * 0.42, l * 0.16, v, v, up, up)
			end
			if n % 4 == 0 then
				pause()
			end
		end
	end

	-- A birch: a white stem that runs to the top, thin boughs that climb away from it, and twigs that
	-- hang from their ends with small leaves. The sky shows all through.
	local function birch(a: Art, k: number, rng: Random, pause: () -> ())
		local s = a.s
		local mid, head, half, tall, left, right = plot(s, k)
		local function stemAt(v: number): number
			return mid + sin(v * 5 + 1) * half * 0.05
		end
		for q = 0, 30 do
			local v = q / 31
			local ink = if rng:NextNumber() < 0.26 * (0.4 + v) then -0.5 else -2
			brush(a, left, right, stemAt(v), head + v * tall, stemAt(v + 0.032), head + (v + 0.032) * tall, s * (0.0008 + 0.0042 * v), s * (0.0009 + 0.0042 * v), ink, ink, 0, 0)
		end
		local boughs = {}
		for n = 1, 34 do
			local v = 0.1 + 0.8 * n / 34 + rng:NextNumber(-0.015, 0.015)
			local c = n * 2.4 + rng:NextNumber(-0.4, 0.4)
			table.insert(boughs, { v, sin(c), cos(c) })
		end
		table.sort(boughs, function(p, q)
			return p[3] < q[3]
		end)
		for n, b in boughs do
			local v, z = b[1], b[3]
			local wide = half * min(0.3 + v * 1.7, 1.32 - v * 0.66) * rng:NextNumber(0.5, 1.12)
			local x0, y0 = stemAt(v), head + v * tall
			local x, y = x0, y0
			local light = 0.74 + 0.16 * z
			for q = 1, 9 do
				local u = q / 9
				local nx, ny = x0 + b[2] * wide * u, y0 - wide * (1.7 * u - 0.75 * u * u) * (1.15 - 0.45 * abs(b[2]))
				if q < 7 then
					brush(a, left, right, x, y, nx, ny, s * 0.0012 * (1.1 - u), s * 0.0011 * (1.1 - u), -0.6, -0.6, 0, 0)
				end
				x, y = nx, ny
				for _ = 1, if u < 0.3 then rng:NextInteger(0, 1) elseif u < 0.6 then 2 else 3 do
					-- One hanging twig, leaf by leaf
					local px, py = x + rng:NextNumber(-0.05, 0.05) * half, y
					local long = tall * rng:NextNumber(0.045, 0.125) * (0.6 + 0.5 * v)
					local sway = b[2] * rng:NextNumber(0, 0.5)
					local steps = max(floor(long / (s * 0.0075)), 2)
					for j = 1, steps do
						px += sway * long / steps * (1 - j / steps)
						py += long / steps
						if py < head + tall * 0.99 then
							local ink = light * (1.15 - 0.55 * j / steps) + rng:NextNumber(-0.1, 0.1)
							local way, l = rng:NextNumber(0.5, 2.6), s * rng:NextNumber(0.004, 0.0068)
							local lx = px + rng:NextNumber(-1, 1) * s * 0.006
							brush(a, left, right, lx, py, lx + cos(way) * l, py + sin(way) * l, l * 0.4, l * 0.16, ink, ink, 1, 1)
						end
					end
				end
			end
			if n % 6 == 0 then
				pause()
			end
		end
	end

	-- Clouds that fill a head evenly, those at the back first: `outline(v)` is how wide it is at each
	-- height, 0 at its top. `size`: of a cloud; `tall`: how much higher than wide they are.
	local function filled(rng: Random, count: number, size: number, tall: number, outline: (v: number) -> number): { { number } }
		local spots, gap = {}, 0.5
		while #spots < count do
			for _ = 1, 40 do
				local v, x = rng:NextNumber(), rng:NextNumber(-1, 1)
				local clear = abs(x) < outline(v)
				for _, q in spots do
					clear = clear and ((q[1] - x) / 2) ^ 2 + ((q[2] - v) * 1.3) ^ 2 > gap * gap
				end
				if clear and #spots < count then
					local r = size * rng:NextNumber(0.75, 1.25)
					table.insert(spots, { x, v, r, r * tall })
				end
			end
			gap *= 0.9
		end
		for _, q in spots do
			q[1], q[2] = q[1] * (1 - q[3] * 0.8), 0.04 + q[4] * 0.33 + q[2] * (0.95 - q[4] * 0.6)
		end
		table.sort(spots, function(p, q) -- the middle comes toward us, and what is higher lies over what is lower
			return abs(p[1]) * 0.8 + p[2] * 0.5 > abs(q[1]) * 0.8 + q[2] * 0.5
		end)
		return spots
	end

	---------------------------------------------------------------- in colour

	-- The last rows of every map are bark on the left and snow on the right, so that a tree further off is one piece.
	local function bark(m: number, light: number): number
		return pack((0.36 + m * 0.1) * light, (0.33 + m * 0.1) * light, (0.3 + m * 0.1) * light, 1)
	end

	-- `tone(v, m, top)`: the colour of something this light, with a little drift, and snow by `top`.
	type Tone = (v: number, m: number, top: number) -> (number, number, number)
	local function finish(a: Art, mottle: buffer, pause: () -> (), tone: Tone, light: number?, load: { number }?): { [string]: buffer }
		local s, ink, cover, top = a.s, a.ink, a.cover, a.top
		return {
			ColorMap = each(s, pause, function(at, x, y)
				local v, m = readf(ink, at), readf(mottle, at)
				if y > s * 0.976 then
					return if x < s / 2 then bark(m, light or 1) else pack(0.86, 0.89, 0.93, 1)
				elseif y >= s * CROWNS - 1 then
					local r, g, b = tone(if v < 0 then v else max(v, 0.2), m, readf(top, at))
					return pack(r, g, b, smooth(0.15, 0.55, readf(cover, at)))
				end
				local r, g, b = tone(v, m, 0.85 - (y / s / ROW) % 1)
				local on = smooth(0.1, 0.34, abs(v))
				if load and y > s * ROW then
					local down = y - s * (ROW + 0.004)
					local deep = load[max(floor(x - down * 0.3), 0) + 1] + (m - 0.5) * s * 0.07 -- how far below the edge of the snow
					local snow = smooth(-1, 1, deep - down)
					if snow > 0 then
						local thick = 0.8 + 0.2 * smooth(0, s * 0.03, deep - down) + (m - 0.5) * 0.12 -- its rim is in shade
						r, g, b, on = r + (0.86 * thick - r) * snow, g + (0.895 * thick - g) * snow, b + (0.95 * thick - b) * snow, max(on, snow)
					end
				end
				return pack(r, g, b, on)
			end),
			NormalMap = normals(ink, s, 1.2, pause),
			RoughnessMap = each(s, pause, function(at)
				return grey(0.84 + readf(mottle, at) * 0.18)
			end),
		}
	end

	-- Marks where a twig shows between the green: there the ink goes below zero.
	local function twigs(ink: buffer, wood: buffer, pause: () -> ())
		for at = 0, buffer.len(ink) - 4, 4 do
			local w = readf(wood, at)
			if w > 0.15 and readf(ink, at) < 0.3 then
				writef(ink, at, -w)
			end
			if at % 65536 == 0 then
				pause()
			end
		end
	end

	local function shade(v: number, m: number, drift: number): number
		return max(v - 0.3, 0) / 0.7 + m * drift
	end

	local function spruce(v: number, m: number): (number, number, number)
		local k = shade(v, m, 0.25)
		return 0.225 + 0.24 * k, 0.295 + 0.275 * k, 0.225 + 0.18 * k
	end

	local function rime(tone: Tone, least: number, most: number, by: number): Tone
		return function(v, m, top)
			local r, g, b = tone(v, m, 0)
			local snow = smooth(least, most, top + m * 0.7 + (v - 0.6) * by) * 0.92
			return r + (0.85 - r) * snow, g + (0.88 - g) * snow, b + (0.925 - b) * snow
		end
	end

	-- A spruce is widest a third of the way up and starved at its foot, as in trees.py.
	local function spire(u: number): number
		return min(u ^ 0.9 * 1.12, 0.62 + (1 - u) * 2.2)
	end

	local function spruces(size: number, rng: Random, pause: () -> ()): Art
		local a = art(size)
		curtain(a.ink, size, rng, pause)
		crown(a, 0, rng, pause, { reach = spire, storey = 0.056, each = 7, gaps = 0.14, hang = 0.4, droop = 0.55, lift = 0.4 })
		crown(a, 1, rng, pause, { reach = function(u)
			return spire(u) * (0.88 + 0.12 * sin(u * 19))
		end, storey = 0.064, each = 7, gaps = 0.2, hang = 0.42, droop = 0.6, lift = 0.4 })
		crown(a, 2, rng, pause, { reach = function(u) -- an old one that lost its top
			return min(0.34 + u * 0.85, 0.62 + (1 - u) * 2.2) * (0.84 + 0.16 * sin(u * 23 + 1))
		end, storey = 0.066, each = 6, gaps = 0.34, hang = 0.4, droop = 0.6, lift = 0.4, from = 0.03, stem = 1.7 })
		crown(a, 3, rng, pause, { reach = function(u) -- silver fir, level storeys and a rounded top
			return min(0.1 + u ^ 0.7 * 0.92, 0.62 + (1 - u) * 2.2)
		end, storey = 0.074, each = 9, gaps = 0.12, hang = 0.24, droop = 0.12, lift = 0.1, from = 0.02 })
		return a
	end

	function RECIPES.spruce(size, rng, pause)
		return finish(spruces(size, rng, pause), noise(size, 9, 9, 3, rng, pause), pause, spruce)
	end

	-- How far down a bough's fringe the snow reaches at each place along it, for the lower of the two
	-- rows: that one is a bough that still carries its load, the other has shed it.
	local function laden(s: number, rng: Random, most: number): { number }
		local a, b, c = rng:NextNumber(0, 6), rng:NextNumber(0, 6), rng:NextNumber(0, 6)
		local out = table.create(s, 0)
		for x = 0, s - 1 do
			local t = x / s
			-- Round pads side by side, each on its own fan of twigs
			local pads = 0.42 + 0.46 * sqrt(abs(sin(t * 15 + a + 0.7 * sin(t * 9 + b)))) + 0.1 * sin(t * 47 + c)
			out[x + 1] = s * ROW * most * pads * smooth(0, 0.16, t) * (1 - 0.7 * smooth(0.35, 0.9, t)) * (1 - smooth(0.86, 0.93, t))
		end
		return out
	end

	-- The same with snow: a little along every bough, thinning toward the ends of the twigs, and
	-- thick over the twigs of those that are laden.
	function RECIPES.spruce_snow(size, rng, pause)
		return finish(spruces(size, rng, pause), noise(size, 11, 11, 4, rng, pause), pause, rime(spruce, 0.72, 1.25, 0.6), nil, laden(size, rng, 0.6))
	end

	-- Larches green in spring: #7E8F55 in the light.
	local function larch(v: number, m: number): (number, number, number)
		if v < 0 then
			return 0.31 + m * 0.1, 0.26 + m * 0.08, 0.21 + m * 0.07
		end
		local k = shade(v, m, 0.3)
		return 0.345 + 0.255 * k, 0.41 + 0.26 * k, 0.235 + 0.17 * k
	end

	local function larches(size: number, rng: Random, pause: () -> (), bare: boolean): Art
		local a, wood = art(size), buffer.create(size * size * 4)
		beads(a.ink, wood, size, rng, pause, bare)
		twigs(a.ink, wood, pause)
		local function reach(u: number): number
			return min(u ^ 0.7 * 1.08, 0.7 + (1 - u) * 1.7)
		end
		local thin, miss = if bare then 0.22 else 0.75, if bare then 0.2 else 0
		crown(a, 0, rng, pause, { reach = function(u)
			return reach(u) * (0.86 + 0.14 * sin(u * 17))
		end, storey = 0.07, each = 6, gaps = 0.24 + miss, hang = 0.34, droop = 0.35, lift = 0.5, thin = thin })
		crown(a, 1, rng, pause, { reach = function(u)
			return reach(u) * (0.8 + 0.2 * sin(u * 24 + 2))
		end, storey = 0.078, each = 6, gaps = 0.28 + miss, hang = 0.36, droop = 0.4, lift = 0.5, thin = thin })
		crown(a, 2, rng, pause, { reach = function(u)
			return min(0.42 + u * 0.8, 0.7 + (1 - u) * 1.7) * (0.76 + 0.24 * sin(u * 19 + 4))
		end, storey = 0.095, each = 5, gaps = 0.34 + miss, hang = 0.32, droop = 0.3, lift = 0.55, thin = thin, from = 0.03, stem = 1.8 })
		crown(a, 3, rng, pause, { reach = reach, storey = 0.088, each = 6, gaps = 0.2 + miss, hang = 0.4, droop = 0.35, lift = 0.5, thin = thin * 1.2 })
		return a
	end

	function RECIPES.larch(size, rng, pause)
		return finish(larches(size, rng, pause, false), noise(size, 8, 8, 3, rng, pause), pause, larch)
	end

	-- In winter a larch is a grey-brown haze of twigs, white along the upper side of its boughs.
	function RECIPES.larch_bare(size, rng, pause)
		return finish(larches(size, rng, pause, true), noise(size, 9, 9, 3, rng, pause), pause, rime(function(v, m)
			local k = abs(v) * 0.75 + m * 0.35
			return 0.33 + 0.26 * k, 0.29 + 0.235 * k, 0.25 + 0.21 * k
		end, 0.72, 1.2, 0), nil, laden(size, rng, 0.2))
	end

	-- Stone pine, and below the pass its cousin the Scots pine. Mountain pine wears the same needles.
	local function cembra(v: number, m: number): (number, number, number)
		local k = shade(v, m, 0.25)
		return 0.2 + 0.235 * k, 0.265 + 0.26 * k, 0.22 + 0.185 * k
	end

	local function pines(size: number, rng: Random, pause: () -> ()): Art
		local a = art(size)
		brushes(a.ink, size, rng, pause)
		crown(a, 0, rng, pause, { reach = function(u)
			return min(0.2 + u ^ 0.8 * 1.05, 0.72 + (1 - u) * 1.1) * (0.9 + 0.1 * sin(u * 14))
		end, storey = 0.055, each = 8, gaps = 0.12, hang = -0.26, droop = 0.3, lift = 0.65, thin = 0.95, from = 0.05 })
		crown(a, 1, rng, pause, { reach = function(u)
			return min(0.36 + u ^ 0.7 * 0.8, 0.66 + (1 - u) * 1.4) * (0.82 + 0.18 * sin(u * 11 + 2))
		end, storey = 0.07, each = 8, gaps = 0.2, hang = -0.24, droop = 0.35, lift = 0.75, thin = 0.95, from = 0.06, stem = 1.4 })
		local pads = filled(rng, 24, 0.27, 0.5, function(v) -- flat clouds with sky between
			return min(0.45 + v * 1.1, 1.5 - v * 0.95)
		end)
		clouds(a, 2, rng, pause, pads, 0.0085, function(b, mid, top, half, tall, left, right)
			brush(b, left, right, mid, top + tall * 0.1, mid + half * 0.1, top + tall, size * 0.002, size * 0.006, 0.3, 0.3, 0, 0)
			for n = 1, 6 do
				local v = n / 7
				brush(b, left, right, mid, top + tall * (v + 0.14), mid + sin(n * 2.4) * half * 0.6, top + tall * v, size * 0.0028, size * 0.001, 0.3, 0.3, 0, 0)
			end
		end)
		crown(a, 3, rng, pause, { reach = function(u) -- a cushion of mountain pine
			return min(0.35 + u * 1.2, 1) * (0.86 + 0.14 * sin(u * 9))
		end, storey = 0.12, each = 14, gaps = 0.12, hang = -0.34, droop = 0.4, lift = 0.9, thin = 1.1, from = 0.2, stem = 0 })
		return a
	end

	function RECIPES.pine(size, rng, pause)
		return finish(pines(size, rng, pause), noise(size, 7, 7, 3, rng, pause), pause, cembra)
	end

	function RECIPES.pine_snow(size, rng, pause)
		return finish(pines(size, rng, pause), noise(size, 9, 9, 4, rng, pause), pause, rime(cembra, 0.62, 1.05, 0.7))
	end

	-- Young leaves. Every broadleaf wears them, tinted by the tones of its mesh.
	function RECIPES.leaves(size, rng, pause)
		local a, wood = art(size), buffer.create(size * size * 4)
		sprays(a.ink, wood, size, rng, pause)
		twigs(a.ink, wood, pause)
		local function limbs(spread: number, low: number)
			return function(b: Art, mid: number, top: number, half: number, tall: number, left: number, right: number)
				for n = 1, 5 do
					local x = (n - 3) / 2
					brush(b, left, right, mid + x * half * 0.05, top + tall * 0.95, mid + x * half * spread, top + tall * (low + abs(x) * 0.2), size * 0.0032, size * 0.001, -0.6, -0.6, 0, 0)
				end
			end
		end
		clouds(a, 0, rng, pause, filled(rng, 34, 0.34, 0.66, function(v)
			return sin(pi * min(v * 0.86 + 0.08, 1)) ^ 0.6
		end), 0.0078, limbs(0.6, 0.3))
		clouds(a, 1, rng, pause, filled(rng, 36, 0.32, 0.62, function(v)
			return sin(pi * min(v ^ 0.85 * 0.88 + 0.06, 1)) ^ 0.65
		end), 0.0078, limbs(0.45, 0.25))
		birch(a, 2, rng, pause)
		clouds(a, 3, rng, pause, filled(rng, 24, 0.36, 0.66, function(v)
			return sin(pi * min(v ^ 0.9 * 0.84 + 0.1, 1)) ^ 0.6
		end), 0.0085, limbs(0.6, 0.35))
		return finish(a, noise(size, 10, 10, 3, rng, pause), pause, function(v, m)
			if v < -1 then -- a birch's stem
				return 0.8, 0.79, 0.74
			elseif v < 0 then
				return 0.33 + m * 0.1, 0.27 + m * 0.08, 0.22 + m * 0.07
			end
			local k = 0.31 + v * 0.58 + m * 0.18
			return 0.86 * k, 0.9 * k, 0.64 * k
		end, 1.8)
	end
end

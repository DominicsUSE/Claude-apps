--!nonstrict
--!optimize 2
-- Surface maps, painted by code when the game starts: colour, normal, roughness and
-- cut-outs. Every map tiles, and every one is a real map handed to Roblox's own
-- physically based renderer. Ask for one with `Paint.skin` or `Paint.surface`: the answer is
-- nil until it has been painted, a few milliseconds a frame: the road's maps first, then the
-- others in the order they were asked for. A large map is painted small to begin with.
--
-- Roblox caps images made at runtime at 1024 x 1024.

local AssetService = game:GetService("AssetService")

local Gfx = require(script.Parent.Gfx)
local State = require(script.Parent.State)

local Paint = {}

Paint.failed = false -- true once Roblox has refused an image: the experience setting is off

local floor, max, min, abs, sqrt = math.floor, math.max, math.min, math.abs, math.sqrt
local readf, writef, writeu = buffer.readf32, buffer.writef32, buffer.writeu32

type Field = buffer -- size * size float32, row by row
type Pause = () -> ()

---------------------------------------------------------------- building blocks

-- Smooth noise that meets itself at the edges. `cx`, `cy` are lattice cells across.
local function octave(out: Field, size: number, cx: number, cy: number, gain: number, rng: Random, pause: Pause)
	local grid = table.create(cx * cy)
	for k = 1, cx * cy do
		grid[k] = rng:NextNumber(-1, 1)
	end
	for y = 0, size - 1 do
		local v = y / size * cy
		local j = floor(v)
		local f = v - j
		f = f * f * (3 - 2 * f)
		local r0, r1 = j * cx, ((j + 1) % cy) * cx
		local at = y * size * 4
		for x = 0, size - 1 do
			local u = x / size * cx
			local i = floor(u)
			local g = u - i
			g = g * g * (3 - 2 * g)
			local i1 = (i + 1) % cx
			local a = grid[r0 + i + 1] + (grid[r0 + i1 + 1] - grid[r0 + i + 1]) * g
			local b = grid[r1 + i + 1] + (grid[r1 + i1 + 1] - grid[r1 + i + 1]) * g
			writef(out, at, readf(out, at) + (a + (b - a) * f) * gain)
			at += 4
		end
		if y % 16 == 0 then
			pause()
		end
	end
end

local function noise(size: number, cx: number, cy: number, octaves: number, rng: Random, pause: Pause): Field
	local out = buffer.create(size * size * 4)
	local gain = 0.5
	for _ = 1, octaves do
		if max(cx, cy) > size / 2 then
			break
		end
		octave(out, size, cx, cy, gain, rng, pause)
		cx *= 2
		cy *= 2
		gain *= 0.5
	end
	return out
end

-- Rounded stones pressed together, the way chippings sit in tar. Also returns a shade for each.
local function pebbles(size: number, across: number, rng: Random, pause: Pause): (Field, Field)
	local out, shade = buffer.create(size * size * 4), buffer.create(size * size * 4)
	local cell = size / across
	for j = 0, across - 1 do
		for i = 0, across - 1 do
			local cx, cy = (i + rng:NextNumber()) * cell, (j + rng:NextNumber()) * cell
			local r = cell * rng:NextNumber(0.45, 0.95)
			local tall, tone = rng:NextNumber(0.55, 1), rng:NextNumber()
			for y = floor(cy - r), floor(cy + r) + 1 do
				local dy = (y - cy) / r
				for x = floor(cx - r), floor(cx + r) + 1 do
					local dx = (x - cx) / r
					local d = dx * dx + dy * dy
					if d < 1 then
						local at = ((y % size) * size + x % size) * 4
						local h = (1 - d) * tall
						if h > readf(out, at) then
							writef(out, at, h)
							writef(shade, at, tone)
						end
					end
				end
			end
		end
		pause()
	end
	return out, shade
end

-- A pen for cut-outs and cracks: a tapered line with soft edges, wrapping at the borders.
local function stroke(out: Field, size: number, x0: number, y0: number, x1: number, y1: number, w0: number, w1: number, value: number)
	local dx, dy = x1 - x0, y1 - y0
	local len2 = max(dx * dx + dy * dy, 1e-6)
	local pad = max(w0, w1) + 1
	for y = floor(min(y0, y1) - pad), floor(max(y0, y1) + pad) + 1 do
		for x = floor(min(x0, x1) - pad), floor(max(x0, x1) + pad) + 1 do
			local t = max(0, min(1, ((x - x0) * dx + (y - y0) * dy) / len2))
			local ex, ey = x - x0 - dx * t, y - y0 - dy * t
			local cover = min(1, w0 + (w1 - w0) * t + 0.5 - sqrt(ex * ex + ey * ey))
			if cover > 0 then
				local at = ((y % size) * size + x % size) * 4
				local v = cover * value
				if v > readf(out, at) then
					writef(out, at, v)
				end
			end
		end
	end
end

-- Cracks wander, and now and then fork.
local function cracks(size: number, count: number, rng: Random, pause: Pause): Field
	local out = buffer.create(size * size * 4)
	local function run(x: number, y: number, a: number, steps: number, w: number)
		for k = 1, steps do
			a += rng:NextNumber(-0.55, 0.55)
			local nx, ny = x + math.cos(a) * size / 60, y + math.sin(a) * size / 60
			local w1 = w * (1 - k / steps * 0.8)
			stroke(out, size, x, y, nx, ny, w, w1, 1)
			x, y = nx, ny
			if steps > 8 and rng:NextNumber() < 0.1 then
				run(x, y, a + (if rng:NextNumber() < 0.5 then -1 else 1) * rng:NextNumber(0.6, 1.2), steps // 2, w1 * 0.8)
			end
		end
		pause()
	end
	for _ = 1, count do
		run(rng:NextNumber(0, size), rng:NextNumber(0, size), rng:NextNumber(0, 6.28), rng:NextInteger(14, 34), size / 512 * rng:NextNumber(0.5, 1.1))
	end
	return out
end

local function pack(r: number, g: number, b: number, a: number): number
	return floor(max(0, min(1, r)) * 255 + 0.5) + floor(max(0, min(1, g)) * 255 + 0.5) * 256 + floor(max(0, min(1, b)) * 255 + 0.5) * 65536 + floor(max(0, min(1, a)) * 255 + 0.5) * 16777216
end

-- Slopes of a height field as a tangent-space normal map (green up). `depth` is in pixels.
local function normals(h: Field, size: number, depth: number, pause: Pause): buffer
	local out = buffer.create(size * size * 4)
	for y = 0, size - 1 do
		local up, down, row = ((y - 1) % size) * size, ((y + 1) % size) * size, y * size
		for x = 0, size - 1 do
			local dx = (readf(h, (row + (x + 1) % size) * 4) - readf(h, (row + (x - 1) % size) * 4)) * depth / 2
			local dy = (readf(h, (down + x) * 4) - readf(h, (up + x) * 4)) * depth / 2
			local n = 1 / sqrt(dx * dx + dy * dy + 1)
			writeu(out, (row + x) * 4, pack(0.5 - dx * n / 2, 0.5 + dy * n / 2, 0.5 + n / 2, 1))
		end
		if y % 16 == 0 then
			pause()
		end
	end
	return out
end

local function each(size: number, pause: Pause, fn: (at: number, x: number, y: number) -> number): buffer
	local out = buffer.create(size * size * 4)
	for y = 0, size - 1 do
		for x = 0, size - 1 do
			local at = (y * size + x) * 4
			writeu(out, at, fn(at, x, y))
		end
		if y % 16 == 0 then
			pause()
		end
	end
	return out
end

local function grey(v: number): number
	return pack(v, v, v, 1)
end

local function smooth(a: number, b: number, x: number): number
	local t = max(0, min(1, (x - a) / (b - a)))
	return t * t * (3 - 2 * t)
end

---------------------------------------------------------------- the recipes

-- Each takes a size and returns colour, normal and roughness pixels. Colours are near white
-- where the game tints them.
local RECIPES: { [string]: (size: number, rng: Random, pause: Pause) -> { [string]: buffer } } = {}

-- Fine chippings in tar, TILE.asphalt studs across: stones of a centimetre, worn flat by wheels.
-- Nothing in it is large or odd enough to be seen coming round again.
function RECIPES.asphalt(size, rng, pause)
	local across = min(330, floor(size / 2.2))
	local stones, shade = pebbles(size, across, rng, pause)
	local broad = noise(size, 7, 7, 3, rng, pause)
	local pit = noise(size, across // 3, across // 3, 1, rng, pause)
	local height = buffer.create(size * size * 4)
	local color = each(size, pause, function(at)
		local h, b, tone = readf(stones, at), readf(broad, at), readf(shade, at)
		local lost = smooth(0.38, 0.46, readf(pit, at)) -- a chipping gone here and there
		local top = smooth(0.08, 0.5, h) * (1 - lost)
		writef(height, at, h * (1 - lost * 0.8))
		-- Most stones are a mid grey; one in eight is pale quartz, a few are nearly black.
		local stone = if tone > 0.88 then 0.86 elseif tone < 0.09 then 0.52 else 0.64 + tone * 0.14
		local v = 0.55 + (stone - 0.55) * top + b * 0.05
		local warm = (tone * 7 % 1 - 0.5) * 0.045 * top
		return pack(v + warm, v, v - warm, 1)
	end)
	local rough = each(size, pause, function(at)
		return grey(0.93 - smooth(0.3, 0.95, readf(stones, at)) * 0.13 + readf(broad, at) * 0.06)
	end)
	return { ColorMap = color, NormalMap = normals(height, size, size / across * 0.3, pause), RoughnessMap = rough }
end

-- What years do to a road, laid over the asphalt. Not one picture but a sheet of them, side by
-- side along U, which `Shapes.wear` cuts up and lays where each belongs:
--   0    to 0.36  the whole width of the road: polished wheel tracks, drips between them, dust
--   0.36 to 0.72  the same in winter: dried salt and grit, washed out of the tracks
--   0.73 to 0.76  poured bitumen       0.775 to 0.835  one streak of rubber, fading at both ends
--   0.85 to 0.89  a crack              0.90 to 0.99    from the top: a web of cracks, new asphalt,
--                                                      meltwater, oil, loose grit
function RECIPES.wear(size, rng, pause)
	local stain = noise(size, 6, 7, 5, rng, pause)
	local streak = noise(size, 60, 6, 4, rng, pause)
	local grain = noise(size, max(size // 5, 2), max(size // 5, 2), 1, rng, pause)
	local speck = noise(size, size // 2, size // 2, 1, rng, pause)
	local crack = buffer.create(size * size * 4)
	do -- one long crack, straight up its column and closed in a loop
		local x, mid = 0.87 * size, 0.87 * size
		local steps = 90
		for k = 1, steps do
			local nx = if k == steps then mid else mid + (x - mid) * 0.8 + rng:NextNumber(-1, 1) * size * 0.0055
			local w = rng:NextNumber(0.35, 1) * size / 1024
			stroke(crack, size, x, (k - 1) / steps * size, nx, k / steps * size, w, w, rng:NextNumber(0.6, 1))
			x = nx
		end
	end
	for _ = 1, 26 do -- the web: short cracks that meet
		local x, y = rng:NextNumber(0.915, 0.975) * size, rng:NextNumber(0.03, 0.17) * size
		local a = rng:NextNumber(0, 6.28)
		for _ = 1, 3 do
			a += rng:NextNumber(-0.9, 0.9)
			local nx, ny = x + math.cos(a) * size * 0.011, y + math.sin(a) * size * 0.022
			stroke(crack, size, x, y, nx, ny, size / 2200, size / 2600, 0.8)
			x, y = nx, ny
		end
	end
	pause()
	local wet = buffer.create(size * size * 4)
	local height = buffer.create(size * size * 4)
	local color = each(size, pause, function(at, px, py)
		local u, v = px / size, py / size
		local s, k, g = readf(stain, at), readf(streak, at), readf(grain, at)
		if u < 0.72 then
			local x = (u % 0.36) / 0.36 * 2 - 1 -- across the road, -1 to 1
			local lane = abs(abs(x) - 0.48) -- from the middle of a lane
			local track = smooth(0.12, 0.03, abs(lane - 0.19))
			local edge = smooth(0.8, 0.98, abs(x))
			local pale, dark
			if u < 0.36 then
				pale = max(track * (0.13 + s * 0.12 + k * 0.08), smooth(0.05, 0.5, -s) * 0.14, edge * (0.18 + s * 0.3 + k * 0.2))
				dark = max(smooth(0.11, 0, lane) * (0.1 + s * 0.15 + k * 0.1), smooth(0.05, 0.5, s) * 0.2)
			else
				pale = max((0.26 + s * 0.4 + k * 0.35 + g * 0.1) * (1 - track * 0.75) + edge * 0.1, 0) * 0.6
				dark = smooth(0, 0.5, s + k * 0.45) * (track * 0.4 + edge * 0.5)
				writef(wet, at, dark)
			end
			-- Dark lies over pale.
			local a = dark + pale * (1 - dark)
			local v = (0.065 * dark + 0.66 * pale * (1 - dark)) / max(a, 1e-3)
			return if u < 0.36 then pack(v, v * 0.98, v * 0.94, a) else pack(v, v * 1.02, v * 1.05, a)
		elseif u < 0.77 then -- bitumen, spread a little unevenly
			local d = abs(u - 0.745) / 0.015
			local a = smooth(1, 0.72, d + k * 0.35)
			writef(height, at, a)
			writef(wet, at, a * 0.55)
			return pack(0.055, 0.055, 0.06, a * 0.93)
		elseif u < 0.842 then -- rubber: heaviest at the shoulders of the tyre, skipping as it grips
			local d = abs(u - 0.805) / 0.03
			local ends = smooth(0.01, 0.35, v) * smooth(0.99, 0.75, v)
			local a = smooth(1, 0.85, d) * (0.3 + smooth(0.35, 0.8, d) * 0.3 + k * 0.4) * ends
			return pack(0.05, 0.05, 0.055, a)
		elseif u < 0.895 then
			local c = readf(crack, at)
			writef(height, at, -c)
			return pack(0.05, 0.05, 0.05, c * 0.85)
		end
		local x, y = (u - 0.945) / 0.045, (v * 5 % 1 - 0.5) * 2
		local r = sqrt(x * x + y * y)
		local cell = floor(v * 5)
		if cell == 0 then
			local c = readf(crack, at)
			writef(height, at, -c)
			return pack(0.05, 0.05, 0.05, max(c * 0.8, smooth(1, 0.3, r) * (0.12 + s * 0.2)))
		elseif cell == 1 then
			return pack(0.08, 0.08, 0.085, if abs(y) < 0.9 then 0.32 + g * 0.14 + s * 0.12 else 0)
		elseif cell == 2 then
			local a = smooth(1, 0.3, r + s * 0.7 + k * 0.5)
			writef(wet, at, a)
			return pack(0.05, 0.055, 0.065, a * 0.62)
		elseif cell == 3 then
			return pack(0.05, 0.05, 0.05, smooth(0.9, 0.1, r + s * 0.7) * 0.4)
		end
		return pack(0.6, 0.57, 0.52, smooth(0.2, 0.34, readf(speck, at) + s * 0.2 - max(r - 0.4, 0) * 0.5) * 0.8)
	end)
	local rough = each(size, pause, function(at)
		return grey(0.9 - readf(wet, at) * 0.72)
	end)
	return { ColorMap = color, NormalMap = normals(height, size, size / 1024 * 1.6, pause), RoughnessMap = rough }
end

-- Rain on the road: a thin film everywhere, standing water in the hollows.
function RECIPES.puddle(size, rng, pause)
	local hollow = noise(size, 5, 4, 5, rng, pause)
	local ripple = noise(size, 26, 26, 2, rng, pause)
	local height = buffer.create(size * size * 4)
	local color = each(size, pause, function(at)
		local deep = smooth(0.06, 0.2, readf(hollow, at))
		writef(height, at, readf(ripple, at) * deep)
		return pack(0.035, 0.04, 0.05, 0.42 + deep * 0.46)
	end)
	local rough = each(size, pause, function(at)
		return grey(0.42 - smooth(0.03, 0.17, readf(hollow, at)) * 0.37)
	end)
	return { ColorMap = color, NormalMap = normals(height, size, size / 512 * 0.5, pause), RoughnessMap = rough }
end

-- Water running down the hill: long ripples along V, moved by the flow mesh in Surfaces.
function RECIPES.runoff(size, rng, pause)
	local long = noise(size, 16, 4, 3, rng, pause)
	local bend = noise(size, 4, 5, 3, rng, pause)
	local height = buffer.create(size * size * 4)
	local color = each(size, pause, function(at, x, y)
		-- Bent out of line with the grid, so the streams braid instead of running ruled.
		local sway = readf(bend, at) * size * 0.16
		local h = readf(long, (floor(y + sway * 0.7) % size * size + floor(x + sway) % size) * 4)
		writef(height, at, h)
		return pack(0.5, 0.54, 0.58, 0.03 + smooth(0.1, 0.6, h) * 0.13)
	end)
	return { ColorMap = color, NormalMap = normals(height, size, size / 512 * 12, pause), RoughnessMap = each(size, pause, function(at)
		return grey(0.12 + abs(readf(long, at)) * 0.12)
	end) }
end

-- Dirt on walls: runs down from the top, blotches, and a splash line at the foot.
function RECIPES.grime(size, rng, pause)
	local runs = noise(size, 34, 2, 4, rng, pause)
	local blot = noise(size, 5, 5, 5, rng, pause)
	local crack = cracks(size, 4, rng, pause)
	return {
		ColorMap = each(size, pause, function(at)
			local r, b, c = readf(runs, at), readf(blot, at), readf(crack, at)
			local a = max(smooth(0.02, 0.6, r + b * 0.7) * 0.55, smooth(0.15, 0.6, b) * 0.4, c * 0.75)
			local v = if c > 0.4 then 0.06 else 0.15 + b * 0.08
			return pack(v * 1.12, v, v * 0.84, a)
		end),
		RoughnessMap = each(size, pause, function(at)
			return grey(0.92 + readf(blot, at) * 0.1)
		end),
	}
end

-- Rust blooms on steel, with bare scratched metal around them.
function RECIPES.rust(size, rng, pause)
	local bloom = noise(size, 7, 7, 5, rng, pause)
	local grit = noise(size, 90, 90, 2, rng, pause)
	local scratch = buffer.create(size * size * 4)
	for _ = 1, 60 do
		local x, y, a, l = rng:NextNumber(0, size), rng:NextNumber(0, size), rng:NextNumber(-0.25, 0.25), rng:NextNumber(0.03, 0.16) * size
		stroke(scratch, size, x, y, x + math.cos(a) * l, y + math.sin(a) * l, 0.4, 0.2, rng:NextNumber(0.3, 0.8))
	end
	pause()
	local height = buffer.create(size * size * 4)
	local color = each(size, pause, function(at)
		local b, g, s = readf(bloom, at), readf(grit, at), readf(scratch, at)
		local a = smooth(0.1, 0.32, b + g * 0.12)
		writef(height, at, a * (0.6 + g) - s * 0.4)
		if s * 0.7 > a then
			return pack(0.75, 0.76, 0.78, s * 0.7)
		end
		local deep = smooth(0.2, 0.6, b)
		return pack(0.46 - deep * 0.2 + g * 0.1, 0.24 - deep * 0.12 + g * 0.07, 0.11 - deep * 0.05, a * 0.92)
	end)
	return { ColorMap = color, NormalMap = normals(height, size, 1.4, pause), RoughnessMap = each(size, pause, function(at)
		return grey(0.4 + smooth(0.08, 0.3, readf(bloom, at)) * 0.52)
	end) }
end

-- Road paint, worn thin where wheels cross it.
function RECIPES.line(size, rng, pause)
	local chip = noise(size, 12, 12, 4, rng, pause)
	local grit = noise(size, 60, 60, 2, rng, pause)
	return {
		ColorMap = each(size, pause, function(at)
			local c = readf(chip, at) + readf(grit, at) * 0.5
			local v = 0.93 + readf(chip, at) * 0.12
			return pack(v, v, v, 1 - smooth(0.24, 0.42, c) * 0.9)
		end),
		RoughnessMap = each(size, pause, function(at)
			return grey(0.62 + readf(grit, at) * 0.3)
		end),
	}
end

-- Turns a drawn cut-out into maps. `tone` gives each pixel's colour from how strongly it was drawn.
local function cutout(size: number, ink: Field, mottle: Field, pause: Pause, tone: (v: number, m: number, x: number, y: number) -> (number, number, number)): { [string]: buffer }
	return {
		ColorMap = each(size, pause, function(at, x, y)
			local v = readf(ink, at)
			local r, g, b = tone(v, readf(mottle, at), x / size, y / size)
			return pack(r, g, b, smooth(0.12, 0.4, v))
		end),
		NormalMap = normals(ink, size, 1.6, pause),
		RoughnessMap = each(size, pause, function(at)
			return grey(0.74 + readf(mottle, at) * 0.3)
		end),
	}
end

-- A spruce bough seen from above: stem along U, twigs off it, needles off them.
local function bough(size: number, rng: Random, pause: Pause): Field
	local ink = buffer.create(size * size * 4)
	local s = size
	local function needles(x0, y0, x1, y1, long)
		local dx, dy = x1 - x0, y1 - y0
		local len = sqrt(dx * dx + dy * dy)
		local a = math.atan2(dy, dx)
		for k = 0, floor(len / (s * 0.0085)) do
			local t = k * s * 0.0085 / len
			for side = -1, 1, 2 do
				local b = a + side * rng:NextNumber(0.55, 0.95)
				local l = long * rng:NextNumber(0.75, 1.1) * (1 - t * 0.35)
				local px, py = x0 + dx * t, y0 + dy * t
				stroke(ink, s, px, py, px + math.cos(b) * l, py + math.sin(b) * l, s / 480, s / 1100, rng:NextNumber(0.55, 1))
			end
		end
		pause()
	end
	needles(s * 0.02, s * 0.5, s * 0.9, s * 0.5, s * 0.06)
	for k = 0, 12 do
		local t = k / 13
		for side = -1, 1, 2 do
			local l = s * 0.5 * (1 - t) ^ 0.6 * rng:NextNumber(0.88, 1.04)
			local a = side * rng:NextNumber(0.75, 0.95)
			local x = s * (0.04 + t * 0.82)
			needles(x, s * 0.5, x + math.cos(a) * l * 0.62, s * 0.5 + math.sin(a) * l, s * 0.052)
		end
	end
	return ink
end

function RECIPES.needles(size, rng, pause)
	return cutout(size, bough(size, rng, pause), noise(size, 9, 9, 3, rng, pause), pause, function(v, m, x)
		local k = 0.45 + v * 0.55 + m * 0.3
		return 0.27 * k + x * 0.07, 0.46 * k + x * 0.12, 0.25 * k + x * 0.03 -- new growth is lighter at the tip
	end)
end

function RECIPES.snowy(size, rng, pause)
	return cutout(size, bough(size, rng, pause), noise(size, 7, 7, 4, rng, pause), pause, function(v, m)
		local snow = smooth(-0.16, 0.12, m + v * 0.1)
		local k = 0.45 + v * 0.55
		return 0.25 * k + (0.9 - 0.25 * k) * snow, 0.42 * k + (0.94 - 0.42 * k) * snow, 0.26 * k + (0.98 - 0.26 * k) * snow
	end)
end

-- A palm frond: a rib along U with long leaflets swept toward the tip.
function RECIPES.frond(size, rng, pause)
	local ink = buffer.create(size * size * 4)
	local s = size
	stroke(ink, s, s * 0.01, s * 0.5, s * 0.97, s * 0.5, s / 70, s / 240, 0.95)
	for k = 0, 46 do
		local t = k / 47
		for side = -1, 1, 2 do
			local l = s * 0.47 * math.sin(math.pi * (0.16 + t * 0.8)) ^ 0.6 * rng:NextNumber(0.86, 1)
			local a = side * (1.12 - t * 0.55 + rng:NextNumber(-0.06, 0.06))
			local x = s * (0.05 + t * 0.88)
			stroke(ink, s, x, s * 0.5, min(x + math.cos(a) * l, s * 0.985), s * 0.5 + math.sin(a) * l, s / 105, s / 700, rng:NextNumber(0.6, 0.95))
		end
		pause()
	end
	return cutout(size, ink, noise(size, 8, 8, 3, rng, pause), pause, function(v, m, x)
		local dry = smooth(0.12, 0.4, m) * 0.5
		local k = 0.55 + v * 0.5
		return 0.38 * k + dry * 0.34, 0.56 * k + dry * 0.12, 0.22 * k + dry * 0.05
	end)
end

-- A leafy sprig for bushes.
function RECIPES.leaf(size, rng, pause)
	local ink = buffer.create(size * size * 4)
	local s = size
	for _ = 1, 170 do
		local a, d = rng:NextNumber(0, 6.28), sqrt(rng:NextNumber()) * s * 0.37
		local x, y = s * 0.5 + math.cos(a) * d, s * 0.5 + math.sin(a) * d
		local b, l = a + rng:NextNumber(-0.9, 0.9), s * rng:NextNumber(0.07, 0.115)
		local mx, my = x + math.cos(b) * l * 0.5, y + math.sin(b) * l * 0.5
		local v = rng:NextNumber(0.5, 0.95)
		stroke(ink, s, x, y, mx, my, s / 400, s / 36, v)
		stroke(ink, s, mx, my, x + math.cos(b) * l, y + math.sin(b) * l, s / 36, s / 500, v)
		pause()
	end
	return cutout(size, ink, noise(size, 10, 10, 3, rng, pause), pause, function(v, m)
		local k = 0.4 + v * 0.7 + m * 0.25
		return 0.36 * k, 0.54 * k, 0.22 * k
	end)
end

Paint.blocks = { noise = noise, pebbles = pebbles, stroke = stroke, cracks = cracks, pack = pack, normals = normals, each = each, grey = grey, smooth = smooth, octave = octave }

-- Leaves, stone and hair have files of their own. Each adds its recipes to the list.
for _, more in { script.Parent.PaintLeaves, script.Parent.PaintStone, script.Parent.PaintHair } do
	require(more)(Paint.blocks, RECIPES)
end

Paint.Recipes = RECIPES

-- The pixels alone, with no Roblox objects.
function Paint.render(name: string, size: number, pause: Pause?): { [string]: buffer }
	return RECIPES[name](size, Random.new(#name * 1009 + string.byte(name)), pause or function() end)
end

---------------------------------------------------------------- handing them to Roblox

local MADE = Enum.CreateContentResult.Success

-- `open` leaves the image editable. A SurfaceAppearance takes nothing else from a game's own
-- scripts, and goes blank when the image is destroyed, so those stay open for good.
local function upload(pixels: buffer, open: boolean): (any?, any?)
	local size = math.round(math.sqrt(buffer.len(pixels) / 4)) -- a map of one single value may be tiny
	local image = AssetService:CreateEditableImage({ Size = Vector2.new(size, size) })
	if not image then
		return nil -- this device's budget for images is spent
	end
	image:WritePixelsBuffer(Vector2.zero, Vector2.new(size, size), pixels)
	local live = Content.fromObject(image)
	if open then
		return live, image
	end
	-- A fixed copy costs far less memory than an editable one.
	local ok, result, fixed = pcall(AssetService.CreateDataModelContentAsync, AssetService, live)
	if ok and result == MADE then
		image:Destroy()
		return fixed
	end
	return live, image
end

-- Only ever used map by map, on decals.
local FLAT = { rust = true, grime = true }

-- Road maps are seen from two studs away; the rest manage with half of that.
local FULL = { asphalt = true, wear = true, puddle = true }
-- Without all of these there is no road in detail, so nothing else is begun before them.
local ROAD = { asphalt = true, line = true, puddle = true, wear = true }
local SOON = 256 -- a map to be larger than this is painted at this size first

type Set = { size: number, tried: number?, maps: { [string]: any }, skin: SurfaceAppearance, images: { any }? }
local sets: { [string]: Set } = {}

local function sizeOf(name: string): number
	return if FULL[name] then Gfx.q.texture else math.max(Gfx.q.texture // 2, 128)
end

-- The size a map is to be painted at next, or nil if there is nothing to do. In a ride a map that
-- is larger than it need be stays as it is.
local function due(name: string): number?
	local size, set = sizeOf(name), sets[name]
	if set and (set.size == size or set.tried == size or set.size > size and State.scene == "ride") then
		return nil
	end
	return if set then size else math.min(size, SOON)
end

local first: { string } = {} -- maps there are none of yet
local finer: { string } = {} -- and those that are to be painted again at another size

-- Whether this experience may make images at all, found out before any work is done.
local function allowed(): boolean
	local ok, why = pcall(function()
		local probe = AssetService:CreateEditableImage({ Size = Vector2.new(4, 4) })
		if probe then
			probe:Destroy()
		end
	end)
	if not ok then
		Paint.failed = true
		warn("Slopeline: detailed surfaces and plants are off. The owner can turn on Allow Mesh / Image APIs in Experience Settings, Security. " .. tostring(why))
	end
	return ok
end

-- Whether this device has room for a set of maps of a size, and for `spare` more maps besides. Asked
-- before they are painted, which is the slow part.
local function fits(size: number, spare: number): boolean
	local list = {}
	for k = 1, 3 + spare do
		local ok, image = pcall(AssetService.CreateEditableImage, AssetService, { Size = Vector2.new(size, size) })
		list[k] = if ok then image else nil
		if not list[k] then
			break
		end
	end
	for _, image in list do
		image:Destroy()
	end
	return #list == 3 + spare
end
local SPARE = 8 -- a finer map must leave room for as many more: about what the plants of a course need

local grumbled = false
local function make(name: string, size: number, again: boolean): Set?
	local began = os.clock()
	local pixels = Paint.render(name, size, function()
		-- Work harder behind menus, where a dropped frame costs nobody a race.
		if os.clock() - began > (if State.racing() then 0.003 else 0.007) then
			repeat
				task.wait()
			until not again or #first == 0
			began = os.clock()
		end
	end)
	local maps, images = {}, {}
	local function fail(why: any?): nil
		for _, image in images do -- half a set only takes room from the others
			image:Destroy()
		end
		if why and not grumbled then
			grumbled = true
			warn("Slopeline: a painted texture could not be used: " .. tostring(why))
		end
		return nil
	end
	for map, data in pixels do
		local ok, content, image = pcall(upload, data, not FLAT[name])
		table.insert(images, if ok then image else nil)
		if not ok or not content then
			return fail(if ok then nil else content)
		end
		maps[map] = content
		task.wait()
	end
	if FLAT[name] then
		return { size = size, maps = maps, skin = nil :: any }
	end
	local ok, skin = pcall(AssetService.CreateSurfaceAppearanceAsync, AssetService, maps)
	if not ok or not skin then
		return fail(skin)
	end
	-- An overlay hides the mesh's own colours wherever its alpha is 1: such a map must leave alpha out
	-- where the shading of the mesh is to show.
	skin.AlphaMode = if name == "asphalt" or string.sub(name, 1, 5) == "over_" then Enum.AlphaMode.Overlay else Enum.AlphaMode.Transparency
	skin.Name = name
	return { size = size, maps = maps, skin = skin, images = images }
end

local working: { [any]: boolean } = {}

local function work(queue: { string })
	working[queue] = true
	if allowed() then
		while #queue > 0 do
			local name = queue[1]
			local size, again = due(name), queue == finer
			if Gfx.q.texture > 0 and size then
				local set = if fits(size, if again then SPARE else 0) then make(name, size, again) else nil
				if again then
					sets[name].tried = size -- if there is no room for it now, the one there is will do
				end
				if set then
					local old = sets[name] and sets[name].images
					if old then
						task.delay(8, function() -- once nothing wears it any more
							for _, image in old do
								image:Destroy()
							end
						end)
					end
					sets[name] = set
					State.fire(if again then "Repainted" else "Painted", name)
				elseif not again then
					task.wait(5) -- out of memory for now; other things may let some go
				end
			end
			table.remove(queue, 1)
		end
	end
	working[queue] = false
end

local function want(name: string): Set?
	local q = Gfx.q.texture
	if q == 0 or Paint.failed then
		return nil
	end
	local set = sets[name]
	local queue = if set then finer else first
	if due(name) and not table.find(queue, name) then
		local at = #queue + 1
		if not set and ROAD[name] and at > 1 then
			at = 2 -- the one in front is being painted
			while ROAD[queue[at]] do
				at += 1
			end
		end
		table.insert(queue, at, name)
		if not working[queue] then
			task.spawn(work, queue)
		end
	end
	return set
end

-- A ready SurfaceAppearance to clone, or nil if it is not painted yet.
function Paint.skin(name: string): SurfaceAppearance?
	local set = want(name)
	return if set then set.skin else nil
end

-- Lays a map over a part, in place of the one it wears, whose tint it keeps. Everything that wears
-- a map must do this when "Repainted" names it: the old one goes blank a few seconds later.
function Paint.dress(part: Instance, name: string, tint: Color3?)
	local skin = Paint.skin(name)
	if skin then
		local old = part:FindFirstChildWhichIsA("SurfaceAppearance")
		local new = skin:Clone()
		local color = tint or old and old.Color
		if color then
			new.Color = color
		end
		if old then
			old:Destroy()
		end
		new.Parent = part
	end
end

-- The maps by themselves, for decals.
function Paint.surface(name: string): { [string]: any }?
	local set = want(name)
	return if set then set.maps else nil
end

return Paint

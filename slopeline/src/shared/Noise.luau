--!strict
--!native
-- Layered procedural noise for the land. Built on math.noise with fixed seeds,
-- so every server grows exactly the same mountains and times stay comparable.

local noise = math.noise

local Noise = {}

-- Fractal hills: each octave is half the height and about twice the detail. Roughly -1 to 1.
function Noise.fbm(x: number, z: number, seed: number, octaves: number): number
	local sum, height, total = 0, 1, 0
	for k = 1, octaves do
		sum += noise(x, z, seed + k * 7.31) * height
		total += height
		height *= 0.5
		-- Not exactly 2, or the octaves line up and the grid shows.
		x, z = x * 2.03 + 17.7, z * 2.03 - 9.2
	end
	return sum / total * 1.5
end

-- Mountain crests: folding the noise at zero turns its smooth crossings into
-- sharp ridgelines. Detail gathers on the crests and leaves the valleys calm. 0 to 1.
function Noise.ridge(x: number, z: number, seed: number, octaves: number): number
	local sum, height, total, weight = 0, 1, 0, 1
	for k = 1, octaves do
		local fold = 1 - math.min(math.abs(noise(x, z, seed + k * 5.17)) * 1.8, 1)
		fold *= fold * weight
		sum += fold * height
		total += height
		weight = math.min(fold * 2, 1)
		height *= 0.5
		x, z = x * 2.07 - 5.3, z * 2.07 + 13.1
	end
	return sum / total
end

-- Bends the coordinates themselves, so ridges wander like real ones.
function Noise.warp(x: number, z: number, scale: number, amount: number): (number, number)
	return x + noise(x / scale, z / scale, 41.3) * amount, z + noise(x / scale, z / scale, 87.9) * amount
end

return Noise

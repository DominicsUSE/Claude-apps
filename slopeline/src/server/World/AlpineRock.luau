--!nonstrict
-- Bare rock and what falls off it: cliff faces, crags, outcrops, scree, boulders; and the snow
-- the wind leaves among them.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Parent.Kit)

local V, C = Vector3.new, Color3.fromRGB
local M = Enum.Material
local part = Kit.part

local STONE, WARM = C(169, 171, 174), C(172, 167, 154)
local SNOW, TURF, OLD = C(233, 238, 243), C(112, 120, 76), C(116, 114, 80)
local REST = 0.82 -- how level the ground must be for a block to stay on it
local WIND = math.atan2(-5, 11) -- the way the flags blow: turns a drift's tail downwind

-- Faces made in art/alps/rock.py for one place each: how far down the road, and on which side.
local FACES = {
	CorniceA = { 3344, 1 }, CorniceB = { 3448, 1 }, CorniceC = { 3548, 1 }, CorniceD = { 3684, -1 },
	CorniceE = { 3792, -1 }, CorniceF = { 3896, -1 }, CorniceG = { 4004, -1 }, AcrossA = { 3344, -1 },
	AcrossB = { 3448, -1 }, AcrossC = { 3544, -1 }, QuarryA = { 4360, 1 }, QuarryB = { 4452, 1 }, QuarryC = { 4544, 1 },
	QuarryD = { 4640, 1 }, QuarryE = { 4736, 1 }, QuarryF = { 4832, 1 }, QuarryG = { 4928, 1 }, QuarryH = { 5024, 1 },
	BendA = { 7660, 1 }, BendB = { 7776, 1 }, BendC = { 7888, 1 }, BendD = { 8040, -1 }, BendE = { 8144, -1 },
	BendF = { 8248, -1 }, BendG = { 8352, -1 }, ValleyA = { 7640, -1 }, ValleyB = { 7736, -1 }, ValleyC = { 7824, -1 },
	ValleyD = { 7920, -1 }, RavineA = { 5932, 1 }, RavineB = { 6028, 1 }, FlankA = { 3620, -1 }, FlankB = { 7624, 1 },
}
-- How far out the land they cover lies, where it is not right beside the road.
local OUT = { Across = 145, Quarry = 100, Valley = 150, Ravine = 150, Flank = 75 }

-- Found by art/alps/place.py, where the slope is right and riders see it:
-- { along the road, x, z, turned, tilted, size, variant }
local CRAGS = {
	{ 452, -6039, 3758, 115, -5, 0.66, 5 }, { 500, -5959, 3696, 86, -3, 0.64, 4 }, { 524, -6002, 3686, 80, -3, 0.55, 6 },
	{ 572, -6071, 3652, 75, -7, 0.81, 3 }, { 596, -5996, 3617, 75, -4, 0.57, 3 }, { 620, -5942, 3608, 47, -4, 0.51, 1 },
	{ 668, -6052, 3566, 73, -8, 0.58, 2 }, { 740, -5856, 3516, 71, -9, 1.29, 2 }, { 812, -6002, 3435, 60, -7, 0.75, 4 },
	{ 812, -5938, 3441, 57, -2, 0.59, 1 }, { 860, -5877, 3402, 79, 1, 0.53, 6 }, { 884, -5836, 3390, 82, -0, 0.58, 6 },
	{ 908, -5913, 3361, 84, -1, 0.55, 3 }, { 980, -5984, 3280, 66, -6, 0.53, 5 }, { 980, -5928, 3291, 59, -7, 0.79, 2 },
	{ 1028, -5953, 3220, 67, -4, 0.53, 6 }, { 1052, -5855, 3232, 58, -4, 0.80, 4 }, { 1052, -5776, 3246, 45, -7, 0.83, 5 },
	{ 1100, -5878, 3170, 45, -5, 0.80, 3 }, { 1292, -5784, 2918, 84, -9, 0.55, 5 }, { 1388, -5892, 2814, 92, -10, 0.68, 6 },
	{ 1436, -5840, 2711, 110, -9, 1.10, 1 }, { 1556, -5968, 2643, 115, -5, 0.81, 2 }, { 1628, -5974, 2536, 84, -5, 0.89, 4 },
	{ 3044, -6770, 1315, -135, -8, 0.60, 2 }, { 3500, -6554, 775, -111, -3, 0.84, 3 }, { 4364, -5942, 180, 166, -5, 0.69, 5 },
	{ 4388, -6337, 209, -68, -7, 0.82, 1 }, { 4436, -6345, 157, -84, -6, 0.53, 2 }, { 5348, -5494, -340, 67, -6, 0.58, 4 },
	{ 5372, -5445, -329, 50, -9, 0.69, 1 }, { 5444, -5384, -391, 25, -7, 0.73, 2 }, { 5444, -5416, -412, 27, -8, 0.73, 3 },
	{ 5492, -5349, -432, -0, -3, 0.71, 6 }, { 5612, -5263, -513, 12, -7, 1.11, 5 }, { 5612, -5305, -557, 11, -4, 0.79, 4 },
	{ 5708, -5257, -654, 24, -10, 0.99, 3 }, { 5732, -5172, -615, 15, -8, 0.51, 1 }, { 5852, -5100, -718, 93, -7, 0.72, 4 },
	{ 6116, -5316, -1146, 118, -7, 0.61, 6 }, { 6212, -4956, -1122, 32, 1, 0.54, 3 }, { 6236, -5015, -1158, 62, -2, 0.63, 2 },
	{ 6284, -4943, -1179, 38, -8, 1.15, 1 }, { 6284, -4887, -1163, 52, -4, 1.27, 5 }, { 6308, -4840, -1186, 76, -3, 0.63, 6 },
	{ 6380, -4912, -1291, 102, -9, 1.06, 4 }, { 6404, -5223, -1377, 141, -2, 1.59, 2 }, { 7940, -5600, -2766, -165, 4, 1.03, 3 },
	{ 7964, -5668, -2837, -132, 1, 1.17, 1 }, { 8444, -5653, -3175, -47, -7, 1.15, 6 }, { 8492, -5752, -3192, -57, -5, 1.39, 4 },
	{ 8540, -5656, -3257, -45, -8, 1.01, 2 }, { 8612, -5712, -3322, -60, 2, 1.04, 5 }, { 8612, -5809, -3306, -61, -3, 1.41, 6 },
	{ 8684, -5714, -3388, -62, -7, 0.96, 1 }, { 8684, -5804, -3380, -73, 4, 0.56, 4 }, { 8732, -5831, -3412, -71, 4, 0.51, 3 },
	{ 8732, -5860, -3414, -67, 2, 0.52, 4 }, { 8780, -5746, -3468, -60, -7, 1.22, 2 }, { 8876, -5820, -3550, -65, 5, 0.93, 6 },
	{ 8876, -5903, -3527, -63, -2, 0.69, 1 }, { 8948, -5819, -3619, -56, -7, 1.14, 1 }, { 8972, -5943, -3615, -34, -7, 0.63, 4 },
	{ 8972, -5913, -3633, -45, 3, 0.52, 1 }, { 9020, -5865, -3692, -51, -7, 1.20, 5 }, { 9020, -5906, -3665, -44, 3, 0.79, 3 },
	{ 9020, -5953, -3654, -20, -4, 0.59, 2 }, { 9068, -5929, -3712, -44, -5, 0.72, 6 },
}
local OUTCROPS = {
	{ 428, -6075, 3786, 113, 11, 0.75, 3 }, { 620, -6088, 3612, 80, 10, 0.73, 2 }, { 740, -6065, 3496, 67, 11, 0.65, 4 },
	{ 860, -6032, 3391, 64, 10, 0.76, 3 }, { 884, -5977, 3363, 76, 11, 1.06, 5 }, { 932, -6011, 3322, 65, 9, 0.74, 4 },
	{ 1076, -5960, 3175, 61, 11, 0.78, 1 }, { 1124, -5950, 3119, 78, -0, 0.56, 4 }, { 1172, -5893, 3087, 66, -8, 0.90, 2 },
	{ 1220, -5940, 3025, 79, -3, 0.68, 5 }, { 1220, -5830, 3025, 81, 6, 1.36, 4 }, { 1268, -5896, 2978, 94, 1, 0.92, 1 },
	{ 1316, -5938, 2913, 83, -6, 0.73, 3 }, { 1340, -5853, 2871, 126, 7, 1.06, 5 }, { 1388, -5958, 2854, 95, -3, 0.84, 1 },
	{ 1436, -5920, 2767, 107, 4, 0.64, 4 }, { 1460, -5991, 2773, 106, 4, 0.79, 2 }, { 1556, -6012, 2656, 84, -8, 0.66, 1 },
	{ 1628, -6078, 2632, 109, -1, 0.60, 2 }, { 1700, -5969, 2462, 98, 6, 0.69, 5 }, { 2228, -6581, 2247, -51, -3, 0.96, 5 },
	{ 2324, -6534, 2104, -51, -9, 0.74, 4 }, { 2324, -6675, 2165, -45, -6, 0.60, 5 }, { 2372, -6585, 2056, -28, -7, 0.86, 5 },
	{ 2372, -6634, 2096, -79, -7, 0.74, 3 }, { 2396, -6713, 2062, -69, 1, 0.98, 1 }, { 2444, -6635, 2005, -61, -6, 0.97, 4 },
	{ 2468, -6734, 1980, -95, 6, 1.06, 5 }, { 2492, -6603, 1935, -70, -9, 0.77, 1 }, { 2540, -6665, 1872, -67, -3, 1.06, 4 },
	{ 2564, -6770, 1867, -116, 5, 1.21, 1 }, { 2588, -6614, 1832, -74, -2, 0.71, 2 }, { 2612, -6707, 1786, -113, -0, 0.58, 3 },
	{ 2636, -6626, 1774, -74, -5, 0.76, 5 }, { 2684, -6816, 1693, -77, 5, 1.06, 5 }, { 2684, -6741, 1702, -107, -2, 0.90, 2 },
	{ 2708, -6615, 1696, -88, -8, 0.89, 2 }, { 2780, -6715, 1625, -77, 5, 1.34, 4 }, { 2900, -6685, 1508, -140, -3, 1.00, 1 },
	{ 2972, -6583, 1446, -86, -5, 0.61, 1 }, { 2972, -6676, 1421, -106, -4, 0.70, 5 }, { 2996, -6623, 1417, -93, -1, 0.62, 3 },
	{ 3020, -6576, 1385, -92, 5, 0.74, 2 }, { 3044, -6636, 1365, -125, 8, 0.63, 4 }, { 3140, -6570, 1277, -90, 7, 0.73, 1 },
	{ 3236, -6578, 1170, -101, -7, 1.04, 4 }, { 4124, -6232, 456, -72, -6, 1.06, 5 }, { 4172, -6182, 404, -69, -3, 0.85, 2 },
	{ 4220, -6193, 365, -61, 2, 0.68, 4 }, { 4220, -6227, 367, -44, 6, 0.59, 1 }, { 4268, -6203, 311, -30, -2, 0.56, 3 },
	{ 4268, -6229, 329, -40, -5, 0.91, 5 }, { 4604, -6306, -62, -152, 9, 1.15, 4 }, { 4676, -6263, -145, -91, 0, 1.06, 5 },
	{ 4748, -6229, -212, -93, -7, 0.69, 2 }, { 5132, -5806, -364, 27, 1, 0.69, 4 }, { 5156, -5777, -352, -3, 1, 0.58, 2 },
	{ 5204, -5724, -377, 1, -8, 0.73, 5 }, { 5228, -5659, -324, 25, -7, 1.36, 4 }, { 5276, -5658, -421, 39, -9, 0.95, 1 },
	{ 5300, -5595, -386, 29, 2, 0.90, 2 }, { 5324, -5616, -441, 20, -2, 0.93, 5 }, { 5348, -5556, -425, 58, 4, 1.12, 3 },
	{ 5372, -5576, -470, 37, 4, 0.65, 4 }, { 5372, -5515, -388, 74, 9, 1.58, 3 }, { 5420, -5545, -512, 41, 9, 0.75, 3 },
	{ 5420, -5502, -454, 53, 7, 1.27, 1 }, { 5444, -5515, -534, 21, 6, 0.65, 2 }, { 5636, -5357, -632, 22, 7, 0.81, 5 },
	{ 5780, -5236, -722, 19, 3, 1.02, 1 }, { 5780, -5266, -746, 41, -5, 0.74, 2 }, { 5804, -5175, -705, 55, -7, 1.36, 4 },
	{ 5852, -5189, -776, 64, 0, 1.47, 3 }, { 5876, -5199, -833, 71, 10, 1.06, 5 }, { 5996, -5150, -930, 20, 8, 0.67, 4 },
	{ 6332, -4998, -1241, 64, 5, 0.78, 1 }, { 6332, -4952, -1229, 57, 4, 1.06, 5 }, { 6404, -4978, -1340, 133, 2, 0.66, 2 },
	{ 6428, -4868, -1332, 86, 3, 0.62, 3 }, { 6452, -4950, -1388, 67, -7, 0.72, 4 }, { 6452, -4877, -1377, 37, 2, 0.65, 3 },
	{ 6500, -4887, -1434, 110, 10, 0.87, 1 }, { 6524, -4921, -1447, 115, -0, 0.89, 5 }, { 6548, -4960, -1472, 78, -3, 0.57, 1 },
	{ 6548, -4866, -1478, 59, 0, 1.36, 4 }, { 6548, -4824, -1467, 85, -3, 0.70, 3 }, { 6572, -4921, -1502, 57, -0, 0.69, 2 },
	{ 6596, -4852, -1548, 123, -2, 0.86, 3 }, { 6596, -4880, -1531, 139, -2, 0.67, 5 }, { 6596, -4822, -1556, 114, -6, 0.62, 4 },
	{ 6620, -4957, -1571, 86, -8, 0.85, 5 }, { 6620, -4885, -1568, 74, -3, 0.66, 2 }, { 6644, -4918, -1580, 78, -7, 1.04, 3 },
	{ 6644, -4857, -1606, 108, 7, 0.64, 2 }, { 6668, -4911, -1633, 96, -3, 1.14, 1 }, { 6692, -4786, -1668, 86, -3, 0.86, 3 },
	{ 6716, -4956, -1656, 71, -9, 0.90, 4 }, { 6716, -4920, -1692, 65, 1, 0.90, 2 }, { 6716, -4869, -1687, 64, 2, 1.06, 5 },
	{ 6716, -4803, -1711, 47, 6, 0.61, 4 }, { 6740, -4824, -1748, 84, 7, 1.27, 1 }, { 6764, -4952, -1741, 79, -8, 0.83, 5 },
	{ 6764, -4908, -1741, 104, -7, 0.98, 3 }, { 6788, -4930, -1777, 67, 1, 0.94, 4 }, { 6788, -4878, -1802, 74, -5, 1.27, 1 },
	{ 6788, -4812, -1805, 70, 10, 0.66, 1 }, { 6812, -4826, -1849, 62, 11, 1.06, 5 }, { 6860, -4899, -1865, 60, -7, 0.90, 2 },
	{ 7100, -5397, -1847, -78, -8, 0.73, 4 }, { 7124, -5312, -1946, -38, -7, 1.07, 4 }, { 7196, -5352, -1989, -61, -4, 0.89, 2 },
	{ 7220, -5356, -2034, -19, -7, 0.72, 1 }, { 7316, -5427, -2082, -63, -7, 0.90, 3 }, { 7388, -5421, -2189, -30, -6, 0.88, 2 },
	{ 7460, -5473, -2231, -6, -9, 0.63, 4 }, { 7484, -5617, -2165, -121, -5, 1.36, 4 }, { 7508, -5554, -2240, -55, -8, 0.84, 5 },
	{ 7556, -5490, -2340, -39, -8, 0.73, 3 }, { 7556, -5610, -2259, -71, -4, 1.27, 1 }, { 7580, -5565, -2313, -21, -2, 0.70, 2 },
	{ 8444, -5552, -3191, -45, 10, 0.83, 1 }, { 8492, -5598, -3233, -15, 9, 0.58, 2 }, { 8516, -5569, -3253, -18, -2, 0.72, 3 },
	{ 8588, -5655, -3303, -55, -0, 1.26, 4 }, { 8660, -5681, -3365, -48, -2, 1.26, 1 }, { 8732, -5708, -3434, -54, -4, 0.90, 2 },
	{ 8852, -5762, -3550, -51, -6, 1.27, 1 }, { 9092, -5874, -3754, -74, -5, 1.36, 4 }, { 9116, -5911, -3773, -74, 7, 0.63, 4 },
	{ 9140, -5859, -3801, -124, -8, 0.64, 2 }, { 9140, -5985, -3767, -17, 5, 1.02, 1 }, { 9164, -5823, -3846, -57, -9, 0.58, 5 },
	{ 9164, -5942, -3798, -51, 2, 1.06, 5 }, { 9188, -5848, -3878, -39, -6, 0.70, 4 }, { 9188, -5600, -3989, -163, -7, 0.73, 2 },
	{ 9212, -5903, -3870, -8, -5, 0.56, 3 }, { 9236, -5992, -3860, -14, 4, 1.30, 4 }, { 9260, -5951, -3904, -18, -7, 1.21, 1 },
	{ 9332, -6006, -3951, -25, -8, 0.90, 2 }, { 9332, -6041, -3937, -13, -5, 0.72, 5 }, { 9380, -6061, -3991, -38, -7, 0.66, 3 },
	{ 9404, -5682, -4182, 70, -6, 0.91, 5 }, { 9524, -6109, -4109, -85, -9, 1.01, 5 }, { 9548, -5760, -4293, 170, -8, 0.56, 1 },
	{ 9596, -6135, -4187, -65, -8, 0.73, 4 }, { 9692, -5834, -4418, 108, -7, 1.05, 5 }, { 9692, -5835, -4469, 117, -5, 0.95, 4 },
	{ 9692, -5896, -4541, 149, -5, 1.12, 3 }, { 9692, -5940, -4567, 150, -2, 0.87, 4 }, { 9692, -5988, -4620, 155, -3, 0.83, 3 },
}

return function(ctx: any)
	local course, ground = ctx.course, ctx.ground
	local rng = ctx.random("AlpineRock")

	local function stone(y: number): Color3
		return STONE:Lerp(WARM, math.clamp(1 - ctx.snowAt(y) * 1.3, 0, 1))
	end

	-- What lies on ledges at a height.
	local function cover(y: number): (Color3, Enum.Material)
		local snow = ctx.snowAt(y)
		if snow > 0.5 then
			return SNOW, M.Snow
		end
		return TURF:Lerp(OLD, math.clamp(snow * 2.4 - 0.2, 0, 1)), M.Grass
	end

	-- A model with the two parts its stone and its ledges take their stuff from. `box` and
	-- `slab` also stand in for it, in studs of the model at size 1: size, then middle.
	local function rock(bucket: string, s: number, kind: string, cf: CFrame, size: number, variant: number, box: { Vector3 }, slab: { Vector3 }?): Model
		local y = cf.Y
		local m = Kit.model_of(ctx.bucket(bucket, s), kind, cf, size, ctx.snowAt(y), variant)
		part(m, box[1] * size, cf * CFrame.new(box[2] * size), stone(y), M.Rock, { name = "Face" })
		if slab then
			local color, material = cover(y)
			part(m, slab[1] * size, cf * CFrame.new(slab[2] * size), color, material, { name = "Ledge", shadow = false })
		end
		return m
	end

	for name, spot in FACES do
		local s, side = spot[1], spot[2]
		local at = Track.point(course.main, s, side * (Track.halfAt(course.main, s) + 14)).Position + V(0, 24, 0)
		Kit.model_of(ctx.bucket("Cliff", s), name, CFrame.new(at), 1, ctx.snowAt(at.Y), 1)
		local out = OUT[string.sub(name, 1, -2)] or 22
		for along = -48, 48, 16 do
			ctx.claim((ctx.beside(s + along, side, out)), if out > 22 then 26 else 18)
		end
	end

	local function boulder(s: number, p: Vector3, size: number, lean: number?): boolean
		local h, edge = ground(p.X, p.Z)
		p = V(p.X, h, p.Z)
		if edge < 8 + 4 * size or not ctx.free(p, 3.4 * size) then
			return false
		end
		ctx.claim(p, 3.4 * size)
		local up = ctx.normal(p)
		-- Mostly with the slope, and deeper in it the steeper it is.
		local top = V(0, 1, 0):Lerp(up, lean or 0.75).Unit
		local tilt = CFrame.fromMatrix(p - V(0, (0.2 + (1 - up.Y) * 6) * size, 0), top:Cross(V(0, 0, 1)).Unit, top)
		local snowy = ctx.snowAt(h) > 0.5
		rock("Boulders", s, if snowy then "BoulderSnow" else "Boulder", tilt * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0), size, rng:NextInteger(1, 8), { V(6, 4, 5.4), V(0, 1.4, 0) }, if snowy then { V(5, 0.7, 4.6), V(0, 3.5, 0) } else nil)
		if snowy and size > 0.8 then -- the wind drops its snow behind it
			local lee = p + CFrame.Angles(0, WIND, 0):VectorToWorldSpace(V(2.6 * size, 0, 0))
			Kit.model_of(ctx.bucket("Drifts", s), "Drift", CFrame.new(lee.X, ground(lee.X, lee.Z), lee.Z) * CFrame.Angles(0, WIND, 0), 0.32 * size, 1, rng:NextInteger(1, 3))
		end
		return true
	end

	-- Blocks that broke off and rolled on until the slope let them rest, the largest furthest away.
	local function fallen(s: number, foot: Vector3, down: Vector3, wide: number, count: number, size: number)
		for _ = 1, count do
			local far = rng:NextNumber()
			local p = foot + down * (4 + 34 * far) * size + down:Cross(V(0, 1, 0)) * rng:NextNumber(-0.5, 0.5) * wide
			for _ = 1, 8 do
				local n = ctx.normal(V(p.X, ground(p.X, p.Z), p.Z))
				if n.Y > REST then
					boulder(s, p, (0.35 + 0.95 * far) * rng:NextNumber(0.7, 1.25) * math.sqrt(size))
					break
				end
				p += V(n.X, 0, n.Z).Unit * rng:NextNumber(9, 15)
			end
		end
	end

	for _, spot in CRAGS do
		local s, x, z, turn, tilt, size, variant = table.unpack(spot)
		local h = ground(x, z)
		if not ctx.free(V(x, h, z), 24 * size) then
			continue
		end
		local cf = CFrame.new(x, h, z) * CFrame.Angles(0, math.rad(turn), 0)
		for _, along in { -26, 0, 26 } do
			ctx.claim((cf * CFrame.new(along * size, 0, -6 * size)).Position, 24 * size)
		end
		rock("Cliff", s, "Crag" .. string.sub("ABCDEF", variant, variant), cf * CFrame.Angles(math.rad(-tilt), 0, 0), size, 1, { V(74, 62, 24), V(0, -4, 2) }, { V(60, 3, 26), V(0, 28, 10) })
		fallen(s, (cf * CFrame.new(0, 0, -24 * size)).Position, cf.LookVector, 90 * size, 4, size)
		-- What is too small to roll piles up below the middle of it.
		local at = (cf * CFrame.new(rng:NextNumber(-20, 20) * size, 0, -46 * size)).Position
		local y, edge = ground(at.X, at.Z)
		local up = ctx.normal(V(at.X, y, at.Z))
		if edge > 12 + 20 * size and up.Y > 0.7 and up.Y < 0.94 and ctx.free(V(at.X, y, at.Z), 14 * size) then
			ctx.claim(V(at.X, y, at.Z), 16 * size)
			local back = -V(up.X, 0, up.Z).Unit
			local right = up:Cross(back).Unit
			rock("Cliff", s, "Scree", CFrame.fromMatrix(V(at.X, y, at.Z), right, up, right:Cross(up)), size * 0.9, rng:NextInteger(1, 3), { V(20, 1, 30), V(0, -0.4, 0) })
		end
	end

	for _, spot in OUTCROPS do
		local s, x, z, turn, tilt, size, variant = table.unpack(spot)
		local h = ground(x, z)
		if ctx.free(V(x, h, z), 13 * size) then
			local cf = CFrame.new(x, h, z) * CFrame.Angles(0, math.rad(turn), 0)
			for _, along in { -11, 11 } do
				ctx.claim((cf * CFrame.new(along * size, 0, 2 * size)).Position, 13 * size)
			end
			rock("Cliff", s, "Outcrop", cf * CFrame.Angles(math.rad(-tilt), 0, 0), size, variant, { V(32, 13, 14), V(0, 0, 3) }, { V(30, 1.5, 14), V(0, 7.6, 8) })
			fallen(s, (cf * CFrame.new(0, 0, -13 * size)).Position, cf.LookVector, 34 * size, rng:NextInteger(1, 3), 0.7)
		end
	end

	-- Elsewhere things come to rest where the land is hollow: the foot of a slope, a gully.
	for s = 440, course.length - 260, 30 do
		if ctx.inside(s, "tunnel", 20) then
			continue
		end
		for _, side in { -1, 1 } do
			local p, edge = ctx.beside(s + rng:NextNumber(-14, 14), side, 14 + 90 * rng:NextNumber() ^ 1.5)
			local function at(dx: number, dz: number): number
				return (ground(p.X + dx, p.Z + dz))
			end
			local hollow = (at(16, 0) + at(-16, 0) + at(0, 16) + at(0, -16)) / 4 - p.Y
			local snow, n = ctx.snowAt(p.Y), ctx.normal(p)
			if hollow < 0.8 or edge < 11 or n.Y < REST then
				continue
			end
			if snow < 0.6 and snow > 0.12 and hollow > 1.4 and rng:NextNumber() < 0.6 and edge > 16 and ctx.free(p, 9) then
				ctx.claim(p, 8)
				local right = n:Cross(V(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1)).Unit).Unit
				Kit.model_of(ctx.bucket("Drifts", s), "OldSnow", CFrame.fromMatrix(p, right, n), rng:NextNumber(0.6, 1.1), snow, rng:NextInteger(1, 3))
			else
				local size = 0.4 + rng:NextNumber() ^ 2 * 1.3
				if boulder(s, p, size) then
					for _ = 1, rng:NextInteger(0, 2) do -- and what broke off it
						local a = rng:NextNumber(0, 6.28)
						boulder(s, p + V(math.cos(a), 0, math.sin(a)) * rng:NextNumber(5, 8) * size, size * rng:NextNumber(0.25, 0.5), 0.8)
					end
				end
			end
		end
	end

	-- Drifts across the wind, on open ground beside the road in the upper part.
	for s = 60, 3200, 46 do
		for _, side in { -1, 1 } do
			local p, edge = ctx.beside(s + rng:NextNumber(-20, 20), side, rng:NextNumber(13, 34))
			if edge > 11 and not ctx.inside(s, "tunnel", 20) and ctx.normal(p).Y > 0.86 and ctx.free(p, 6) then
				Kit.model_of(ctx.bucket("Drifts", s), "Drift", CFrame.new(p) * CFrame.Angles(0, WIND + rng:NextNumber(-0.25, 0.25), 0), rng:NextNumber(0.6, 1.25), 1, rng:NextInteger(1, 3))
			end
		end
	end
end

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
	{ 476, -6073, 3749, 100, -8, 0.67, 2 }, { 500, -6014, 3704, 88, -4, 1.06, 6 }, { 548, -5919, 3647, 66, -1, 1.36, 5 },
	{ 572, -6071, 3652, 75, -7, 0.81, 3 }, { 692, -6047, 3552, 71, -8, 0.80, 1 }, { 812, -6002, 3435, 60, -7, 1.04, 4 },
	{ 884, -5836, 3390, 82, -0, 1.31, 6 }, { 956, -5915, 3299, 60, -4, 1.06, 3 }, { 980, -5984, 3280, 66, -6, 0.73, 5 },
	{ 1052, -5963, 3199, 61, -7, 0.57, 2 }, { 1100, -5877, 3157, 48, -7, 1.04, 4 }, { 1316, -5793, 2897, 85, -10, 1.37, 6 },
	{ 1436, -5840, 2711, 110, -9, 1.30, 2 }, { 1556, -5971, 2640, 117, -5, 1.05, 1 }, { 1652, -5955, 2493, 74, -9, 1.30, 2 },
	{ 3524, -6541, 749, -113, -2, 1.62, 5 }, { 3548, -6262, 1055, -128, 1, 1.48, 5 }, { 4340, -5962, 198, 171, -10, 1.31, 4 },
	{ 5084, -5811, -321, -4, -9, 0.63, 1 }, { 5372, -5445, -329, 50, -9, 1.32, 4 }, { 5468, -5388, -427, 19, -5, 1.54, 2 },
	{ 5612, -5341, -587, 22, -7, 0.98, 4 }, { 5612, -5263, -513, 12, -7, 1.30, 6 }, { 5708, -5257, -654, 24, -10, 0.99, 2 },
	{ 5732, -5416, -802, 47, -8, 0.99, 3 }, { 5804, -5367, -844, 53, -0, 0.67, 2 }, { 5828, -5080, -701, 96, -7, 1.63, 5 },
	{ 5876, -5330, -900, 46, -0, 0.73, 6 }, { 5924, -5293, -945, 57, 3, 0.71, 5 }, { 5948, -5050, -837, 69, -8, 1.38, 4 },
	{ 5996, -5264, -1000, 52, 0, 0.71, 1 }, { 6092, -5233, -1090, 75, -9, 1.06, 6 }, { 6116, -5356, -1161, 112, -3, 1.58, 3 },
	{ 6164, -5188, -1151, 60, -9, 0.82, 4 }, { 6236, -4937, -1126, 32, 4, 1.18, 6 }, { 6236, -5150, -1207, 64, -4, 0.61, 3 },
	{ 6284, -4943, -1179, 38, -8, 1.15, 1 }, { 6284, -4844, -1175, 74, -2, 1.54, 3 }, { 6308, -5133, -1261, 63, -3, 0.68, 6 },
	{ 6356, -4919, -1272, 107, -8, 1.02, 2 }, { 6404, -5124, -1360, 129, 1, 0.77, 5 }, { 6428, -5101, -1375, 127, -4, 0.54, 2 },
	{ 6428, -5206, -1397, 145, 5, 1.58, 4 }, { 7940, -5590, -2767, -171, 3, 1.02, 3 }, { 7964, -5698, -2852, -129, 4, 1.73, 6 },
	{ 8444, -5626, -3176, -40, -5, 1.06, 6 }, { 8492, -5752, -3192, -57, -5, 1.63, 4 }, { 8540, -5656, -3257, -45, -8, 1.01, 2 },
	{ 8540, -5702, -3235, -59, 5, 1.48, 3 }, { 8612, -5712, -3322, -60, 2, 1.04, 5 }, { 8612, -5809, -3306, -61, -3, 1.41, 6 },
	{ 8684, -5714, -3388, -62, -7, 0.96, 1 }, { 8780, -5746, -3468, -60, -7, 1.22, 2 }, { 8828, -5890, -3501, -62, -3, 1.62, 3 },
	{ 8876, -5820, -3550, -65, 5, 1.10, 6 }, { 8948, -5819, -3619, -56, -7, 1.14, 1 }, { 8948, -5938, -3605, -38, -6, 1.32, 4 },
	{ 9020, -5865, -3692, -51, -7, 1.20, 5 }, { 9044, -5966, -3682, -12, -6, 1.42, 6 },
}
local OUTCROPS = {
	{ 428, -6087, 3789, 100, 2, 0.58, 3 }, { 620, -6088, 3612, 80, 10, 0.73, 2 }, { 740, -6065, 3496, 67, 11, 0.76, 4 },
	{ 860, -6032, 3391, 64, 10, 0.76, 3 }, { 884, -5977, 3363, 76, 11, 1.06, 5 }, { 932, -6011, 3322, 65, 9, 0.74, 4 },
	{ 1124, -5950, 3119, 78, -0, 0.78, 4 }, { 1196, -5874, 3057, 98, -2, 0.90, 2 }, { 1220, -5940, 3025, 79, -3, 0.68, 5 },
	{ 1220, -5795, 3014, 97, 6, 1.36, 4 }, { 1268, -6050, 2988, 48, -2, 0.87, 2 }, { 1268, -5896, 2978, 94, 1, 0.92, 1 },
	{ 1316, -5938, 2913, 83, -6, 0.73, 3 }, { 1340, -5853, 2871, 126, 7, 1.06, 5 }, { 1388, -5958, 2854, 95, -3, 0.84, 1 },
	{ 1436, -5920, 2767, 107, 4, 1.23, 4 }, { 1460, -5991, 2773, 106, 4, 0.79, 2 }, { 1484, -6103, 2806, 110, -2, 1.08, 3 },
	{ 1556, -6029, 2674, 103, 9, 0.95, 4 }, { 1604, -6145, 2714, 105, 5, 0.76, 1 }, { 1628, -6078, 2632, 109, -1, 0.60, 2 },
	{ 1628, -6002, 2580, 95, 7, 1.27, 1 }, { 1676, -6095, 2583, 76, -7, 0.71, 5 }, { 1676, -6200, 2661, 136, -8, 0.90, 2 },
	{ 1724, -6121, 2520, -87, 5, 0.95, 1 }, { 1724, -6245, 2626, 162, 3, 1.16, 3 }, { 1724, -6321, 2687, 132, -2, 1.27, 1 },
	{ 2276, -6393, 2078, 14, -9, 0.92, 4 }, { 2300, -6690, 2214, -74, -7, 1.27, 1 }, { 2324, -6534, 2104, -51, -9, 0.74, 4 },
	{ 2372, -6585, 2056, -28, -7, 0.86, 5 }, { 2372, -6681, 2084, -74, -3, 0.90, 2 }, { 2444, -6635, 2005, -61, -6, 0.97, 4 },
	{ 2468, -6734, 1980, -95, 6, 1.06, 5 }, { 2492, -6603, 1935, -70, -9, 0.77, 1 }, { 2540, -6676, 1871, -68, -0, 1.35, 3 },
	{ 2588, -6614, 1832, -74, -2, 0.71, 2 }, { 2612, -6768, 1783, -94, -2, 1.27, 1 }, { 2636, -6626, 1774, -74, -5, 0.76, 5 },
	{ 2684, -6450, 1751, -113, -5, 1.12, 4 }, { 2708, -6615, 1696, -88, -8, 0.89, 2 }, { 2780, -6715, 1625, -77, 5, 1.34, 4 },
	{ 2900, -6690, 1491, -133, -5, 0.90, 2 }, { 2972, -6583, 1446, -86, -5, 0.61, 1 }, { 2972, -6769, 1414, -151, 9, 1.58, 3 },
	{ 2996, -6636, 1410, -91, 8, 1.07, 3 }, { 3020, -6576, 1385, -92, 5, 0.74, 2 }, { 3092, -6627, 1314, -80, 8, 1.07, 4 },
	{ 3140, -6570, 1277, -90, 7, 0.73, 1 }, { 3236, -6578, 1170, -101, -7, 1.04, 4 }, { 3284, -6554, 1122, -31, -2, 0.83, 5 },
	{ 4028, -5997, 532, -127, -4, 0.90, 2 }, { 4028, -5931, 528, -114, -1, 1.36, 4 }, { 4076, -6236, 503, -67, -7, 1.06, 5 },
	{ 4124, -6264, 457, -91, 5, 0.90, 2 }, { 4148, -6217, 432, -112, -2, 0.93, 3 }, { 4172, -6182, 404, -69, -3, 0.85, 2 },
	{ 4220, -6193, 365, -61, 2, 0.68, 4 }, { 4244, -6234, 358, -39, -0, 1.08, 1 }, { 4268, -6203, 311, -30, -2, 0.56, 3 },
	{ 4316, -6004, 234, -134, 4, 1.58, 3 }, { 4388, -6407, 221, 15, -2, 1.58, 3 }, { 4604, -6306, -62, -152, 9, 1.36, 4 },
	{ 4628, -6191, -66, 68, 7, 0.66, 3 }, { 4676, -6263, -145, -91, 0, 1.06, 5 }, { 4748, -6229, -212, -93, -7, 0.90, 2 },
	{ 5132, -5791, -369, 20, 2, 0.81, 1 }, { 5132, -5787, -329, -18, -7, 0.90, 2 }, { 5228, -5659, -324, 25, -7, 1.06, 5 },
	{ 5252, -5599, -264, 58, -3, 1.27, 1 }, { 5276, -5658, -421, 39, -9, 0.95, 1 }, { 5300, -5578, -328, 73, -7, 1.36, 4 },
	{ 5324, -5616, -441, 20, -2, 0.93, 4 }, { 5324, -5582, -386, 29, 8, 0.90, 2 }, { 5372, -5576, -470, 37, 4, 0.77, 5 },
	{ 5372, -5560, -433, 49, 1, 0.98, 1 }, { 5372, -5515, -388, 74, 9, 1.58, 3 }, { 5396, -5562, -505, 37, 1, 0.57, 3 },
	{ 5420, -5502, -454, 53, 7, 1.27, 1 }, { 5444, -5518, -525, 21, 7, 0.90, 2 }, { 5540, -5446, -572, -39, -6, 0.82, 1 },
	{ 5636, -5357, -632, 22, 7, 1.06, 5 }, { 5780, -5236, -722, 19, 3, 1.27, 1 }, { 5804, -5175, -705, 55, -7, 1.36, 4 },
	{ 5852, -5189, -776, 64, 0, 1.47, 3 }, { 5852, -5366, -891, 18, -6, 1.58, 3 }, { 5876, -5199, -833, 71, 10, 1.06, 5 },
	{ 5924, -5142, -837, 22, -5, 1.27, 1 }, { 5948, -5166, -892, 60, 6, 0.90, 2 }, { 6212, -5175, -1190, 74, 6, 1.43, 3 },
	{ 6332, -4987, -1251, 88, 6, 1.04, 4 }, { 6380, -4994, -1305, 161, 11, 0.70, 3 }, { 6380, -4951, -1303, 124, 11, 1.06, 5 },
	{ 6404, -4978, -1340, 133, 2, 0.78, 2 }, { 6428, -4868, -1332, 86, 3, 1.27, 1 }, { 6452, -5107, -1404, 140, 6, 0.90, 2 },
	{ 6476, -5085, -1436, 75, -8, 0.99, 3 }, { 6476, -4934, -1388, 59, -2, 1.02, 4 }, { 6500, -5130, -1459, 81, -2, 1.06, 5 },
	{ 6500, -4777, -1415, 103, -6, 0.90, 2 }, { 6524, -4921, -1447, 115, -0, 1.05, 5 }, { 6548, -4960, -1472, 78, -3, 0.92, 1 },
	{ 6572, -4921, -1502, 57, -0, 0.90, 2 }, { 6572, -4875, -1503, 37, 11, 1.25, 4 }, { 6596, -4814, -1552, 104, -5, 1.27, 1 },
	{ 6620, -4957, -1571, 86, -8, 0.85, 5 }, { 6644, -4918, -1580, 78, -7, 1.04, 3 }, { 6644, -5102, -1577, 68, -6, 1.01, 5 },
	{ 6644, -4849, -1605, 116, 5, 1.06, 5 }, { 6644, -4787, -1622, 91, -2, 1.58, 3 }, { 6668, -4911, -1633, 96, -3, 1.14, 1 },
	{ 6716, -4956, -1656, 71, -9, 0.90, 4 }, { 6716, -4920, -1692, 65, 1, 0.90, 2 }, { 6716, -4869, -1687, 64, 2, 1.06, 5 },
	{ 6740, -4824, -1748, 84, 7, 1.27, 1 }, { 6764, -4952, -1741, 79, -8, 0.97, 5 }, { 6764, -4908, -1741, 104, -7, 1.15, 3 },
	{ 6812, -4933, -1794, 59, 1, 1.17, 4 }, { 6812, -4868, -1811, 78, 1, 1.06, 5 }, { 6860, -4899, -1865, 60, -7, 0.90, 2 },
	{ 6884, -4861, -1934, 67, 2, 1.36, 4 }, { 7124, -5312, -1946, -38, -7, 1.07, 4 }, { 7148, -5111, -2101, 25, -8, 1.15, 4 },
	{ 7244, -5361, -2043, -22, -9, 1.28, 3 }, { 7292, -5417, -2064, -19, -5, 1.06, 5 }, { 7388, -5421, -2189, -30, -6, 0.88, 2 },
	{ 7484, -5617, -2165, -121, -5, 1.06, 5 }, { 7556, -5490, -2340, -39, -8, 0.73, 3 }, { 7556, -5610, -2259, -71, -4, 1.27, 1 },
	{ 8444, -5535, -3196, -51, 5, 0.68, 4 }, { 8444, -5572, -3180, -38, 7, 0.98, 3 }, { 8468, -5547, -3224, -52, 5, 0.59, 1 },
	{ 8516, -5569, -3253, -18, -2, 0.72, 2 }, { 8540, -5614, -3259, 5, 5, 0.92, 5 }, { 8540, -5412, -3353, -82, 3, 1.06, 5 },
	{ 8588, -5655, -3303, -55, -0, 1.26, 3 }, { 8660, -5681, -3365, -48, -2, 1.26, 1 }, { 8732, -5708, -3434, -54, -4, 0.90, 2 },
	{ 8852, -5762, -3550, -51, -6, 1.27, 1 }, { 9092, -5874, -3754, -74, -5, 1.36, 3 }, { 9164, -5823, -3846, -57, -9, 0.58, 5 },
	{ 9164, -5942, -3798, -51, 2, 1.36, 4 }, { 9188, -5848, -3878, -39, -6, 0.70, 4 }, { 9236, -5892, -3905, -2, -7, 1.05, 3 },
	{ 9236, -5992, -3860, -14, 4, 1.06, 5 }, { 9260, -5951, -3904, -18, -7, 1.21, 1 }, { 9332, -6022, -3955, -23, -8, 1.36, 4 },
	{ 9500, -6110, -4094, -88, -9, 1.06, 5 }, { 9692, -5841, -4455, 102, -9, 1.36, 4 }, { 9692, -5959, -4566, 167, -9, 1.58, 3 },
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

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
local SNOW, TURF, OLD = C(233, 238, 243), C(112, 120, 76), C(128, 122, 84)
local REST = 0.82 -- how level the ground must be for a block to stay on it
local WIND = math.atan2(-5, 11) -- the way the flags blow: turns a drift's tail downwind

-- Faces made in art/alps/rock.py for one place each: how far down the road, and on which side.
local FACES = {
	CorniceA = { { 3344, 1 }, { 3448, 1 } },
	CorniceB = { { 3548, 1 }, { 3684, -1 } },
	CorniceC = { { 3792, -1 }, { 3896, -1 } },
	CorniceD = { { 4004, -1 } },
	AcrossA = { { 3344, -1 }, { 3448, -1 } },
	AcrossB = { { 3544, -1 } },
	QuarryA = { { 4360, 1 }, { 4452, 1 } },
	QuarryB = { { 4544, 1 }, { 4640, 1 } },
	QuarryC = { { 4736, 1 }, { 4832, 1 } },
	QuarryD = { { 4928, 1 }, { 5024, 1 } },
	BendA = { { 7660, 1 }, { 7776, 1 } },
	BendB = { { 7888, 1 }, { 8040, -1 } },
	BendC = { { 8144, -1 }, { 8248, -1 } },
	BendD = { { 8352, -1 } },
	ValleyA = { { 7640, -1 }, { 7736, -1 } },
	ValleyB = { { 7824, -1 }, { 7920, -1 } },
	FlankA = { { 3620, -1 } },
	FlankB = { { 7624, 1 } },
}
-- How far out the land they cover lies, where it is not right beside the road.
local OUT = { Across = 145, Quarry = 100, Valley = 150, Flank = 75 }

-- Found by art/alps/place.py, where the slope is right and riders see it:
-- { along the road, x, z, turned, tilted, size, variant }
local CRAGS = {
	{ 476, -6036, 3733, 103, -8, 0.89, 4 }, { 644, -6021, 3579, 76, -9, 1.03, 2 }, { 764, -6045, 3473, 69, -7, 0.73, 1 },
	{ 836, -5935, 3426, 58, 1, 1.50, 3 }, { 860, -6020, 3383, 65, -10, 0.67, 2 }, { 980, -5984, 3280, 65, -9, 0.72, 4 },
	{ 1028, -5820, 3246, 55, -5, 1.65, 2 }, { 1052, -5925, 3201, 61, -3, 0.88, 3 }, { 1172, -5891, 3090, 89, -1, 0.89, 1 },
	{ 1244, -5928, 3001, 86, -8, 0.77, 2 }, { 1268, -5848, 2964, 100, 1, 1.18, 3 }, { 1292, -5745, 2900, 108, -7, 1.31, 4 },
	{ 1340, -5925, 2894, 96, -7, 0.73, 1 }, { 1436, -5961, 2799, 106, -9, 0.85, 2 }, { 1436, -5844, 2726, 97, -2, 1.72, 3 },
	{ 1508, -5975, 2683, 111, -9, 0.99, 4 }, { 1628, -5984, 2535, 92, -5, 1.29, 3 }, { 2276, -6685, 2243, -68, -7, 1.32, 2 },
	{ 2540, -6756, 1878, -95, -7, 1.20, 3 }, { 2732, -6785, 1651, -71, -8, 1.29, 2 }, { 2996, -6734, 1382, -89, -5, 1.38, 1 },
	{ 3212, -6572, 1202, -91, -7, 0.78, 1 }, { 3212, -6624, 1179, -95, -7, 1.10, 3 }, { 3212, -6698, 1157, -100, -6, 1.41, 2 },
	{ 3308, -6733, 1037, -86, 5, 1.60, 4 }, { 3596, -6453, 687, -177, 2, 1.48, 2 }, { 4052, -6249, 521, -49, -7, 1.05, 2 },
	{ 5084, -5811, -321, -11, -8, 0.64, 1 }, { 5276, -5559, -269, 34, 3, 1.37, 3 }, { 5300, -5568, -336, 39, -5, 1.54, 4 },
	{ 5396, -5441, -367, 46, 4, 1.39, 1 }, { 5444, -5482, -491, 55, -10, 1.02, 4 }, { 5444, -5444, -444, 70, -4, 1.48, 3 },
	{ 5492, -5349, -432, 25, -2, 1.37, 4 }, { 5516, -5447, -569, 7, -8, 0.58, 2 }, { 5540, -5392, -551, 11, 4, 0.96, 3 },
	{ 5588, -5378, -593, 10, -0, 0.79, 3 }, { 5612, -5389, -621, 1, -7, 0.53, 1 }, { 5612, -5269, -527, 21, 5, 1.37, 1 },
	{ 5660, -5341, -652, 39, -6, 0.77, 4 }, { 5684, -5246, -622, 39, -3, 1.21, 3 }, { 5684, -5438, -754, 43, -0, 0.52, 4 },
	{ 5684, -5193, -598, 39, 4, 1.37, 1 }, { 5708, -5277, -670, 39, -4, 1.09, 2 }, { 5756, -5272, -730, 46, -9, 0.78, 1 },
	{ 5756, -5200, -693, 34, 1, 1.28, 2 }, { 5756, -5476, -869, 39, -8, 1.50, 2 }, { 5780, -5380, -823, 46, 0, 0.58, 3 },
	{ 5852, -5212, -797, 46, -10, 0.82, 3 }, { 5852, -5099, -750, 54, 5, 1.38, 3 }, { 5852, -5327, -886, 52, -0, 0.55, 4 },
	{ 5924, -5097, -821, 65, -4, 1.04, 2 }, { 5948, -5115, -870, 50, -8, 0.95, 4 }, { 5948, -5282, -959, 53, -4, 0.58, 2 },
	{ 5972, -4979, -849, 48, 9, 1.67, 3 }, { 6020, -5015, -899, 53, -7, 1.52, 1 }, { 6020, -5247, -1017, 55, -4, 0.62, 1 },
	{ 6092, -5205, -1085, 58, -3, 0.59, 2 }, { 6140, -5183, -1121, 60, -2, 0.50, 4 }, { 6188, -5168, -1156, 61, -3, 0.52, 3 },
	{ 6236, -4889, -1112, 90, 9, 1.56, 3 }, { 6236, -5151, -1195, 65, -4, 0.56, 4 }, { 6260, -4935, -1144, 88, -3, 1.14, 4 },
	{ 6308, -4959, -1210, 83, -4, 1.13, 2 }, { 6308, -5133, -1261, 62, -6, 0.68, 4 }, { 6380, -4976, -1291, 110, -6, 0.67, 3 },
	{ 6380, -4840, -1283, 113, -4, 1.45, 2 }, { 6404, -5207, -1387, 140, -7, 1.45, 2 }, { 6428, -4965, -1347, 111, -8, 0.60, 4 },
	{ 6428, -5113, -1379, 128, -7, 0.78, 1 }, { 6500, -4791, -1420, 67, -9, 1.52, 1 }, { 6596, -4812, -1531, 74, -10, 1.45, 4 },
	{ 6596, -4750, -1570, 87, -2, 1.29, 3 }, { 6716, -4852, -1709, 110, -4, 1.44, 2 }, { 7580, -5325, -2467, -135, 2, 1.10, 2 },
	{ 7892, -5743, -2745, -120, 1, 1.53, 2 }, { 7940, -5607, -2759, -169, 6, 1.10, 3 }, { 7964, -5668, -2837, -130, 1, 1.62, 1 },
	{ 8420, -5601, -3173, -47, 0, 1.19, 2 }, { 8468, -5583, -3222, -29, -10, 0.76, 1 }, { 8540, -5624, -3269, -45, -6, 0.85, 3 },
	{ 8540, -5726, -3249, -79, 4, 1.56, 4 }, { 8660, -5798, -3364, -51, 0, 1.55, 1 }, { 8876, -5782, -3559, -62, 8, 1.13, 2 },
	{ 8876, -5867, -3546, -49, -4, 1.31, 3 }, { 8972, -5836, -3651, -62, 8, 1.27, 4 }, { 9068, -5842, -3739, -59, -10, 1.03, 3 },
	{ 9188, -5977, -3809, -24, -1, 1.43, 4 },
}
local OUTCROPS = {
	{ 428, -6083, 3797, 91, -1, 0.73, 1 }, { 428, -6177, 3803, 87, -5, 0.57, 5 }, { 500, -6087, 3726, 88, 2, 0.77, 2 },
	{ 500, -6185, 3718, 83, -1, 0.58, 3 }, { 548, -6186, 3672, 80, -1, 0.60, 5 }, { 572, -6085, 3652, 87, 11, 0.79, 4 },
	{ 572, -6029, 3653, 101, 4, 1.06, 5 }, { 668, -6063, 3572, 76, 10, 0.91, 3 }, { 764, -6002, 3489, 82, 8, 1.06, 5 },
	{ 908, -5977, 3354, 67, 10, 1.00, 5 }, { 1004, -5986, 3240, 63, 9, 0.66, 3 }, { 1076, -5970, 3186, 67, 7, 0.62, 5 },
	{ 1124, -5956, 3126, 73, 10, 0.57, 1 }, { 1148, -6042, 3089, 75, 2, 0.61, 4 }, { 1220, -6038, 3037, 75, 5, 0.71, 5 },
	{ 1292, -6036, 2959, 87, -4, 0.57, 2 }, { 1292, -5938, 2940, 91, 11, 0.91, 3 }, { 1340, -6047, 2911, 87, -4, 0.66, 5 },
	{ 1364, -5938, 2860, 103, 11, 0.90, 2 }, { 1436, -5920, 2767, 131, 10, 1.32, 3 }, { 1484, -6090, 2807, 110, -1, 0.85, 3 },
	{ 1508, -6008, 2736, 108, 10, 0.79, 5 }, { 1580, -6048, 2673, 111, 8, 0.67, 3 }, { 1580, -6155, 2739, 124, -6, 1.15, 4 },
	{ 1604, -6027, 2615, 96, 7, 0.98, 1 }, { 1628, -6078, 2632, 110, 1, 0.60, 2 }, { 1676, -6095, 2583, 113, 7, 0.71, 5 },
	{ 1700, -6120, 2552, -136, -4, 0.78, 3 }, { 1724, -6245, 2626, 162, 3, 0.90, 2 }, { 2252, -6369, 2079, 13, -9, 1.27, 1 },
	{ 2252, -6537, 2175, -53, 4, 0.90, 2 }, { 2324, -6534, 2104, -53, -9, 0.74, 4 }, { 2396, -6585, 2029, -41, -5, 0.90, 2 },
	{ 2468, -6609, 1960, -58, -7, 0.93, 3 }, { 2564, -6702, 1864, -115, -7, 1.06, 5 }, { 2660, -6616, 1754, -79, -8, 0.83, 1 },
	{ 2804, -6730, 1585, -115, 6, 0.90, 2 }, { 2852, -6600, 1556, -87, -9, 0.87, 2 }, { 2900, -6654, 1508, -73, -2, 1.08, 3 },
	{ 2924, -6450, 1509, -73, -5, 1.12, 3 }, { 2972, -6583, 1446, -87, -3, 0.72, 1 }, { 2996, -6678, 1402, -67, 5, 0.90, 2 },
	{ 3020, -6474, 1410, -67, -7, 0.69, 2 }, { 3020, -6595, 1386, -94, 5, 0.77, 4 }, { 3020, -6393, 1421, -50, -2, 1.06, 5 },
	{ 3068, -6474, 1347, -84, -2, 0.56, 3 }, { 3092, -6571, 1329, -87, 4, 0.73, 5 }, { 3116, -6635, 1295, -140, 2, 1.21, 3 },
	{ 3164, -6560, 1250, -93, 11, 0.69, 1 }, { 3236, -6550, 1168, -83, 9, 0.58, 3 }, { 4028, -6045, 545, -114, 4, 0.90, 2 },
	{ 4076, -6166, 501, -69, -2, 0.68, 3 }, { 4100, -6207, 490, -62, 10, 0.90, 2 }, { 4100, -5987, 469, -139, -7, 1.24, 1 },
	{ 4124, -6174, 457, -66, -7, 0.89, 1 }, { 4148, -6219, 438, -78, 8, 1.06, 5 }, { 4172, -6182, 404, -67, -9, 0.85, 4 },
	{ 4220, -6229, 378, -65, 9, 1.05, 3 }, { 4244, -6198, 348, -59, -9, 0.86, 2 }, { 4268, -6083, 286, 168, -1, 0.82, 4 },
	{ 4292, -6229, 307, 11, 5, 1.03, 1 }, { 4316, -6218, 274, 43, 3, 0.62, 5 }, { 5132, -5795, -346, -3, 10, 1.08, 3 },
	{ 5132, -5849, -451, 32, -8, 0.65, 5 }, { 5156, -5841, -488, 23, -2, 1.01, 1 }, { 5180, -5765, -381, 23, 1, 0.72, 4 },
	{ 5204, -5731, -401, 18, -1, 0.72, 2 }, { 5204, -5697, -326, 49, -3, 0.90, 2 }, { 5204, -5670, -283, 34, 10, 1.36, 4 },
	{ 5228, -5691, -387, 23, 9, 0.90, 2 }, { 5252, -5696, -418, 19, 1, 0.65, 1 }, { 5276, -5658, -421, 25, 10, 0.97, 5 },
	{ 5276, -5713, -522, 4, -8, 0.65, 4 }, { 5300, -5734, -560, 14, -8, 1.10, 3 }, { 5324, -5628, -457, 27, 7, 0.71, 3 },
	{ 5324, -5680, -541, 12, -6, 0.63, 5 }, { 5324, -5597, -435, 23, -1, 0.90, 2 }, { 5348, -5600, -478, 26, 7, 0.62, 4 },
	{ 5372, -5654, -561, 16, -5, 0.77, 1 }, { 5372, -5563, -468, 30, 4, 0.92, 1 }, { 5372, -5536, -409, 45, 9, 1.36, 4 },
	{ 5396, -5618, -580, 18, 1, 0.59, 2 }, { 5420, -5550, -509, 31, 8, 0.78, 5 }, { 5444, -5523, -529, 34, 9, 0.68, 3 },
	{ 5444, -5595, -598, 25, 4, 0.66, 4 }, { 5492, -5479, -560, 30, 11, 0.70, 2 }, { 5492, -5549, -638, 29, 5, 0.59, 5 },
	{ 5756, -5406, -809, 34, 10, 1.02, 4 }, { 5804, -5213, -761, 43, 7, 1.06, 5 }, { 5804, -5370, -854, 48, 11, 0.90, 2 },
	{ 5876, -5139, -797, 39, -5, 1.18, 3 }, { 5876, -5337, -910, 52, 5, 1.36, 4 }, { 5900, -5149, -840, 32, 11, 1.12, 1 },
	{ 5972, -5129, -911, 52, 9, 1.24, 4 }, { 5972, -5280, -995, 49, 3, 1.06, 5 }, { 6020, -5130, -959, 52, 11, 1.09, 3 },
	{ 6116, -5209, -1111, 56, 3, 1.06, 5 }, { 6188, -5191, -1160, 47, -1, 0.90, 2 }, { 6260, -5011, -1174, 69, 1, 0.90, 2 },
	{ 6260, -5151, -1237, 56, -2, 1.16, 3 }, { 6332, -5127, -1291, 66, 4, 1.06, 5 }, { 6332, -4998, -1241, 67, 5, 1.27, 1 },
	{ 6476, -4971, -1409, 76, 8, 0.82, 5 }, { 6476, -5075, -1422, 102, -6, 0.67, 1 }, { 6500, -5075, -1461, 65, -5, 0.90, 4 },
	{ 6524, -4921, -1447, 68, 5, 0.90, 2 }, { 6548, -4960, -1472, 75, 6, 0.78, 1 }, { 6572, -4957, -1511, 76, 1, 0.71, 3 },
	{ 6572, -5057, -1516, 68, -6, 0.65, 2 }, { 6596, -4958, -1547, 80, 0, 0.66, 4 }, { 6596, -4929, -1540, 77, 9, 0.93, 3 },
	{ 6644, -4952, -1584, 84, 0, 0.79, 2 }, { 6644, -5104, -1566, 115, 2, 1.08, 1 }, { 6668, -4962, -1624, 81, -6, 0.65, 1 },
	{ 6692, -4930, -1641, 76, -8, 0.89, 5 }, { 6716, -4970, -1661, 87, -8, 0.64, 3 }, { 6764, -4974, -1706, 95, -8, 0.73, 2 },
	{ 6764, -4921, -1748, 131, 8, 1.15, 1 }, { 6788, -4993, -1742, 92, -7, 0.63, 4 }, { 6836, -4993, -1795, 92, -6, 1.02, 5 },
	{ 6860, -4974, -1849, 84, -5, 1.06, 3 }, { 6908, -5196, -1763, -10, 3, 1.09, 3 }, { 7100, -5250, -1955, -24, -8, 0.74, 5 },
	{ 7196, -5362, -1992, -43, 5, 1.28, 4 }, { 7340, -5400, -2141, -36, -1, 0.93, 5 }, { 7388, -5428, -2179, -50, -6, 0.94, 1 },
	{ 7436, -5453, -2226, -37, -7, 0.99, 4 }, { 7532, -5531, -2291, -59, -8, 1.06, 5 }, { 7556, -5383, -2407, -137, -0, 1.00, 1 },
	{ 7580, -5514, -2345, 30, 2, 0.82, 2 }, { 7604, -5513, -2376, 61, -5, 0.58, 3 }, { 7940, -5552, -2740, 121, 4, 0.71, 2 },
	{ 8372, -5420, -3161, -72, -6, 0.63, 2 }, { 8396, -5424, -3191, -54, -1, 0.64, 1 }, { 8444, -5535, -3196, -55, 10, 0.68, 4 },
	{ 8468, -5447, -3269, -74, -8, 0.78, 3 }, { 8492, -5562, -3244, -27, 0, 0.71, 5 }, { 8516, -5426, -3317, -96, 3, 0.90, 2 },
	{ 8828, -5741, -3531, -57, 2, 1.27, 4 }, { 9116, -5852, -3780, -92, 5, 1.06, 5 }, { 9164, -5849, -3834, -77, -1, 0.91, 1 },
	{ 9188, -5838, -3868, -54, -7, 0.73, 3 }, { 9212, -5859, -3896, -34, -6, 0.70, 4 }, { 9236, -5913, -3897, -2, -1, 0.90, 2 },
	{ 9308, -5986, -3950, -45, -0, 1.27, 1 }, { 9548, -6066, -4175, -92, -5, 1.06, 5 }, { 9644, -5803, -4392, 142, -7, 1.06, 5 },
	{ 9692, -6033, -4459, -158, -7, 1.13, 1 }, { 9692, -5959, -4499, -155, -1, 0.90, 2 }, { 9692, -6089, -4472, 171, -6, 1.15, 4 },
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

	for name, spots in FACES do
		for variant, spot in spots do
			local s, side = spot[1], spot[2]
			local at = Track.point(course.main, s, side * (Track.halfAt(course.main, s) + 14)).Position + V(0, 24, 0)
			Kit.model_of(ctx.bucket("Cliff", s), name, CFrame.new(at), 1, ctx.snowAt(at.Y), variant)
			local out = OUT[string.sub(name, 1, -2)] or 22
			for along = -48, 48, 16 do
				ctx.claim((ctx.beside(s + along, side, out)), if out > 22 then 26 else 18)
			end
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
		rock("Cliff", s, if variant > 2 then "CragB" else "CragA", cf * CFrame.Angles(math.rad(-tilt), 0, 0), size, (variant - 1) % 2 + 1, { V(74, 62, 24), V(0, -4, 2) }, { V(60, 3, 26), V(0, 28, 10) })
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

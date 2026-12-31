--!nonstrict
-- The forest: where trees stand, and what lies under them. The mix, the spacing and the age of
-- the wood follow the road down from the last spruces under the pass to the orchards of the
-- valley. Close to the road every tree stands for itself; further off seven share a model.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Noise = require(Shared.Noise)
local Kit = require(script.Parent.Parent.Kit)
local Common = require(script.Parent.Common)

local V, rgb = Vector3.new, Color3.fromRGB
local M = Enum.Material
local part = Kit.part

-- What each variant of a model measures, for its stand-in and the room it needs:
-- { height, foot of its crown, reach of its boughs, thickness of its trunk }
local TREES: { [string]: any } = {
	Spruce = { look = "tiers", color = rgb(58, 80, 60), { 72, 27, 9, 1.15 }, { 62, 7, 10, 1.2 }, { 55, 4, 6.5, 0.95 }, { 27, 1.5, 6, 0.5 }, { 69, 21, 11, 1.75 } },
	Fir = { look = "tiers", color = rgb(52, 74, 60), { 68, 22, 10, 1.35 }, { 56, 8, 10, 1.2 }, { 34, 2, 8, 0.7 } },
	Larch = { look = "tiers", color = rgb(116, 133, 80), bare = rgb(128, 117, 106), { 64, 20, 10, 1.25 }, { 52, 8, 10, 1.1 }, { 28, 3, 6.5, 0.5 }, { 50, 14, 12, 1.9 } },
	StonePine = { look = "tiers", color = rgb(56, 78, 62), { 41, 5, 9, 1.35 }, { 31, 1.5, 7, 0.95 }, { 48, 23, 9.5, 1, look = "balls" }, { 36, 13, 9.5, 1, look = "balls" } },
	WindSpruce = { look = "tiers", color = rgb(58, 80, 60), { 22, 1, 7.5, 0.7 }, { 16.5, 1, 7, 0.62 }, { 9, 0.5, 6.2, 0.45 } },
	MountainPine = { look = "bush", color = rgb(60, 84, 60), { 4, 0, 6.5, 0 }, { 4.7, 0, 9, 0 }, { 2.9, 0, 5, 0 } },
	Maple = { look = "balls", color = rgb(98, 118, 68), { 48, 11, 20, 1.75 }, { 38, 9, 14, 1.1 } },
	Beech = { look = "balls", color = rgb(104, 128, 70), { 57, 19, 14, 1.3 }, { 47, 8, 13, 1.1 }, { 26, 4, 7.5, 0.55 } },
	Birch = { look = "balls", color = rgb(116, 136, 78), { 46, 12, 9.5, 0.56 }, { 35, 7, 8, 0.42 } },
	Rowan = { look = "balls", color = rgb(90, 112, 66), { 22, 6, 7.5, 0.34 }, { 14, 1.5, 7, 0.22 } },
}
TREES.SpruceLoaded, TREES.LarchDusted, TREES.StonePineLoaded, TREES.MountainPineLoaded = TREES.Spruce, TREES.Larch, TREES.StonePine, TREES.MountainPine

local SNOW, BARK, PALE = rgb(230, 236, 242), rgb(106, 93, 82), rgb(214, 208, 196)

-- Where the seven trees of a stand are, two ways, as printed by `art/alps/trees.py layouts`: x, z, scale.
-- Each way is made for five steepnesses of ground, rising toward +Z.
local LAYOUTS = {
	{ { -2.7, -1.7, 0.99 }, { 3.4, 13.8, 0.88 }, { 16.9, -0.6, 0.85 }, { 8.9, -11.8, 0.97 }, { -7.4, -13.3, 0.96 }, { -18.6, 1.1, 0.82 }, { -6.8, 12.9, 0.88 } },
	{ { 2.4, -1.4, 0.93 }, { 7.4, 16.9, 1.01 }, { 12.4, 1.5, 0.88 }, { 6.2, -10.2, 1.05 }, { -7.2, -13, 0.82 }, { -16.8, -0.1, 1.06 }, { -6.9, 15, 0.96 } },
}
local SLOPES = { 0, 0.35, 0.7, 1.05, 1.4 }

-- The woods down the road: from, to, how full close to the road and further off, the species
-- close by with their shares, and the kinds of stand behind them. Broadleaf begins at the alm.
local WOODS = {
	{ 0, 400, 0.05, 0.6, { Larch = 2, StonePine = 3, Spruce = 2 }, { "SpruceStand" } },
	{ 400, 520, 0.55, 0.95, { Spruce = 8, StonePine = 1, Larch = 1 }, { "SpruceStand" } },
	{ 520, 1500, 1, 1, { Spruce = 18, StonePine = 1, Larch = 1 }, { "SpruceStand" } },
	{ 1500, 1690, 0.4, 0.8, { Spruce = 6, Larch = 2, StonePine = 1 }, { "SpruceStand" } },
	{ 1690, 2230, 0.25, 0.6, { Spruce = 5, StonePine = 2 }, { "SpruceStand" } },
	{ 2230, 3180, 0.6, 0.9, { Larch = 16, Spruce = 5, StonePine = 1 }, { "LarchStand" } },
	{ 3180, 4180, 0.12, 0.3, { Larch = 1, StonePine = 4, WindSpruce = 4 }, { "LarchStand" } },
	{ 4180, 5200, 0.11, 0.3, { Larch = 2, StonePine = 4, WindSpruce = 5 }, { "LarchStand" } },
	{ 5200, 5500, 0.08, 0.25, { StonePine = 2, WindSpruce = 4 }, { "SpruceStand" } },
	{ 5500, 6500, 0.32, 0.7, { Spruce = 4, Fir = 3, StonePine = 2, Larch = 1 }, { "SpruceStand" } },
	{ 6500, 7540, 0.024, 0.5, { Larch = 5, Maple = 2, Birch = 1 }, { "SpruceStand", "LarchStand" } },
	{ 7540, 8420, 0.7, 1, { Beech = 6, Spruce = 4, Fir = 4, Maple = 1, Birch = 1, Rowan = 1 }, { "MixedStand" } },
	{ 8420, 9200, 0.07, 0.8, { Maple = 3, Beech = 2, Birch = 2, Rowan = 2 }, { "MixedStand" } },
	{ 9200, 9720, 0.05, 0.8, { Maple = 2, Birch = 1, Rowan = 1 }, { "MixedStand" } },
}

-- The tree a farm keeps by its house: place on the course, side, studs from the road, kind.
local HOMES = {
	{ 6996, 1, 60, "Maple", 1 }, { 6938, 1, 40, "Rowan", 1 }, { 7300, -1, 62, "Maple", 2 }, { 7446, 1, 62, "Maple", 1 }, { 7398, 1, 26, "Birch", 2 },
	{ 7106, -1, 56, "Birch", 1 }, { 7960, -1, 34, "Rowan", 1 }, { 8606, -1, 44, "Maple", 2 }, { 8548, -1, 46, "Rowan", 1 },
}

-- Which of a species is the young one
local YOUNG = { Spruce = 4, Fir = 3, Larch = 3, StonePine = 2, WindSpruce = 3, Maple = 2, Beech = 3, Birch = 2, Rowan = 2 }

-- Up by the pass one wind shapes everything: which way, as a turn, the long side of a tree points there.
local WIND = 0.6

-- Land kept open: from, to, side, how far out it begins and ends. Avalanches run down the first
-- and the fourth; the others are glades, and the landing where the timber is stacked.
local OPEN = {
	{ 905, 985, 1, 0, 240 },
	{ 1190, 1270, -1, 22, 130 },
	{ 640, 690, -1, 16, 60 },
	{ 3010, 3080, -1, 14, 240 },
	{ 2560, 2660, 1, 0, 62 },
	{ 8120, 8170, 1, 14, 90 },
}

-- Where water runs through open meadow: { place on the course, side, studs from the road }.
local BROOK = {
	{ { 6888, -1, 95 }, { 6928, -1, 82 }, { 6968, -1, 73 }, { 7000, -1, 52 }, { 7032, -1, 29 } },
	{ { 7136, 1, 15 }, { 7168, 1, 28 }, { 7196, 1, 46 }, { 7224, 1, 71 }, { 7244, 1, 98 }, { 7256, 1, 130 } },
}

return function(ctx: any)
	local course, ground = ctx.course, ctx.ground
	local main = course.main
	local rng = ctx.random("AlpineWoods")

	local function wood(s: number): any
		for _, w in WOODS do
			if s < w[2] then
				return w
			end
		end
		return WOODS[#WOODS]
	end

	local function open(s: number, side: number, out: number): boolean
		for _, o in OPEN do
			if side == o[3] and s > o[1] and s < o[2] and out >= o[4] and out < o[5] then
				return true
			end
		end
		return false
	end

	-- The lane of the cable car through the wood is kept low. How far a place is from its middle, and
	-- how high the ropes hang there.
	local masts: { Vector3 } = ctx.ropeway
	local function lane(p: Vector3): (number, number)
		local best, rope = math.huge, 0
		for k = 1, #masts - 1 do
			local a, b = masts[k], masts[k + 1]
			local d = V(b.X - a.X, 0, b.Z - a.Z)
			local t = math.clamp(((p.X - a.X) * d.X + (p.Z - a.Z) * d.Z) / d:Dot(d), 0, 1)
			local off = math.sqrt((p.X - a.X - d.X * t) ^ 2 + (p.Z - a.Z - d.Z * t) ^ 2)
			if off < best then
				best, rope = off, a.Y + (b.Y - a.Y) * t - 44 * t * (1 - t)
			end
		end
		return best, rope
	end

	-- Nothing within this of the road's edge: more on the inside of a bend, so it can be seen through.
	local function near(s: number, side: number): number
		local i = Track.split(main, s)
		local a, b = main.T[math.max(i - 12, main.i0)], main.T[math.min(i + 12, main.i1)]
		local bend = (b - a):Dot(main.R[i]) / 96 * side -- one over the radius, above 0 toward the inside
		return 10 + math.max(bend, 0) * 4600
	end

	-- Larches come into leaf from the valley up: none under the pass, all of them past the larch wood.
	local function green(at: Vector3, s: number): boolean
		return s > 2560 + Noise.fbm(at.X / 70, at.Z / 70, 91.3, 2) * 900
	end

	-- The model a tree wears at a place, and the snow on it. Above 0.35 it shows its winter dress.
	local function snowed(kind: string, s: number, at: Vector3): (string, number)
		local cover = ctx.snowAt(at.Y)
		if kind == "Larch" then
			if green(at, s) then
				return kind, math.min(cover, 0.3)
			end
			return "LarchDusted", cover
		end
		-- The larch wood stands in the sun: its snow has slid off or is about to.
		local load = if kind == "MountainPine" then 1 elseif s < 1900 then 0.86 elseif s < 3200 then 0.38 - (s - 2230) / 3200 else 0.12
		if cover > 0.6 and rng:NextNumber() < load and TREES[kind .. "Loaded"] then
			return kind .. "Loaded", cover
		end
		return kind, if s > 2230 and rng:NextNumber() < (s - 2230) / 2600 then math.min(cover, 0.3) else cover
	end

	-- A simple version of a tree from a few parts: a spire, or clouds of leaves on a trunk.
	local function standIn(m: Model, cf: CFrame, kind: string, variant: number, scale: number, snow: number, far: boolean?)
		local tree = TREES[kind]
		local tall, crown, wide, girth = tree[variant][1] * scale, tree[variant][2] * scale, tree[variant][3] * scale, tree[variant][4] * scale
		local leaf = if tree.bare and snow > 0.35 then tree.bare else tree.color
		local white = leaf:Lerp(SNOW, math.clamp(snow - 0.2, 0, 0.8))
		if tree.look == "bush" then
			part(m, V(wide * 1.4, tall * 0.7, wide * 1.1), cf * CFrame.Angles(0.1, 0, 0.12) * CFrame.new(0, tall * 0.2, 0), white, M.LeafyGrass)
			return
		end
		local spire = (tree[variant].look or tree.look) == "tiers"
		if spire and far then
			crown = -1 -- one that others hide is drawn green to the ground and needs no trunk
		else
			local stem = 5 + crown + (tall - crown) * (if spire then 0.2 else 0.6)
			part(m, V(girth * 1.7, stem, girth * 1.7), cf * CFrame.new(0, stem / 2 - 5, 0), if kind == "Birch" then PALE else BARK, M.Wood)
		end
		local high = tall - crown
		if spire then
			-- Quarters of a pyramid with their points at the trunk. Two that face apart make a ragged
			-- spire from every side.
			for k = 0, 1 do
				local w, h = wide * (if leaf == tree.bare then 0.8 else 1.1) * (1 - 0.2 * k), high * (0.9 - 0.06 * k)
				part(m, V(w, h, w), cf * CFrame.Angles(0, k * 2.9, 0) * CFrame.new(-w / 2, crown + h / 2 + high * 0.16 * k, w / 2), if k == 1 then white else leaf:Lerp(white, 0.35), M.LeafyGrass, { shape = "Corner" })
			end
		else
			local r = math.min(wide * 1.45, high * 0.8)
			part(m, V(r, r, r), cf * CFrame.new(wide * 0.3, crown + high * 0.42, 0), leaf, M.LeafyGrass, { shape = "Ball" })
			if far then
				return
			end
			part(m, V(r, r, r) * 0.8, cf * CFrame.new(-wide * 0.4, crown + high * 0.68, wide * 0.2), leaf:Lerp(white, 0.5), M.LeafyGrass, { shape = "Ball" })
		end
	end

	local function plant(s: number, kind: string, variant: number, at: Vector3, scale: number, yaw: number, far: boolean?)
		local model, snow = snowed(kind, s, at)
		local cf
		if kind == "WindSpruce" then
			yaw = WIND + rng:NextNumber(-0.25, 0.25)
		end
		if kind == "MountainPine" then -- creeps along the slope and turns up out of it
			local up = (ctx.normal(at) + V(0, 0.7, 0)).Unit
			local right = up:Cross(Vector3.zAxis).Unit
			cf = CFrame.fromMatrix(at, right, up)
		else -- a few degrees off upright, most often away from the slope
			local n = ctx.normal(at)
			local up = V(n.X * 0.05 + rng:NextNumber(-0.035, 0.035), 1, n.Z * 0.05 + rng:NextNumber(-0.035, 0.035)).Unit
			cf = CFrame.fromMatrix(at, up:Cross(Vector3.zAxis).Unit, up)
		end
		cf *= CFrame.Angles(0, yaw, 0)
		standIn(Kit.model_of(ctx.bucket("Woods", s), model, cf, scale, snow, variant), cf, kind, variant, scale, snow, far)
	end

	-- How well trees do at a place: tall on deep soil, stunted where it is thin.
	local function vigour(at: Vector3): number
		return math.clamp((1 + Noise.fbm(at.X / 95, at.Z / 95, 27.9, 2) * 0.55) * rng:NextNumber(0.74, 1.16), 0.6, 1.25)
	end

	-- Which of a species: old and tall inside, full to the ground at the edge, young where it is closing up.
	local function pick(kind: string, edgewood: boolean, age: number, s: number): number
		local r = rng:NextNumber()
		if kind == "Spruce" then
			if age > 0.22 then
				return if r < 0.62 then 4 elseif r < 0.85 then 3 else 2
			elseif edgewood then
				return if r < 0.36 then 2 elseif r < 0.62 then 1 elseif r < 0.84 then 3 else 4
			end
			return if r < 0.58 then 1 elseif r < 0.7 then 5 elseif r < 0.88 then 3 else 4
		elseif kind == "Larch" then
			local old = if s > 3180 and s < 5500 then 0.74 else 0.9 -- the great broken ones do not stand in the wind
			return if age > 0.22 then 3 elseif r < 0.42 then 1 elseif r < 0.74 then 2 elseif r < old then 4 else 3
		elseif kind == "Fir" or kind == "Beech" then
			return if age > 0.22 then 3 elseif edgewood then (if r < 0.7 then 2 else 3) else (if r < 0.7 then 1 else 2)
		elseif kind == "StonePine" then -- stone pines up to the pass, Scots pines on the dry cliffs below it
			return if s < 5500 then (if r < 0.6 then 1 else 2) else (if r < 0.5 then 3 else 4)
		elseif kind == "WindSpruce" then
			return if r < 0.35 then 1 elseif r < 0.7 then 2 else 3
		end
		return if r < 0.55 then 1 else 2
	end

	local function species(mix: { [string]: number }, at: Vector3): string
		local names, sum = {}, 0
		for name, share in mix do
			table.insert(names, name)
		end
		table.sort(names)
		-- Each kind keeps company with its own, so its share swells and shrinks over the ground.
		local shares = {}
		for k, name in names do
			shares[k] = mix[name] * math.max(1 + Noise.fbm(at.X / 80, at.Z / 80, 60 + k * 9, 2) * 2.4, 0.05)
			sum += shares[k]
		end
		local r = rng:NextNumber() * sum
		for k, name in names do
			r -= shares[k]
			if r <= 0 then
				return name
			end
		end
		return names[#names]
	end

	---------------------------------------------------------------- dead and felled wood
	-- Models of it come bare first and then snowed over: { kind, how many shapes }.
	local SHAPES = { Snag = 3, Stump = 3, Log = 3, Logpile = 2, Windthrow = 2 }
	local GREY, CUT = rgb(142, 134, 123), rgb(150, 122, 90)

	local function dead(s: number, kind: string, variant: number, cf: CFrame, scale: number): (Model, number)
		local snow = ctx.snowAt(cf.Y)
		local white = snow > 0.6 and rng:NextNumber() < (if s < 2200 then 1 else 1.2 - (s - 2200) / 1400)
		return Kit.model_of(ctx.bucket("Deadwood", s), kind, cf, scale, snow, variant + (if white then SHAPES[kind] else 0)), scale
	end

	-- Rests a length of wood on the ground by both its ends. Nil where the ground bulges between them.
	local function lying(at: Vector3, yaw: number, long: number): CFrame?
		local d = V(math.cos(yaw), 0, -math.sin(yaw)) * long / 2
		local a, b = at - d, at + d
		local ha, ea = ground(a.X, a.Z)
		local hb, eb = ground(b.X, b.Z)
		local mid = (ground(at.X, at.Z))
		if math.min(ea, eb) < 7 or math.abs((ha + hb) / 2 - mid) > 1.2 or math.abs(ha - hb) > long * 0.75 then
			return nil
		end
		local x = V(b.X - a.X, hb - ha, b.Z - a.Z).Unit
		local up = (ctx.normal(at) - x * ctx.normal(at):Dot(x)).Unit
		return CFrame.fromMatrix(V(at.X, math.max((ha + hb) / 2, mid - 0.3) - 0.1, at.Z), x, up)
	end

	-- The landing where the forest track comes out: timber in stacks, parallel to the road.
	for _, spot in { { 2578, 1, 16, 1 }, { 2598, 1, 17, 2 }, { 2622, 1, 15, 1 }, { 2604, 1, 34, 1 }, { 2640, 1, 31, 2 }, { 2866, -1, 15, 2 } } do
		local s, side, out, variant = spot[1], spot[2], spot[3], spot[4]
		local at = ctx.beside(s, side, out)
		local along = Common.facing(course, s, side * out)
		if ctx.free(at, 7) then
			ctx.claim(at, 9)
			local up = (ctx.normal(at) + Vector3.yAxis).Unit
			local look = (along.LookVector - up * along.LookVector:Dot(up)).Unit
			local cf = CFrame.fromMatrix(at - V(0, 0.4, 0), look:Cross(up).Unit, up) * CFrame.Angles(0, rng:NextNumber(-0.07, 0.07) + (if variant == 2 then math.pi else 0), 0)
			local m = dead(s, "Logpile", variant, cf, 1)
			local rows = if variant == 1 then 4 else 3
			for k = 1, rows do
				part(m, V((if variant == 1 then 12 else 9) - k * 1.7, 1.45, 13), cf * CFrame.new(0, 0.2 + k * 1.45 - 0.7, 0), CUT:Lerp(BARK, 0.5), M.Wood)
			end
		end
	end

	-- What the storms and the saws left: { from, to, side or 0 for both, kind, one to so many studs, nearest and furthest }
	for _, w in {
		{ 640, 690, -1, "Windthrow", 26, 20, 50 },
		{ 880, 1010, 1, "Windthrow", 60, 16, 60 },
		{ 480, 1560, 0, "Windthrow", 420, 14, 46 },
		{ 480, 1560, 0, "Log", 62, 10, 44 },
		{ 480, 1560, 0, "Snag", 58, 12, 62 },
		{ 480, 1560, 0, "Stump", 58, 8, 34 },
		{ 895, 995, 1, "Log", 16, 9, 70 },
		{ 1600, 2230, 0, "Snag", 150, 14, 60 },
		{ 2240, 3170, 0, "Stump", 30, 7, 42 },
		{ 2540, 2690, 1, "Stump", 7, 9, 60 },
		{ 2240, 3170, 0, "Log", 85, 9, 44 },
		{ 2540, 2690, 1, "Log", 40, 12, 60 },
		{ 2240, 3170, 0, "Snag", 150, 14, 60 },
		{ 2990, 3100, -1, "Windthrow", 50, 14, 60 },
		{ 3200, 5500, 0, "Snag", 460, 16, 60 },
		{ 3200, 5500, 0, "Log", 260, 12, 60 },
		{ 5520, 6480, 0, "Snag", 160, 12, 60 },
		{ 5520, 6480, 0, "Log", 160, 10, 44 },
		{ 7540, 8420, 0, "Log", 62, 9, 44 },
		{ 7540, 8420, 0, "Stump", 40, 8, 36 },
		{ 7540, 8420, 0, "Snag", 190, 14, 60 },
		{ 7900, 8420, 0, "Windthrow", 260, 14, 40 },
	} do
		local kind = w[4]
		for from = w[1], w[2] - 1, w[5] do
			for _, side in if w[3] == 0 then { -1, 1 } else { w[3] } do
				for _ = 1, 4 do
					local s = from + rng:NextNumber() * w[5]
					local out = math.max(near(s, side), 0) - 10 + rng:NextNumber(w[6], w[7])
					local at, edge = ctx.beside(s, side, out)
					local variant, scale = rng:NextInteger(1, SHAPES[kind]), rng:NextNumber(0.8, 1.15)
					local up = ctx.normal(at).Y
					if edge < w[6] - 2 or up < 0.6 then
						continue
					end
					if kind == "Stump" and ctx.free(at, 2.5) then
						ctx.claim(at, 2)
						local cf = CFrame.new(at - V(0, 0.2, 0)) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0)
						local size = ({ { 1.3, 1.5 }, { 1.05, 1.1 }, { 1.6, 2.3 } })[variant]
						part(dead(s, kind, variant, cf, scale), V(size[2] + 1.5, size[1] * 2.2, size[1] * 2.2) * scale, cf * CFrame.new(0, (size[2] - 1.5) / 2 * scale, 0) * CFrame.Angles(0, 0, math.pi / 2), GREY:Lerp(BARK, 0.6), M.Wood, { shape = "Cylinder" })
						break
					elseif kind == "Snag" and ctx.free(at, 4) and lane(at) > 14 and edge > 11 then
						ctx.claim(at, 3)
						local cf = CFrame.new(at - V(0, 0.2, 0)) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0) * CFrame.Angles(rng:NextNumber(-0.025, 0.025), 0, 0)
						local tall = ({ 44, 25, 13 })[variant]
						local m = dead(s, kind, variant, cf, scale)
						part(m, V(1.7, tall * 0.55 + 2, 1.7) * scale, cf * CFrame.new(0, (tall * 0.275 - 1) * scale, 0), GREY, M.Wood)
						part(m, V(1, tall * 0.42, 1) * scale, cf * CFrame.new(0, tall * 0.74 * scale, 0) * CFrame.Angles(0, 0.6, 0), GREY, M.Wood)
						break
					elseif kind == "Log" or kind == "Windthrow" then
						local long = (if kind == "Log" then ({ 33, 19, 26 })[variant] else ({ 46, 34 })[variant]) * scale
						local girth = (if kind == "Log" then ({ 0.9, 0.65, 0.7 })[variant] else ({ 0.9, 0.7 })[variant]) * scale
						-- Trees fall down the slope or roll to lie across it.
						local n = ctx.normal(at)
						local yaw = math.atan2(-n.Z, n.X) + (if kind == "Windthrow" then rng:NextNumber(-0.7, 0.7) else math.pi / 2 + rng:NextNumber(-0.6, 0.6))
						local cf = lying(at, yaw, long)
						if cf and ctx.free(at, long * 0.3) then
							ctx.claim(at, long * 0.3)
							if kind == "Windthrow" then
								cf *= CFrame.new(-long / 2, 0, 0)
							end
							local m = dead(s, kind, variant, cf, scale)
							part(m, V(long, girth * 2, girth * 2), cf * CFrame.new(if kind == "Windthrow" then long / 2 else 0, girth * 0.7, 0), GREY:Lerp(BARK, 0.7), M.Wood, { shape = "Cylinder" })
							if kind == "Windthrow" then
								local plate = (if variant == 1 then 5.6 else 4.4) * scale
								part(m, V(1.6, plate * 1.6, plate * 1.6), cf * CFrame.new(-0.5, plate * 0.5, 0), rgb(92, 76, 59), M.Ground, { shape = "Cylinder" })
							end
							break
						end
					end
				end
			end
		end
	end

	---------------------------------------------------------------- rowan and birch along the brook of the alm
	for _, bed in BROOK do
		for k = 1, #bed - 1 do
			local a, b = bed[k], bed[k + 1]
			local from, to = ctx.beside(a[1], a[2], a[3]), ctx.beside(b[1], b[2], b[3])
			local way = (to - from) * V(1, 0, 1)
			local across = V(-way.Z, 0, way.X).Unit
			local along = rng:NextNumber(0, 8)
			while along < way.Magnitude do
				local side = if rng:NextNumber() < 0.65 then 1 else -1 -- the bank away from the grazing is fuller
				local p = from + way.Unit * along + across * side * rng:NextNumber(10.5, 14) -- the bed itself is kept free 7 wide
				local s = a[1] + (b[1] - a[1]) * along / way.Magnitude
				local h, edge = ground(p.X, p.Z)
				local kind = if rng:NextNumber() < 0.68 then "Rowan" else "Birch"
				local variant, scale = rng:NextInteger(1, 2), rng:NextNumber(0.65, 1.15)
				local reach = TREES[kind][variant][3] * scale
				if edge > near(s, a[2]) + reach * 0.6 and ctx.free(V(p.X, h, p.Z), 3) then
					ctx.claim(V(p.X, h, p.Z), 3)
					plant(s, kind, variant, V(p.X, h - 0.2, p.Z), scale, rng:NextNumber(0, 6.28))
				end
				along += rng:NextNumber(5, 17)
			end
		end
	end

	---------------------------------------------------------------- the trees the farms keep
	for _, h in HOMES do
		local kind, variant = h[4], h[5]
		for _ = 1, 12 do
			local at, edge = ctx.beside(h[1] + rng:NextNumber(-16, 16), h[2], h[3] + rng:NextNumber(-10, 10))
			local scale = rng:NextNumber(0.85, 1.1)
			local reach = TREES[kind][variant][3] * scale
			if edge > reach + 4 and ctx.free(at, reach * 0.55) and lane(at) > reach + 6 then
				ctx.claim(at, reach * 0.55)
				plant(h[1], kind, variant, at - V(0, 0.3, 0), scale, rng:NextNumber(0, 6.28))
				break
			end
		end
	end

	---------------------------------------------------------------- trees by the road
	-- Tries to set one tree at a place; `full` is how full the wood is there.
	local function tree(s: number, kind: string, variant: number, at: Vector3, edge: number, scale: number, full: number): boolean
		local size = TREES[kind][variant]
		local reach = size[3] * scale
		local road = Track.point(main, s, 0, 0).Position
		if edge < reach + 2 and at.Y + size[2] * scale - road.Y < 25 then
			return false -- its boughs would hang into the road
		end
		-- In a stand they grow up close together and lose what is in the shade; some stand in twos, some with room.
		local need = if full < 0.3 then reach * 1.1 elseif size[2] > 18 then 4.6 * scale * rng:NextNumber(0.6, 1.5) else reach * rng:NextNumber(0.38, 0.72)
		if ctx.normal(at).Y < 0.6 or not ctx.free(at, need) then
			return false
		end
		local off, rope = lane(at)
		local tall = size[1] * scale
		if (tall > 34 and off < 13 + reach * 0.5) or (at.Y + tall > rope - 16 and off < 14 + reach) then
			return false -- the cabins pass here
		end
		ctx.claim(at, need)
		-- The full side of a tree at the edge faces the light over the road.
		local yaw = math.atan2(-(road.X - at.X), -(road.Z - at.Z)) + rng:NextNumber(-0.5, 0.5)
		plant(s, kind, variant, at - V(0, 0.3, 0), scale, if variant == 2 and edge < 30 then yaw else rng:NextNumber(0, 6.28), edge > 45)
		return true
	end

	for s0 = 20, course.length - 20, 12 do
		for _, side in { -1, 1 } do
			for try = 1, if side == -1 then 18 else 14 do
				local s = math.clamp(s0 + rng:NextNumber(-9, 9), 5, course.length - 5)
				local w = wood(s + rng:NextNumber(-45, 45))
				local first = near(s, side)
				-- The last tries go to the wood on both sides of the cable car, too narrow for whole stands.
				local out = if try > 14 then rng:NextNumber(72, 128) else first + rng:NextNumber() ^ 1.25 * 66
				local at, edge = ctx.beside(s, side, out)
				-- Thickets and clearings: large ones, and in them the gaps where a few trees fell.
				local patch = Noise.fbm(at.X / 105, at.Z / 105, 12.3, 2) * 1.9 + Noise.fbm(at.X / 32, at.Z / 32, 64.1, 1) * 0.9
				if edge < first or rng:NextNumber() > w[3] * math.clamp(1.05 + patch, 0.06, 1.25) or open(s, side, out) then
					continue
				end
				if side == 1 and out < 19 and s > 440 and s < 6500 then -- the wires run here
					continue
				end
				local kind = species(w[5], at)
				local age = Noise.fbm(at.X / 62, at.Z / 62, 5.5, 2) + (if edge < 24 then 0.05 else 0)
				local variant, scale = pick(kind, edge < 26, age, s), vigour(at)
				if tree(s, kind, variant, at, edge, scale, w[3]) and w[3] > 0.1 and rng:NextNumber() < 0.2 then
					-- Another from the same seed bed, close by and overtopped.
					local a, d = rng:NextNumber(0, 6.28), rng:NextNumber(3.2, 5.5)
					local h, e = ground(at.X + math.cos(a) * d, at.Z + math.sin(a) * d)
					if e > first then
						plant(s, kind, if variant == 2 then 1 else variant, V(at.X + math.cos(a) * d, h - 0.3, at.Z + math.sin(a) * d), math.max(scale * rng:NextNumber(0.62, 0.88), 0.6), rng:NextNumber(0, 6.28), e > 45)
					end
				end
			end
			-- Young ones along the edge of the wood, where there is light, and in its clearings
			for _ = 1, 2 do
				local s = math.clamp(s0 + rng:NextNumber(-7, 7), 5, course.length - 5)
				local w = wood(s)
				local out = near(s, side) + rng:NextNumber(-1, 26)
				local at, edge = ctx.beside(s, side, out)
				if w[3] >= 0.3 and edge > 8 and rng:NextNumber() < w[3] * 0.75 and Noise.fbm(at.X / 24, at.Z / 24, 38.6, 1) > -0.1 and not (side == 1 and out < 16) and not (open(s, side, out) and s < 3200) then
					local kind = species(w[5], at)
					local variant = YOUNG[kind]
					local scale = rng:NextNumber(0.28, 0.62) * 27 / TREES[kind][variant][1]
					local reach = TREES[kind][variant][3] * scale
					if edge > reach + 5 and ctx.free(at, reach * 0.6) then
						ctx.claim(at, reach * 0.6)
						plant(s, kind, variant, at - V(0, 0.2, 0), scale, rng:NextNumber(0, 6.28))
					end
				end
			end
		end
		if s0 % 480 < 12 then
			task.wait()
		end
	end

	---------------------------------------------------------------- mountain pine, where trees give up
	-- It spreads by layering, so it comes as thickets: one bush grown out of the other, along the slope
	-- more than up it.
	for s0 = 3180, 5520, 20 do
		for _, side in { -1, 1 } do
			for _ = 1, 2 do
				local s, first = s0 + rng:NextNumber(-10, 10), near(s0, side)
				local mid, edge = ctx.beside(s, side, first - 1 + rng:NextNumber() ^ 1.4 * 110)
				if edge < 14 or ctx.normal(mid).Y < 0.62 or Noise.fbm(mid.X / 40, mid.Z / 40, 81.7, 2) < -0.05 or not ctx.free(mid, 9) then
					continue
				end
				local n = ctx.normal(mid)
				local level = if n.X * n.X + n.Z * n.Z > 0.003 then V(-n.Z, 0, n.X).Unit else Vector3.xAxis
				local thicket, big = {}, rng:NextNumber(0.85, 1.35)
				for k = 1, rng:NextInteger(4, 7) do
					local from = if #thicket == 0 then mid else thicket[rng:NextInteger(1, #thicket)].at
					local variant, scale = if k == 1 then 2 else rng:NextInteger(1, 3), big * (if k == 1 then 1 else rng:NextNumber(0.6, 0.95))
					local step = if k == 1 then 0 else TREES.MountainPine[variant][3] * scale * rng:NextNumber(0.9, 1.25)
					local d = level * rng:NextNumber(-1, 1) + n:Cross(level) * rng:NextNumber(-0.5, 0.5)
					local p = from + (d * V(1, 0, 1)).Unit * step
					local h, e = ground(p.X, p.Z)
					p = V(p.X, h, p.Z)
					if e > 8 + 7 * scale and ctx.normal(p).Y > 0.6 and ctx.free(p, 4 * scale) then
						table.insert(thicket, { at = p, variant = variant, scale = scale })
					end
				end
				if #thicket < 3 then
					continue
				end
				for _, bush in thicket do
					ctx.claim(bush.at, 4 * bush.scale)
					plant(s, "MountainPine", bush.variant, bush.at - V(0, 0.4, 0), bush.scale, rng:NextNumber(0, 6.28))
				end
			end
		end
	end

	---------------------------------------------------------------- stands on the slopes behind
	for s0 = 20, course.length - 20, 30 do
		for _, side in { -1, 1 } do
			for _ = 1, 9 do
				local s = math.clamp(s0 + rng:NextNumber(-15, 15), 5, course.length - 5)
				local w = wood(s)
				local out = rng:NextNumber(74, 212)
				local at, edge = ctx.beside(s, side, out)
				local patch = Noise.fbm(at.X / 120, at.Z / 120, 44.4, 2) * 1.5
				if edge < 70 or edge > 214 or rng:NextNumber() > w[4] * math.clamp(1 + patch * 1.4, 0.1, 1.2) or open(s, side, out) or not ctx.free(at, 19) or lane(at) < 38 then
					continue
				end
				local fall = V(ground(at.X + 12, at.Z) - ground(at.X - 12, at.Z), 0, ground(at.X, at.Z + 12) - ground(at.X, at.Z - 12)) / 24
				local steep = fall.Magnitude
				-- Under the pass the rock is too bare and too windy for whole stands on the steep.
				if steep > (if s > 3180 and s < 5600 then 0.85 else 1.3) then
					continue
				end
				local band = 1
				for k, slope in SLOPES do
					if math.abs(slope - steep) < math.abs(SLOPES[band] - steep) then
						band = k
					end
				end
				local yaw = if steep > 0.05 then math.atan2(fall.X, fall.Z) else rng:NextNumber(0, 6.28)
				local way = rng:NextInteger(1, 2)
				local cf = CFrame.new(at) * CFrame.Angles(0, yaw, 0)
				-- How far off the ground each of its trees would be
				local miss, low, high = {}, math.huge, -math.huge
				for k, spot in LAYOUTS[way] do
					local p = cf * V(spot[1], SLOPES[band] * spot[2], spot[2])
					local h, e = ground(p.X, p.Z)
					miss[k] = h - p.Y
					low, high = math.min(low, miss[k]), math.max(high, miss[k])
					if e < 54 or e > 224 then
						high = math.huge
					end
				end
				if high - low > 9 then
					continue
				end
				ctx.claim(at, 19)
				cf += V(0, low * 0.7 + high * 0.3, 0)
				local snow = ctx.snowAt(at.Y)
				local stand = w[6][if #w[6] > 1 and Noise.fbm(at.X / 90, at.Z / 90, 70.7, 2) > 0 then 2 else 1]
				local late = if stand == "LarchStand" then green(at, s) else s > 2230 and rng:NextNumber() < (s - 2230) / 2600
				if late then
					snow = math.min(snow, 0.3)
				end
				local m = Kit.model_of(ctx.bucket("Stands", s), stand, cf, 1, snow, (band - 1) * 2 + way)
				for k, spot in LAYOUTS[way] do
					if k == 1 or k == 4 or k == 6 then
						standIn(m, cf * CFrame.new(spot[1], SLOPES[band] * spot[2], spot[2]) * CFrame.Angles(0, k, 0), if stand == "LarchStand" then "Larch" elseif stand == "MixedStand" and k == 4 then "Beech" else "Spruce", 1, spot[3], snow, true)
					end
				end
			end
		end
		if s0 % 480 < 30 then
			task.wait()
		end
	end
end

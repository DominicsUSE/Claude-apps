--!nonstrict
-- The places riders remember: the pass, the viewpoints, the old railway in the gorge, the cable car.
-- The models are made in art/alps/sights.py; the few parts here stand in for them far away.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Kit = require(script.Parent.Parent.Kit)
local Arena = require(script.Parent.Arena)
local Common = require(script.Parent.Common)

local V = Vector3.new
local M = Enum.Material
local rgb = Color3.fromRGB
local part = Kit.part
local clearance, facing, plumb = Common.clearance, Common.facing, Common.plumb

local STONE = rgb(146, 138, 123)
local PAVING = rgb(133, 130, 122)
local TIMBER = rgb(90, 64, 48)
local RUST = rgb(122, 78, 56)
local SLATE = rgb(100, 106, 111)
local STEEL = rgb(135, 144, 143)

-- Masts of the cable car: distance down the road, how far to its side, height of the ropes. They
-- were worked out so that the line falls all the way and clears land, roofs, rocks and road.
local MASTS = {
	{ 440, -110, 1509 }, { 708, -82, 1506 }, { 1192, 82, 1498 }, { 1616, 96, 1476 }, { 2040, 96, 1420 }, { 2224, 96, 1350 }, { 2648, 96, 1292 },
	{ 3072, 96, 1258 }, { 3556, 150, 1240 }, { 4160, 96, 1158 }, { 4344, -96, 1112 }, { 4768, -82, 1066 }, { 5252, -96, 1034 }, { 5736, 112, 978 },
	{ 6040, 130, 936 }, { 6704, 96, 893 }, { 7008, 96, 858 }, { 7312, 112, 838 }, { 7916, 150, 814 }, { 8340, 82, 706 }, { 8740, 80, 658 },
}

-- Seen from miles off, so always loaded, but only for those who ride here; see CourseWorld.visit.
local FAR = Enum.ModelStreamingMode.PersistentPerPlayer

local function flat(v: Vector3): Vector3
	return V(v.X, 0, v.Z)
end

local GAUGE, HALL = 9.5, 25 -- from the middle of a mast to its ropes; from the mouth of a station to the axle of its wheel

-- Something the client runs vehicles along; see Life. `P1`, `P2`.. are places on the way down, `Q1`.. on the way back,
-- `Sag1`.. how far each span hangs. The tag comes last, because clients read the rest when they see it.
local function line(parent: Instance, kind: string, down: { Vector3 }, up: { Vector3 }?, sags: { number }?): Model
	local m = Instance.new("Model")
	m.Name = "Line"
	m.ModelStreamingMode = FAR
	m:SetAttribute("Kind", kind)
	for k, p in down do
		m:SetAttribute("P" .. k, p)
	end
	for k, p in up or {} do
		m:SetAttribute("Q" .. k, p)
	end
	for k, sag in sags or {} do
		m:SetAttribute("Sag" .. k, sag)
	end
	m:SetAttribute("Hall", if up then HALL else nil)
	m:AddTag("Line")
	m.Parent = parent
	return m
end

-- Two ropes from shoe to shoe. A long span hangs lower than a short one, as rope of one weight does.
-- Nothing is built where a cabin would touch it, and no tree grows as high as a cabin: `ctx.lane` is
-- the ground that trees have to leave free, claimed only once the village stands (see AlpineVillage).
local function ropes(ctx: any, spots: { Vector3 })
	ctx.lane = {}
	local down, up, sags = {}, {}, {}
	for k, p in spots do
		local before, after = spots[math.max(k - 1, 1)], spots[math.min(k + 1, #spots)]
		local way = (if k > 1 then flat(p - before).Unit else Vector3.zero) + (if k < #spots then flat(after - p).Unit else Vector3.zero)
		local out = way.Unit:Cross(Vector3.yAxis) * GAUGE
		down[k], up[#spots + 1 - k] = p + out, p - out
		sags[k] = 11 * math.min(((after - p).Magnitude / 440) ^ 2, 1)
	end
	table.remove(sags) -- there is no span after the last mast
	local m = line(Kit.model(ctx.folder, "CableCar", FAR), "KettleCabin", down, up, sags)
	for k = 1, #spots - 1 do
		for _, side in { down, up } do
			local a = if side == down then k else #spots - k
			Kit.wire(m, side[a], side[a + 1], sags[k], 9, 0.4, rgb(48, 50, 56))
			local steps = math.ceil((side[a + 1] - side[a]).Magnitude / 9)
			for n = 0, steps do
				local t = n / steps
				local p = side[a]:Lerp(side[a + 1], t)
				local h = ctx.ground(p.X, p.Z)
				local room = p.Y - sags[k] * 4 * t * (1 - t) - 14 - h
				if room < 45 then
					ctx.claim(V(p.X, h, p.Z), 5)
				end
				if room < 95 then
					table.insert(ctx.lane, V(p.X, h, p.Z))
				end
			end
		end
	end
	for _, side in { down, up } do -- level into the hall, as far as the wheel
		for _, e in { { 1, 2 }, { #spots, #spots - 1 } } do
			local p = side[e[1]]
			Kit.wire(m, p, p + flat(p - side[e[2]]).Unit * HALL, 0, 1, 0.4, rgb(48, 50, 56))
		end
	end
end

local function cablecar(ctx: any)
	local course, ground = ctx.course, ctx.ground
	local spots: { Vector3 } = {}
	for _, m in MASTS do
		local p = plumb(course, m[1], m[2]).Position
		table.insert(spots, V(p.X, m[3], p.Z))
	end
	-- A house at either end, its mouth toward the next mast.
	local function station(s: number, lat: number, toward: Vector3, variant: number): Vector3
		local p = plumb(course, s, lat).Position
		local base = V(p.X, ground(p.X, p.Z), p.Z)
		local cf = CFrame.lookAt(base, V(toward.X, base.Y, toward.Z))
		local m = Kit.model_of(Kit.model(ctx.folder, "Station", FAR), "KettleStation", cf, 1, 0, variant)
		part(m, V(34, 20, 40), cf * CFrame.new(0, -2, 0), STONE, M.Cobblestone)
		for _, x in { -1, 1 } do
			part(m, V(1, 23, 40), cf * CFrame.new(x * 16.5, 19.5, 0), rgb(207, 200, 184), M.Plaster)
			part(m, V(21.8, 1, 46), cf * CFrame.new(x * 9.8, 34.4, 0) * CFrame.Angles(0, 0, -x * math.rad(22)), if variant == 1 then Kit.Snow else rgb(109, 106, 102), if variant == 1 then M.Snow else M.Metal)
		end
		part(m, V(32, 23, 1), cf * CFrame.new(0, 19.5, 19.5), rgb(207, 200, 184), M.Plaster)
		part(m, V(32, 3.2, 2), cf * CFrame.new(0, 29.4, -19), rgb(134, 131, 125), M.Concrete)
		ctx.claim(base, 30)
		return (cf * CFrame.new(0, 23, 4 - HALL)).Position
	end
	table.insert(spots, 1, station(224, -94, spots[1], 1))
	table.insert(spots, station(9128, -72, spots[#spots], 2))
	ctx.ropeway = spots -- AlpineWoods keeps its lane clear
	for k = 2, #spots - 1 do
		local top = spots[k]
		local way = flat(top - spots[k - 1]).Unit + flat(spots[k + 1] - top).Unit
		local cf = CFrame.lookAt(top, top + way)
		local m = Kit.model_of(Kit.model(ctx.folder, "Mast", FAR), "KettlePylon", cf, 1, 0, if ctx.snowAt(top.Y - 60) > 0.4 then 1 else 2)
		local h = ground(top.X, top.Z)
		local tall = top.Y - h
		part(m, V(1.7 + tall * 0.025, tall + 6, 1.7 + tall * 0.025), cf * CFrame.new(0, -3 - (tall + 6) / 2, 0), STEEL, M.Metal) -- half as wide as the lattice, which one sees through
		part(m, V(19.6, 0.8, 3.4), cf * CFrame.new(0, -1.9, 0), STEEL, M.Metal)
		-- The legs spread on the way down, and each stands on a block of concrete.
		local feet = Kit.model(ctx.folder, "Mast", FAR)
		for _, x in { -1, 1 } do
			for _, z in { -1, 1 } do
				local at = cf * CFrame.new(x * (2.3 + tall * 0.052), 0, z * (2.3 + tall * 0.052))
				local y = ground(at.X, at.Z)
				part(feet, V(4, 9, 4), CFrame.new(at.X, y - 2.8, at.Z) * cf.Rotation, rgb(142, 139, 132), M.Concrete)
			end
		end
		ctx.claim(V(top.X, h, top.Z), 12)
	end
	ropes(ctx, spots)
end

-- The old line across the gorge below the bridge: round arches on tall piers, and a small train.
local BAY = 56
local function railway(ctx: any)
	local course, ground = ctx.course, ctx.ground
	local a, b = Track.point(course.main, 5540, -118, 0).Position, Track.point(course.main, 6440, -215, 0).Position
	-- A rack railway, as steep as the road, a little below it: any lower and the kerb of the bridge hides it.
	a, b = a - V(0, 14, 0), b - V(0, 10, 0)
	local way = (b - a).Unit
	local first, last = 0, math.floor((b - a).Magnitude / BAY)
	-- Carry on either way until the hillside takes the line in, or the road is too near.
	local function open(k: number): boolean
		local p = a + way * (k * BAY)
		local h, edge = ground(p.X, p.Z)
		return h < p.Y - 5 and edge < 220 and clearance(course, p) > 34
	end
	while first > -7 and open(first - 1) do
		first -= 1
	end
	while last < 30 and open(last + 1) do
		last += 1
	end
	local model = Kit.model(ctx.folder, "Viaduct", FAR)
	for k = first, last do
		local p = a + way * (k * BAY)
		local cf = CFrame.lookAt(p, p + way)
		-- The piers stand upright under the sloping line.
		local up = CFrame.lookAt(V(0, 0, 0), V(way.X, 0, way.Z)) + cf * V(0, -29, 0) + V(0, 29.7, 0)
		local foot = up.Y - ground(up.X, up.Z)
		local deep = math.min(foot, 134) - 29
		if deep > 0 then
			local pier = Kit.model_of(model, "KettleViaductPier", up, 1, 0, k % 2 + 1)
			part(pier, V(12.4 + deep / 26, deep + 8, 10.4 + deep / 30), up * CFrame.new(0, -29 - (deep + 8) / 2, 0), STONE, M.Rock)
		end
		-- Two more storeys under those in the middle of the gorge, the lowest a size larger.
		for storey, most in { 246, 380 } do
			local top = if storey == 1 then 134 else 246
			local low = math.min(foot, most) - top
			if low > 0 then
				local wide = if storey == 1 then 1 else 1.18
				local pier = Kit.model_of(model, "KettleViaductFoot", up * CFrame.new(0, 141 * wide - top - 7, 0), wide, 0)
				part(pier, V(21 + low / 60, low + 16, 18 + low / 60) * V(wide, 1, wide), up * CFrame.new(0, -top - low / 2, 0), STONE, M.Rock)
			end
		end
		ctx.claim(V(p.X, ground(p.X, p.Z), p.Z), 14)
		if k < last then
			local bay = Kit.model_of(model, "KettleViaduct", cf * CFrame.new(0, 0, -BAY / 2), 1, 0, k % 3 + 1)
			part(bay, V(10.8, 6.4, BAY), cf * CFrame.new(0, -2.8, -BAY / 2), STONE, M.Rock)
			for _, z in { 0, 1 } do
				part(bay, V(10, 24, 9), cf * CFrame.new(0, -17.6, z * (9 - BAY) - 4.5), STONE, M.Rock, { shadow = false })
				part(bay, V(10, 9, 9), cf * CFrame.new(0, -10, z * (27 - BAY) - 13.5), STONE, M.Rock, { shadow = false })
			end
		end
	end
	for _, e in { { first, 1 }, { last, -1 } } do -- where the line goes into the hill
		local p = a + way * (e[1] * BAY)
		local cf = CFrame.lookAt(p, p - V(way.X, 0, way.Z) * e[2])
		local snowy = ctx.snowAt(p.Y) > 0.4
		local m = Kit.model_of(model, "KettleViaductMouth", cf, 1, 0, if snowy then 2 else 1)
		part(m, V(60, 50, 34), cf * CFrame.new(0, -6, -24), if snowy then Kit.Snow else STONE, if snowy then M.Snow else M.Rock)
		local back = cf * V(0, 0, -24)
		ctx.claim(V(back.X, ground(back.X, back.Z), back.Z), 40)
		for _, x in { -1, 1 } do
			part(m, V(11, 54, 5), cf * CFrame.new(x * 11.4, -7, -2.6), STONE, M.Rock)
		end
		part(m, V(34, 7, 5), cf * CFrame.new(0, 16.5, -2.6), STONE, M.Rock)
	end
	line(model, "KettleTrain", { a + way * (first * BAY), a + way * (last * BAY) })
end

-- The paving and the parapet of a lay-by on the left of the road, which reaches `out` from its middle.
local function layby(ctx: any, m: Instance, s0: number, s1: number, out: number)
	local main = ctx.course.main
	local mid = Track.point(main, (s0 + s1) / 2, -(out + 22) / 2, -0.95)
	part(m, V(out - 22, 1, s1 - s0), mid, PAVING, M.Slate)
	part(m, V(2, 16, s1 - s0), Track.point(main, (s0 + s1) / 2, -out + 0.8, -4.9), STONE, M.Cobblestone)
	for _, s in { s0, s1 } do
		part(m, V(out - 23.5, 16, 2), Track.point(main, s, -(out + 23.5) / 2, -4.9), STONE, M.Cobblestone)
	end
	ctx.claim(mid.Position, 27)
end

local function watcher(ctx: any, m: Instance, s: number, lat: number, turn: number)
	local at = Track.point(ctx.course.main, s, lat, -0.3).Position
	Kit.fan(m, CFrame.new(at) * facing(ctx.course, s, lat).Rotation * CFrame.Angles(0, turn, 0), ctx.random(`watcher {s}`))
end

local function flag(ctx: any, m: Instance, s: number, lat: number, variant: number, turn: number)
	local cf = CFrame.new(Track.point(ctx.course.main, s, lat, -0.3).Position) * plumb(ctx.course, s).Rotation * CFrame.Angles(0, turn, 0)
	local pole = Kit.model_of(m, "KettleFlag", cf, 1, 0, variant)
	part(pole, V(0.4, 21, 0.4), cf * CFrame.new(0, 10.5, 0), rgb(200, 202, 202), M.Metal)
	part(pole, V(7.8, 5.4, 0.2), cf * CFrame.new(4.1, 17, 0), ({ rgb(76, 96, 114), rgb(140, 63, 55), rgb(216, 209, 191), rgb(160, 138, 76) })[variant], M.Fabric, { shadow = false })
end

local function stops(ctx: any)
	local course = ctx.course
	local main = course.main
	-- The top of the pass, where the village ends and the road starts down.
	local m = Kit.model_of(Kit.model(ctx.folder, "Pass", FAR), "KettlePass", plumb(course, 408), 1, 0)
	layby(ctx, m, 393, 425, 42)
	local sign = Track.point(main, 400, -32.4, 0)
	part(m, V(14.5, 5.6, 0.45), sign * CFrame.new(0, 8, 0), rgb(74, 58, 45), M.WoodPlanks)
	for _, x in { -8.2, 8.2 } do
		part(m, V(2.4, 16, 2.4), sign * CFrame.new(x, 4, 0), STONE, M.Cobblestone)
	end
	local extras = Kit.model(ctx.folder, "PassFlags", FAR)
	local base = CFrame.new(Track.point(main, 416, -34, -0.3).Position)
	local cairn = Kit.model_of(extras, "KettleCairn", base, 1, 0)
	part(cairn, V(8, 5, 8), base * CFrame.new(0, 2.2, 0), STONE, M.Rock)
	part(cairn, V(4.6, 7, 4.6), base * CFrame.new(0, 7.6, 0), STONE, M.Rock)
	for k, s in { 397, 411, 424 } do
		flag(ctx, extras, s, -38, k, 0.5)
	end
	watcher(ctx, extras, 409, -27, 0)
	watcher(ctx, extras, 411.4, -27.6, 0.3)
	Arena.dress(extras)
	-- The plough has cleared the road this morning and waits beside its shed.
	local at = plumb(course, 368, -33)
	local cf = CFrame.lookAt(V(at.X, ctx.ground(at.X, at.Z) - 0.1, at.Z), V(at.X, ctx.ground(at.X, at.Z) - 0.1, at.Z) + at.LookVector) * CFrame.Angles(0, -0.12, 0)
	local truck = Kit.model_of(Kit.model(ctx.folder, "Plough", FAR), "KettlePlough", cf, 1, 0)
	part(truck, V(8, 7.6, 7), cf * CFrame.new(0, 7.2, -3.4), rgb(166, 91, 46), M.Metal)
	part(truck, V(7.4, 4, 4), cf * CFrame.new(0, 4.6, -8.6), rgb(166, 91, 46), M.Metal)
	part(truck, V(8, 6, 10.4), cf * CFrame.new(0, 7, 6.6), rgb(150, 82, 42), M.Metal)
	part(truck, V(7.6, 3.4, 22), cf * CFrame.new(0, 2, 0.6), rgb(44, 46, 48), M.Rubber)
	part(truck, V(14, 5.6, 1), cf * CFrame.new(0, 2.9, -14.4) * CFrame.Angles(0, 0.24, 0), rgb(152, 84, 44), M.Metal)
	ctx.claim(cf.Position, 15)
	-- The two views: over the gorge before the bridge, and over the first meadows after it.
	for k, v in { { 5330, 39.5, "KettleViewGorge" }, { 6642, 38, "KettleViewAlm" } } do
		local s, out = v[1], v[2]
		local view = Kit.model_of(Kit.model(ctx.folder, "View", FAR), v[3], plumb(course, s), 1, 0)
		layby(ctx, view, s - 23, s + 23, out)
		for _, d in { -9, 5 } do
			part(view, V(2.4, 2, 9), Track.point(main, s + d, -out + 5.2, 0.8), rgb(122, 106, 90), M.WoodPlanks)
		end
		part(view, V(8, 8, 0.6), Track.point(main, s - 18.5, -30, 3.6) * CFrame.Angles(0, -0.35, 0), TIMBER, M.WoodPlanks)
		if k == 1 then
			part(view, V(1, 12.5, 1), Track.point(main, s + 17.5, -out + 5.5, 5.9), TIMBER, M.Wood)
			part(view, V(6.5, 1, 1), Track.point(main, s + 17.5, -out + 5.5, 8.9), TIMBER, M.Wood)
		else
			part(view, V(3, 2, 11), Track.point(main, s + 15, -30.5, 0.6), rgb(122, 106, 90), M.Wood)
		end
		local people = Kit.model(ctx.folder, "Watchers", FAR)
		watcher(ctx, people, s - 1.5, -26.5, 0.2)
		watcher(ctx, people, s + 1.2, -27, -0.2)
		if k == 1 then
			watcher(ctx, people, s + 9, -26.4, 0.5)
		end
		Arena.dress(people)
	end
end

-- The old slate quarry that the cut runs through, as its last shift left it.
local function quarry(ctx: any)
	local course, ground = ctx.course, ctx.ground
	local folder = Kit.model(ctx.folder, "Quarry", FAR)
	-- Its derrick stands on the ridge between the two roads and still holds a block over the cut.
	local p = plumb(course, 4694, 44)
	local cf = CFrame.new(p.X, ground(p.X, p.Z) - 0.3, p.Z) * p.Rotation
	local crane = Kit.model_of(folder, "KettleDerrick", cf, 1, 0)
	part(crane, V(2, 40, 2), cf * CFrame.new(0, 20, 0), RUST, M.CorrodedMetal)
	part(crane, V(47, 2, 2), cf * CFrame.new(19.6, 19, 0) * CFrame.Angles(0, 0, math.atan2(28, 36.8)), RUST, M.CorrodedMetal)
	for _, z in { -1, 1 } do
		part(crane, V(0.9, 0.9, 43.5), CFrame.lookAt((cf * CFrame.new(-2.5, 20, z * 10.8)).Position, (cf * CFrame.new(-5, 1, z * 21)).Position), RUST, M.CorrodedMetal)
	end
	part(crane, V(6.4, 2.4, 3.4), cf * CFrame.new(38.2, 7.5, 0), SLATE, M.Slate)
	part(crane, V(6, 5, 5.4), cf * CFrame.new(-6.5, 3.4, 0), RUST, M.CorrodedMetal)
	ctx.claim(cf.Position, 14)
	for _, a in { { 4606, 97.5, 1 }, { 4622, 97.5, 2 }, { 4716, 97.5, 2 }, { 4790, 97.5, 1 }, { 4884, 97.5, 1 }, { 4898, 97.5, 2 }, { 5132, 32.5, 2 }, { 5152, 33, 3 } } do
		local at = Track.point(course.main, a[1], a[2], 0)
		local spot = CFrame.new(at.X, ground(at.X, at.Z) - 0.15, at.Z) * at.Rotation * CFrame.Angles(0, math.pi / 2, 0)
		local stack = Kit.model_of(folder, "KettleSlabs", spot, 1, 0, a[3])
		part(stack, V(10, if a[3] == 2 then 3.6 else 5.6, 4), spot * CFrame.new(0, if a[3] == 2 then 1.8 else 2.8, 0), SLATE, M.Slate)
		ctx.claim(spot.Position, 6)
	end
	-- The shed is dug into the slope where the cut comes back to the road.
	local w = plumb(course, 5104, 37.6)
	local home = CFrame.new(w.X, Track.point(course.main, 5104, 33, 0).Y - 5, w.Z) * w.Rotation * CFrame.Angles(0, -math.pi / 2, 0)
	local shed = Kit.model_of(folder, "KettleTinshed", home, 1, 0)
	part(shed, V(17.6, 9, 7.6), home * CFrame.new(0, 2.4, 0), rgb(119, 105, 94), M.CorrodedMetal)
	part(shed, V(19.4, 0.4, 9.6), home * CFrame.new(0, 8, 0) * CFrame.Angles(math.rad(10), 0, 0), rgb(112, 92, 78), M.CorrodedMetal)
	ctx.claim(home.Position, 13)
end

return function(ctx: any)
	cablecar(ctx)
	railway(ctx)
	stops(ctx)
	quarry(ctx)
end

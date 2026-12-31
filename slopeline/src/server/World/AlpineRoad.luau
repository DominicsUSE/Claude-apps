--!nonstrict
-- What a mountain road needs beside the road itself: the mouths of gullies, gabions, snow barriers on
-- the slopes, grit bins, cabinets, emergency phones, and one place where they are mending it.
-- The road's own edges (rails, walls, drains, banked snow) are in Roadway.

local Shared = game:GetService("ReplicatedStorage").Shared
local Track = require(Shared.Track)
local Road = require(Shared.Road)
local Kit = require(script.Parent.Parent.Kit)
local Roadway = require(script.Parent.Roadway)

local V = Vector3.new
local M = Enum.Material
local part = Kit.part
local rgb = Color3.fromRGB

local CAST, GALV, GRIT, STONE = rgb(150, 148, 142), rgb(150, 156, 161), rgb(118, 128, 88), rgb(126, 126, 122)
local HOLDS = { R = true, C = true, r = true, c = true, N = true }

return function(ctx: any)
	local course = ctx.course
	local main = course.main
	local rng = ctx.random("AlpineRoad")
	local tiles = Road.spans(course, main)
	local plan = Roadway.verges(course)[main]

	-- Signs, gates and the road's margins are there already; nobody should build on them.
	for _, model in ctx.folder:GetChildren() do
		if model.Name == "Signs" or model.Name == "Gate" then
			for _, m in model:GetChildren() do
				local at = m:GetAttribute("At")
				if at then
					ctx.claim(at.Position, 4)
				end
			end
		end
	end

	local function verge(s: number, side: number): any
		for n, span in tiles do
			if s < (span[2] - 1) * Track.DS then
				return plan[n][side]
			end
		end
		return plan[#plan][side]
	end
	-- Upright at the edge of the road, its front to the road. `out` past the edge, `up` above it.
	local function beside(s: number, side: number, out: number, up: number): CFrame
		local cf = Track.point(main, s)
		local p = cf.Position + cf.RightVector * (side * (Track.halfAt(main, s) + out))
		local inward = -cf.RightVector * side
		return CFrame.lookAt(p, p + V(inward.X, 0, inward.Z)) + V(0, up, 0)
	end
	local function snowy(p: Vector3): number
		return ctx.snowAt(p.Y)
	end
	local function clear(p: Vector3, r: number): boolean
		if not ctx.free(p, r) then
			return false
		end
		ctx.claim(p, r)
		return true
	end

	---------------------------------------------------------------- where gullies meet the road

	-- The lowest places of the hill's foot, on whichever side is higher, a good way apart.
	local taken: { number } = {}
	local dips = {}
	for s = 460, course.finishS - 300, 8 do
		for side = -1, 1, 2 do
			local v = verge(s, side)
			if v.kind == "W" and v.high < 0.9 and not ctx.inside(s, "tunnel", 40) and not ctx.inside(s, "gallery", 10) then
				local function rise(at: number): number
					local p = ctx.beside(at, side, 11)
					return p.Y - Track.point(main, at, 0, 0).Position.Y
				end
				local h = rise(s)
				if h > 0.4 and h < 6 then
					table.insert(dips, { s, side, h - (rise(s - 45) + rise(s + 45)) / 2, h })
				end
			end
		end
	end
	table.sort(dips, function(a, b)
		return a[3] < b[3]
	end)
	for _, d in dips do
		local s, side = d[1], d[2]
		local near = false
		for _, t in taken do
			near = near or math.abs(t - s) < 420
		end
		if #taken < 7 and not near then
			local cf = beside(s, side, 4.6, -0.5)
			if clear(cf.Position, 8) then
				table.insert(taken, s)
				local m = Kit.model_of(ctx.bucket("Drains", s), "Culvert", cf, 1, 0, #taken % 2 + 1)
				part(m, V(8.4, 6, 1), cf * CFrame.new(0, 1.7, 0.5), CAST, M.Concrete)
				part(m, V(2.4, 2.4, 0.1), cf * CFrame.new(0, 1.75, -0.02), rgb(24, 24, 26), M.SmoothPlastic, { shadow = false })
			end
		end
	end

	---------------------------------------------------------------- what holds the slope

	-- Gabions, where the cutting is low and loose. They stand on the road's own shoulder.
	local function gabions(s0: number, s1: number, side: number, high: boolean)
		local long = if high then 18.2 else 12.2
		for s = s0 + long / 2, s1 - long / 2, long do
			local cf = beside(s, side, 3.1, -0.6)
			if verge(s, side).kind == "W" and clear(cf.Position, 5) then
				local m = Kit.model_of(ctx.bucket("Slopes", s), "Gabion", cf, 1, 0, if high then 1 else 2)
				part(m, V(long, 3, 3), cf * CFrame.new(0, 1.5, 1.5), STONE, M.Slate)
				if high then
					part(m, V(long, 3, 3), cf * CFrame.new(0, 4.5, 2.6), STONE, M.Slate)
				end
			end
		end
	end
	gabions(4170, 4256, -1, false)
	gabions(6534, 6660, 1, true)
	gabions(6660, 6710, 1, false)
	gabions(7912, 7976, 1, true)
	gabions(8404, 8436, -1, false)

	-- Barriers that keep the snow on steep slopes from ever starting to move: rows along the
	-- contour, one above another, over the places where a slide would reach the village and the road.
	local function barriers(s0: number, s1: number, side: number, near: number, far: number, most: number)
		local rows = 0
		for out = near, far, 27 do
			local laid = 0
			local shift = rng:NextNumber(0, 14)
			for s = s0 + shift, s1, 18.8 do
				if rng:NextNumber() < 0.16 then
					continue -- rows have gaps
				end
				local p, edge = ctx.beside(s, side, out)
				local n = ctx.normal(p)
				if n.Y > 0.93 or n.Y < 0.5 or edge < near - 12 or ctx.snowAt(p.Y) < 0.42 or not ctx.free(p, 8) then
					continue
				end
				ctx.claim(p, 10)
				local down = V(n.X, 0, n.Z).Unit
				local up = V(0, 1, 0):Lerp(n, 0.55).Unit
				local right = down:Cross(up).Unit
				local cf = CFrame.fromMatrix(p - up * 0.5, right, up, right:Cross(up))
				local m = Kit.model_of(ctx.bucket("SnowBridges", s), "SnowBridge", cf, 1.15, 0, laid % 2 + 1)
				part(m, V(20.4, 7.4, 0.5), cf * CFrame.new(0, 4.4, 1.7) * CFrame.Angles(0.28, 0, 0), rgb(118, 116, 112), M.CorrodedMetal)
				laid += 1
			end
			rows += if laid > 0 then 1 else 0
			if rows >= most then
				break
			end
		end
	end
	barriers(120, 400, 1, 96, 220, 3)
	barriers(3640, 3980, -1, 66, 190, 3)
	barriers(4500, 5000, 1, 130, 260, 3)

	---------------------------------------------------------------- small things that keep it open

	local function bin(s: number, side: number)
		local v = verge(s, side)
		local cf = beside(s, side, 3.4, if v.kind == "T" then 0.1 else math.max(v.high * 0.8 - 0.2, 0.3))
		if not HOLDS[v.kind] and clear(cf.Position, 3) then
			local m = Kit.model_of(ctx.bucket("Drains", s), "GritBin", cf, 1.25, 0, if snowy(cf.Position) > 0.35 then 2 else 1)
			part(m, V(5.4, 2.7, 3.2), cf * CFrame.new(0, 1.6, 0), GRIT, M.SmoothPlastic)
		end
	end
	-- kind 0: a switch cabinet, 1: an emergency phone
	local function cabinet(s: number, side: number, kind: number)
		local v = verge(s, side)
		local cf = beside(s, side, 3.6, if v.kind == "T" then 0.1 else math.max(v.high * 0.7 - 0.3, 0))
		if not HOLDS[v.kind] and clear(cf.Position, 3) then
			local m = Kit.model_of(ctx.bucket("Drains", s), "Cabinet", cf, 1.1, 0, kind * 2 + (if snowy(cf.Position) > 0.35 then 2 else 1))
			if kind == 0 then
				part(m, V(3.7, 5, 1.7), cf * CFrame.new(0, 2.5, 0), rgb(126, 136, 126), M.Metal)
			else
				part(m, V(1.9, 3.2, 1.3), cf * CFrame.new(0, 5, 0), rgb(190, 102, 42), M.Metal)
				part(m, V(0.6, 4, 0.6), cf * CFrame.new(0, 1.6, 0), GALV, M.Metal, { shadow = false })
			end
		end
	end
	for _, b in { { 236, 1 }, { 786, -1 }, { 1470, 1 }, { 2262, 1 }, { 3240, -1 }, { 4050, -1 }, { 6500, -1 }, { 7540, -1 }, { 8412, -1 } } do
		bin(b[1], b[2])
	end
	for _, c in { { 150, -1, 0 }, { 1604, -1, 0 }, { 2244, -1, 0 }, { 4222, 1, 0 }, { 5178, 1, 0 }, { 6492, 1, 0 }, { 8470, 1, 0 }, { 620, -1, 1 }, { 1180, -1, 1 }, { 2520, 1, 1 }, { 3130, -1, 1 }, { 4090, -1, 1 }, { 6800, -1, 1 }, { 7420, 1, 1 } } do
		cabinet(c[1], c[2], c[3])
	end

	---------------------------------------------------------------- wires that leave the road

	-- From one pole of the line beside the road, a branch goes off over the land to somewhere up there.
	local function branch(s: number, side: number, step: number, drift: number, most: number)
		local from = Track.point(main, s, side * (Track.halfAt(main, s) + 13)).Position
		from = V(from.X, (ctx.ground(from.X, from.Z)), from.Z)
		local last: { Vector3 }? = nil
		for k = 1, most do
			local p, edge = ctx.beside(s + k * drift, side, 13 + k * step)
			local way = V(p.X - from.X, 0, p.Z - from.Z).Unit
			local half = (from + p) / 2
			local under = (ctx.ground(half.X, half.Z))
			if edge < 13 + (k - 0.5) * step or not ctx.free(p, 4) or under > half.Y + 15 or math.abs(p.Y - from.Y) > step * 0.8 then
				break
			end
			ctx.claim(p, 5)
			local cf = CFrame.lookAt(p, p + way)
			local bucket = ctx.bucket("Lines", s)
			local m = Kit.model_of(bucket, "LinePole", cf * CFrame.new(0, -0.5, 0), 1, 0, if snowy(p) > 0.35 then 2 else 1)
			part(m, V(28, 0.9, 0.9), cf * CFrame.new(0, 11.5, 0) * CFrame.Angles(0, 0, math.pi / 2), rgb(104, 90, 74), M.Wood, { shape = "Cylinder" })
			part(m, V(7.6, 0.5, 0.5), cf * CFrame.new(0, 23.9, 0), rgb(98, 86, 72), M.Wood, { shadow = false })
			local ends = {}
			for j, x in { -3.4, -1.2, 1.2, 3.4 } do
				ends[j] = (cf * CFrame.new(x, 24.55, 0)).Position
				local start = if last then last[j] else from + V(0, 24.3, 0) + cf.RightVector * (x * 0.4)
				Kit.wire(bucket, start, ends[j], 2.2 + j % 2 * 0.3, 3, 0.12, rgb(58, 60, 62))
			end
			last, from = ends, p
		end
	end
	branch(562, 1, 74, 16, 4)
	branch(7002, 1, 78, 22, 6)

	---------------------------------------------------------------- mending the road, 2950 to 3090

	-- Half the shoulder has slipped. They have laid a bed of chippings to stand on, behind the
	-- concrete barriers, and left everything where it was at the end of the day.
	local bed = ctx.bucket("Works", 3020)
	for s = 2962, 3082, 24 do
		local from, to = beside(s - 12, 1, 9.6, 0).Position, beside(s + 12, 1, 9.6, 0).Position
		local cf = CFrame.lookAt((from + to) / 2, to)
		if ctx.free(cf.Position, 7) then
			ctx.claim(cf.Position, 9)
		end
		part(bed, V(15, 7, 24.8), cf * CFrame.new(0, -3.55, 0), rgb(122, 119, 111), M.Pebble, { shadow = false })
	end
	local function thing(name: string, s: number, out: number, turn: number, scale: number, variant: number, size: Vector3, color: Color3, material: Enum.Material)
		local cf = beside(s, 1, out, 0) * CFrame.Angles(0, turn, 0)
		local m = Kit.model_of(bed, name, cf, scale, 0, variant)
		part(m, size, cf * CFrame.new(0, size.Y / 2, 0), color, material)
	end
	thing("WorksBoard", 2954, 6.2, math.pi / 2, 1.1, 1, V(7.6, 3.6, 0.3), rgb(206, 196, 186), M.SmoothPlastic)
	thing("Roller", 2990, 7.4, math.pi / 2 + 0.12, 1, 1, V(4.6, 5, 9), rgb(176, 134, 54), M.SmoothPlastic)
	thing("GravelHeap", 3022, 9, 0.3, 1.25, 1, V(12, 3.4, 9), rgb(140, 135, 125), M.Pebble)
	thing("GravelHeap", 3048, 10.4, 2.4, 0.95, 1, V(9, 2.6, 7), rgb(140, 135, 125), M.Pebble)
	thing("WorksBoard", 3088, 6, math.pi / 2 + 0.2, 1.1, 2, V(5, 3.6, 0.3), rgb(206, 196, 186), M.SmoothPlastic)
	for k = 0, 8 do
		local s = 2964 + k * 14.6
		if k ~= 2 and k ~= 5 then
			thing("Beacon", s + rng:NextNumber(-1, 1), 2.9 + rng:NextNumber(-0.2, 0.3), -math.pi / 2 + rng:NextNumber(-0.16, 0.16), 1.15, 1, V(1.1, 4.4, 0.3), rgb(206, 196, 186), M.SmoothPlastic)
		end
	end
	-- Kerbstones on a pallet, and pipe for the new drain
	local pile = beside(3068, 1, 6.6, 0)
	part(bed, V(4.6, 0.5, 4), pile * CFrame.new(0, 0.25, 0), rgb(150, 132, 104), M.WoodPlanks)
	for k = 0, 7 do
		part(bed, V(1, 1, 3.7), pile * CFrame.new(-1.7 + k % 4 * 1.12, 1 + k // 4 * 1.04, rng:NextNumber(-0.15, 0.15)), CAST:Lerp(rgb(120, 118, 112), rng:NextNumber()), M.Concrete, { shadow = k > 3 })
	end
	for k = 0, 4 do
		local at = beside(3006, 1, 10 + (k % 3) * 1.7 + k // 3 * 0.85, 0.85 + k // 3 * 1.45)
		part(bed, V(13, 1.6, 1.6), at * CFrame.new(rng:NextNumber(-0.6, 0.6), 0, 0), CAST:Lerp(rgb(110, 110, 106), rng:NextNumber(0, 0.6)), M.Concrete, { shape = "Cylinder" })
	end
end
